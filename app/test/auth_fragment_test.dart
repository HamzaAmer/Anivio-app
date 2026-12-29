import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('fragment session tokens are never accepted', () async {
    var calls = 0;
    final client = SupabaseClient(
      persist: false,
      url: 'https://auth.invalid',
      anonKey: 'public',
      client: MockClient((request) async {
        calls++;
        return http.Response('{"id":"attacker"}', 200);
      }),
    );
    // A confirmation/recovery link minted for somebody else's
    // account must not sign this phone into it.
    expect(
      await client.completeFragmentSession(
        Uri.parse(
          'anivio://login-callback#access_token=x&refresh_token=y&type=signup',
        ),
      ),
      isFalse,
    );
    expect(
      await client.completeRecovery(
        Uri.parse(
          'anivio://login-callback#access_token=x&refresh_token=y&type=recovery',
        ),
      ),
      isFalse,
    );
    expect(client.session, isNull);
    expect(calls, 0);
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
