// Rooms detection/wiring (2026-12-17): migration 0007 was applied
// but the app kept showing "rooms are waiting for server
// activation". The old guard treated any error mentioning rooms +
// "not" as table-missing, so schema drift on the applied migration
// (missing column, legacy not-null, missing relationship) and the
// room_members upsert refusal all masqueraded as not-activated.
// These tests pin the real classification and the join/embed
// fallbacks against a fake PostgREST.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/repositories/rooms_repository.dart';
import 'package:anivio/data/supabase/supabase_client.dart';

RoomsRepository _repo(MockClient client) {
  final sb = SupabaseClient(
    client: client,
    url: 'https://x.test',
    anonKey: 'k',
    persist: false,
  );
  sb.session = AuthSession(
    accessToken: 'tok',
    refreshToken: 'ref',
    userId: 'me',
    email: 'hamza@example.com',
  );
  return RoomsRepository(sb);
}

http.Response _err(int status, String code, String message) => http.Response(
  jsonEncode({'code': code, 'message': message, 'details': null, 'hint': null}),
  status,
);

Map<String, dynamic> _roomRow({bool embed = true}) => {
  'id': 'r1',
  'host_id': 'me',
  'title': 'غرفة',
  'media_id': 7,
  'media_title': 'Gintama',
  'episode': 3,
  'code': 'ABC234',
  'playing': false,
  'position_seconds': 0,
  'playback_updated_at': '2026-12-17T00:00:00Z',
  'created_at': '2026-12-17T00:00:00Z',
  if (embed)
    'room_members': [
      {'user_id': 'me'},
    ],
};

void main() {
  group('not-ready detection', () {
    test('missing table (PGRST205) is the waiting state', () async {
      final repo = _repo(
        MockClient(
          (_) async => _err(
            404,
            'PGRST205',
            "Could not find the table 'public.rooms' in the schema cache",
          ),
        ),
      );
      await expectLater(repo.rooms(), throwsA(isA<RoomsNotReadyException>()));
    });

    test('missing column on an applied migration is a real failure', () async {
      final repo = _repo(
        MockClient(
          (_) async => _err(
            400,
            'PGRST204',
            "Could not find the 'code' column of 'rooms' in the schema cache",
          ),
        ),
      );
      await expectLater(
        repo.rooms(),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'PGRST204')),
      );
    });

    test('legacy not-null violation is a real failure, not waiting', () async {
      final repo = _repo(
        MockClient(
          (_) async => _err(
            400,
            '23502',
            'null value in column "anime_id" of relation "rooms" '
                'violates not-null constraint',
          ),
        ),
      );
      await expectLater(
        repo.createRoom(title: 'غرفة', mediaTitle: 'Gintama', episode: 1),
        throwsA(isA<ApiException>()),
      );
    });

    test('permission denied is a real failure, not waiting', () async {
      final repo = _repo(
        MockClient(
          (_) async => _err(403, '42501', 'permission denied for table rooms'),
        ),
      );
      await expectLater(repo.rooms(), throwsA(isA<ApiException>()));
    });
  });

  test('rooms list retries without the embed when the relationship '
      'is missing (PGRST200)', () async {
    final queries = <String>[];
    final repo = _repo(
      MockClient((req) async {
        queries.add(req.url.query);
        if (req.url.query.contains('room_members')) {
          return _err(
            400,
            'PGRST200',
            "Could not find a relationship between 'rooms' and "
                "'room_members' in the schema cache",
          );
        }
        return http.Response.bytes(utf8.encode(jsonEncode([_roomRow(embed: false)])), 200);
      }),
    );
    final rooms = await repo.rooms();
    expect(rooms, hasLength(1));
    expect(rooms.single.code, 'ABC234');
    // Filtered list attempt + legacy column-set degradation.
    expect(queries, hasLength(6));
  });

  test('join falls back to a plain insert when the upsert is refused '
      '(no UPDATE grant/policy on room_members)', () async {
    final methods = <String>[];
    final repo = _repo(
      MockClient((req) async {
        methods.add('${req.method} ${req.headers['Prefer']}');
        if ((req.headers['Prefer'] ?? '').contains('merge-duplicates')) {
          return _err(403, '42501', 'permission denied for table room_members');
        }
        return http.Response('', 201);
      }),
    );
    final room = Room(
      id: 'r1',
      hostId: 'me',
      title: 'غرفة',
      mediaId: 7,
      mediaTitle: 'Gintama',
      episode: 3,
      code: 'ABC234',
      playing: false,
      positionSeconds: 0,
      playbackUpdatedAt: DateTime.now(),
      createdAt: DateTime.now(),
    );
    await repo.join(room);
    expect(methods, hasLength(2));
    expect(methods.last, contains('return=minimal'));
    expect(methods.last, isNot(contains('merge-duplicates')));
  });

  test('createRoom clamps the title to the 80-char column cap and '
      'joins the host', () async {
    Map<String, dynamic>? inserted;
    final repo = _repo(
      MockClient((req) async {
        if (req.url.path.contains('/rpc/create_room')) {
          return _err(404, 'PGRST202', 'function create_room not found');
        }
        if (req.method == 'POST' && req.url.path.endsWith('/rooms')) {
          inserted = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response('', 201);
        }
        if (req.method == 'GET') {
          return http.Response.bytes(utf8.encode(jsonEncode([_roomRow()])), 200);
        }
        return http.Response('', 201); // room_members upsert
      }),
    );
    final room = await repo.createRoom(
      title: 'مشاهدة ${'x' * 120}',
      mediaId: 7,
      mediaTitle: 'Gintama',
      episode: 3,
    );
    expect((inserted!['title'] as String).length, lessThanOrEqualTo(80));
    expect(inserted!.containsKey('expires_at'), isFalse);
    expect(room.joined, isTrue);
    expect(room.memberCount, 1);
  });

  test('createRoom prefers the atomic create_room RPC (0026) and '
      'sends duration, never a client expires_at', () async {
    Map<String, dynamic>? args;
    final repo = _repo(
      MockClient((req) async {
        if (req.url.path.contains('/rpc/create_room')) {
          args = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response.bytes(
            utf8.encode(jsonEncode([_roomRow(embed: false)])),
            200,
          );
        }
        return _err(500, 'XX000', 'unexpected ${req.method} ${req.url}');
      }),
    );
    final room = await repo.createRoom(
      title: 'غرفة',
      mediaId: 7,
      mediaTitle: 'Gintama',
      episode: 3,
      isPublic: false,
      duration: const Duration(hours: 1),
    );
    expect(args!['p_duration_seconds'], 3600);
    expect(args!['p_is_public'], isFalse);
    expect(args!.containsKey('expires_at'), isFalse);
    expect(room.joined, isTrue);
    expect(room.memberCount, 1);
  });
}
