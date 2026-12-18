import 'dart:convert';

import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:anivio/data/supabase/sync_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

AuthSession _session(String id) => AuthSession(
  accessToken: 'access-$id',
  refreshToken: '',
  userId: id,
  email: null,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('offline library edit survives restart and is replayed', () async {
    var offline = true;
    final rows = <Map<String, dynamic>>[];
    final client = SupabaseClient(
      persist: false,
      url: 'https://test.invalid',
      anonKey: 'public',
      client: MockClient((request) async {
        if (offline) return http.Response('{}', 503);
        rows.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response('', 204);
      }),
    )..session = _session('alice');
    final first = SyncRepository(client);
    await first.saveLibrary(
      const LibraryRow(1, 'ANIME', 'Title', '', 'planned'),
    );
    await expectLater(first.flushPending(), throwsA(isA<Exception>()));
    offline = false;
    await SyncRepository(client).flushPending();
    expect(rows.single['user_id'], 'alice');
    expect(rows.single['status'], 'planned');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('u_alice_sync_outbox_v1'), isEmpty);
  });

  test('queued edits retain order and cannot cross accounts', () async {
    var offline = true;
    final methods = <String>[];
    final client = SupabaseClient(
      persist: false,
      url: 'https://test.invalid',
      anonKey: 'public',
      client: MockClient((request) async {
        if (offline) return http.Response('{}', 503);
        methods.add(request.method);
        return http.Response('', 204);
      }),
    )..session = _session('alice');
    final repo = SyncRepository(client);
    await repo.saveLibrary(
      const LibraryRow(1, 'ANIME', 'Title', '', 'planned'),
    );
    await expectLater(repo.flushPending(), throwsA(isA<Exception>()));
    await repo.removeLibrary(1);
    await expectLater(repo.flushPending(), throwsA(isA<Exception>()));
    client.session = _session('bob');
    offline = false;
    await repo.flushPending();
    expect(methods, isEmpty);
    client.session = _session('alice');
    await repo.flushPending();
    expect(methods, ['POST', 'DELETE']);
  });
}
