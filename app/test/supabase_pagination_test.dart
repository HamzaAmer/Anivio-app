import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:anivio/data/supabase/sync_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AuthSession _session(String uid) => AuthSession(
  accessToken: 'access-$uid',
  refreshToken: '',
  userId: uid,
  email: null,
);

SupabaseClient _client(Future<http.Response> Function(http.Request) handle) =>
    SupabaseClient(
      url: 'https://test.invalid',
      anonKey: 'public',
      persist: false,
      client: MockClient(handle),
    )..session = _session('alice');

Map<String, Object> _row(int id) => {
  'media_id': id,
  'media_type': 'ANIME',
  'title': 'Title $id',
  'cover_url': '',
  'status': 'planned',
  'kind': 'episode',
  'position': '$id',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'library and both progress readers fetch every server-capped page',
    () async {
      final requests = <http.Request>[];
      final client = _client((request) async {
        requests.add(request);
        expect(request.headers['prefer'], 'count=exact');
        expect(request.url.queryParameters['profile_id'], 'eq.profile-a');
        expect(request.url.queryParameters['order'], 'media_id.asc');
        final offset = int.parse(request.url.queryParameters['offset']!);
        // Server cap of one row, despite the requested page size of 500.
        return http.Response(
          jsonEncode([_row(offset + 1)]),
          206,
          headers: {'content-range': '$offset-$offset/3'},
        );
      });
      final repo = SyncRepository(client)..profileId = 'profile-a';
      expect((await repo.library()).map((r) => r.mediaId), [1, 2, 3]);
      expect((await repo.progressRows()).map((r) => r['media_id']), [1, 2, 3]);
      expect(await repo.progress(kind: 'episode'), {1: '1', 2: '2', 3: '3'});
      expect(requests.length, 9);
      expect(requests.last.url.queryParameters['kind'], 'eq.episode');
    },
  );

  test('an explicitly empty snapshot is complete', () async {
    final client = _client(
      (_) async => http.Response('[]', 200, headers: {'content-range': '*/0'}),
    );
    expect(await SyncRepository(client).library(), isEmpty);
  });

  for (final range in [null, '0-0/*', '1-1/2', '0-4/2']) {
    test('reject incomplete or inconsistent metadata: $range', () async {
      final client = _client(
        (_) async => http.Response(
          jsonEncode([_row(1)]),
          200,
          headers: {'content-range': ?range},
        ),
      );
      await expectLater(
        SyncRepository(client).library(),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'incomplete_snapshot',
          ),
        ),
      );
    });
  }

  test('a failed later page never returns a partial snapshot', () async {
    var requests = 0;
    final client = _client((_) async {
      if (requests++ == 0) {
        return http.Response(
          jsonEncode([_row(1)]),
          206,
          headers: {'content-range': '0-0/2'},
        );
      }
      return http.Response('{"message":"offline"}', 503);
    });
    await expectLater(
      SyncRepository(client).library(),
      throwsA(isA<ApiException>()),
    );
    expect(requests, 2);
  });

  test('a changed count aborts the snapshot', () async {
    final client = _client((request) async {
      final offset = int.parse(request.url.queryParameters['offset']!);
      return http.Response(
        jsonEncode([_row(offset + 1)]),
        206,
        headers: {'content-range': '$offset-$offset/${offset == 0 ? 2 : 3}'},
      );
    });
    await expectLater(
      SyncRepository(client).library(),
      throwsA(
        isA<ApiException>().having(
          (e) => e.code,
          'code',
          'incomplete_snapshot',
        ),
      ),
    );
  });

  test('an account switch during a later page aborts the snapshot', () async {
    late SupabaseClient client;
    client = _client((request) async {
      expect(request.headers['authorization'], 'Bearer access-alice');
      final offset = int.parse(request.url.queryParameters['offset']!);
      if (offset > 0) client.session = _session('bob');
      return http.Response(
        jsonEncode([_row(offset + 1)]),
        206,
        headers: {'content-range': '$offset-$offset/2'},
      );
    });
    await expectLater(
      SyncRepository(client).library(),
      throwsA(
        isA<ApiException>().having((e) => e.code, 'code', 'account_changed'),
      ),
    );
  });
}
