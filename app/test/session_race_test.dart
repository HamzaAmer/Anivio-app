import 'dart:async';
import 'dart:convert';

import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

AuthSession session(String id) => AuthSession(
  accessToken: 'access-$id',
  refreshToken: 'refresh-$id',
  userId: id,
  email: '$id@example.com',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final status in [200, 401]) {
    test('late refresh $status cannot replace a different account', () async {
      final response = Completer<http.Response>();
      final requested = Completer<void>();
      final client = SupabaseClient(
        url: 'https://auth.example.com',
        anonKey: 'public',
        persist: false,
        client: MockClient((request) {
          requested.complete();
          return response.future;
        }),
      );
      client.session = session('first');
      final pending = client.refreshSession();
      await requested.future;
      client.session = session('second');
      response.complete(
        http.Response(
          jsonEncode({
            'access_token': 'late',
            'refresh_token': 'late-refresh',
            'user': {'id': 'first'},
          }),
          status,
        ),
      );
      await pending;
      expect(client.session?.userId, 'second');
      expect(client.session?.accessToken, 'access-second');
    });
  }

  test('late refresh cannot resurrect a cleared session', () async {
    final response = Completer<http.Response>();
    final requested = Completer<void>();
    final client = SupabaseClient(
      url: 'https://auth.example.com',
      anonKey: 'public',
      persist: false,
      client: MockClient((request) {
        requested.complete();
        return response.future;
      }),
    );
    client.session = session('first');
    final pending = client.refreshSession();
    await requested.future;
    client.session = null;
    response.complete(
      http.Response(
        jsonEncode({
          'access_token': 'late',
          'refresh_token': 'late-refresh',
          'user': {'id': 'first'},
        }),
        200,
      ),
    );
    await pending;
    expect(client.signedIn, isFalse);
  });
}
