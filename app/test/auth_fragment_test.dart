import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('rejected email-link tokens never create a local session', () async {
    final client = SupabaseClient(persist: false,
      url: 'https://auth.invalid', anonKey: 'public',
      client: MockClient((request) async => http.Response('{}', 401)));
    final result = await client.completeFragmentSession(Uri.parse(
      'anivio://login-callback#access_token=forged&type=signup'));
    expect(result, isFalse);
    expect(client.session, isNull);
  });

  test('recovery uses the verified identity and keeps its refresh token', () async {
    final client = SupabaseClient(persist: false,
      url: 'https://auth.invalid', anonKey: 'public',
      client: MockClient((request) async {
        expect(request.url.path, '/auth/v1/user');
        expect(request.headers['Authorization'], 'Bearer recovery-token');
        return http.Response('{"id":"alice","email":"alice@example.invalid"}', 200);
      }));
    expect(await client.completeRecovery(Uri.parse(
      'anivio://login-callback#access_token=recovery-token&refresh_token=refresh&type=recovery')), isTrue);
    expect(client.session?.userId, 'alice');
    expect(client.session?.refreshToken, 'refresh');
  });

  test('avatar references resolve only to this project bucket', () {
    const base = 'https://proj.supabase.co';
    expect(
      resolveAvatarReference(
        'anivio-avatar-storage:123e4567-e89b-12d3-a456-426614174000/avatar.png?v=7',
        baseUrl: base,
      ),
      '$base/storage/v1/object/public/avatars/'
      '123e4567-e89b-12d3-a456-426614174000/avatar.png?v=7',
    );
    // Legacy own-bucket https value still displays.
    expect(
      resolveAvatarReference(
        '$base/storage/v1/object/public/avatars/'
        '123e4567-e89b-12d3-a456-426614174000/avatar.png?v=7',
        baseUrl: base,
      ),
      '$base/storage/v1/object/public/avatars/'
      '123e4567-e89b-12d3-a456-426614174000/avatar.png?v=7',
    );
    expect(
      resolveAvatarReference('https://tracker.example/p.png', baseUrl: base),
      isNull,
    );
    expect(
      resolveAvatarReference(
        'https://other.supabase.co/storage/v1/object/public/avatars/'
        '123e4567-e89b-12d3-a456-426614174000/avatar.png',
        baseUrl: base,
      ),
      isNull,
    );
    expect(resolveAvatarReference('anivio-avatar:3', baseUrl: base), isNull);
  });
}
