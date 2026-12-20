import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/supabase/supabase_client.dart';

String _tok(String a, String r) => jsonEncode({'access_token': a, 'refresh_token': r, 'user': {'id': 'u1', 'email': 'a@b.c'}});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('sign-in is saved and restored, expired token is refreshed', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var refreshCalls = 0;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/token') && req.url.query.contains('refresh_token')) {
        refreshCalls++;
        return http.Response(_tok('A2', 'R2'), 200);
      }
      if (req.url.path.endsWith('/token')) return http.Response(_tok('A1', 'R1'), 200);
      return http.Response('[]', 200);
    });
    final a = SupabaseClient(client: client, url: 'https://x.test', anonKey: 'k');
    await a.signIn('a@b.c', 'pw');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final b = SupabaseClient(client: client, url: 'https://x.test', anonKey: 'k');
    expect(b.signedIn, isFalse);
    expect(await b.restore(), isTrue);
    expect(b.session!.accessToken, 'A2');
    expect(b.session!.userId, 'u1');
    expect(refreshCalls, 1);
  });

  test('restoreLocal loads the saved session with no network (startup gate)', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      if (req.url.query.contains('refresh_token')) return http.Response(_tok('A2', 'R2'), 200);
      return http.Response(_tok('A1', 'R1'), 200);
    });
    final a = SupabaseClient(client: client, url: 'https://x.test', anonKey: 'k');
    await a.signIn('a@b.c', 'pw');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final b = SupabaseClient(client: client, url: 'https://x.test', anonKey: 'k');
    calls = 0;
    expect(await b.restoreLocal(), isTrue);
    expect(b.signedIn, isTrue);
    expect(b.session!.userId, 'u1');
    expect(b.session!.accessToken, 'A1'); // not yet renewed
    expect(calls, 0);
    await b.refreshSession();
    expect(b.session!.accessToken, 'A2');
    expect(calls, 1);
  });

  test('login errors are classified: not confirmed, wrong credentials, offline, not configured', () {
    expect(classifyAuthError(ApiException('Email not confirmed', status: 400), configured: true),
        AuthErrorKind.emailNotConfirmed);
    expect(classifyAuthError(ApiException('Invalid login credentials', status: 400), configured: true),
        AuthErrorKind.wrongCredentials);
    expect(classifyAuthError(ApiException('SocketException: Failed host lookup'), configured: true),
        AuthErrorKind.offline);
    expect(classifyAuthError(ApiException('HTTP 400: Email not confirmed', status: 400), configured: false),
        AuthErrorKind.notConfigured);
    expect(classifyAuthError(ApiException('boom', status: 500), configured: true), AuthErrorKind.unknown);
  });

  test('a rejected refresh notifies onRefreshRejected', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var rejected = 0;
    final client = MockClient((req) async {
      if (req.url.query.contains('refresh_token')) return http.Response('{"msg":"bad"}', 400);
      if (req.url.path.endsWith('/token')) return http.Response(_tok('expired', 'R1'), 200);
      return http.Response('{"message":"JWT expired"}', 401);
    });
    final sb = SupabaseClient(client: client, url: 'https://x.test', anonKey: 'k')
      ..onRefreshRejected = () => rejected++;
    await sb.signIn('a@b.c', 'pw');
    await expectLater(sb.select('t'), throwsA(anything));
    expect(sb.signedIn, isFalse);
    expect(rejected, 1);
  });

  test('a 401 triggers one refresh and a retry; rejected refresh signs out', () async {
    FlutterSecureStorage.setMockInitialValues({});
    var auth = 'expired';
    var rejectRefresh = false;
    final client = MockClient((req) async {
      if (req.url.query.contains('refresh_token')) {
        return rejectRefresh ? http.Response('{"msg":"bad"}', 400) : http.Response(_tok('fresh', 'R9'), 200);
      }
      if (req.url.path.endsWith('/token')) return http.Response(_tok('expired', 'R1'), 200);
      return req.headers['Authorization'] == 'Bearer fresh' ? http.Response('[1]', 200) : http.Response('{"message":"JWT expired"}', 401);
    });
    final sb = SupabaseClient(client: client, url: 'https://x.test', anonKey: 'k');
    await sb.signIn('a@b.c', 'pw');
    expect(auth, 'expired');
    expect(await sb.select('t'), [1]);
    expect(sb.session!.accessToken, 'fresh');
    sb.session = AuthSession(accessToken: 'expired', refreshToken: 'R1', userId: 'u1', email: null);
    rejectRefresh = true;
    await expectLater(sb.select('t'), throwsA(anything));
    expect(sb.signedIn, isFalse);
  });
}
