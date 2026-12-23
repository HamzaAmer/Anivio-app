// Device defects 2026-12-23: (1) delete account failed with an
// offline-sounding message though online — delete_account_now
// requires a session younger than ten minutes, so an old Google
// session raises reauthentication_required; that cause must be
// classified and named honestly, never as offline. (2) Google
// sign-in must request the account picker explicitly.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/auth_gateway.dart';
import 'package:anivio/data/supabase/supabase_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('reauthentication_required is its own kind, not offline', () {
    final e = ApiException(
      'reauthentication_required',
      status: 403,
      code: '42501',
    );
    final kind = classifyAuthError(e, configured: true);
    expect(kind, AuthErrorKind.reauthenticationRequired);
    expect(authErrorMessageAr(kind), contains('أكّد حسابك'));
    expect(authErrorMessageAr(kind), isNot(contains('اتصال')));
  });

  test('oauth url asks Google for the account picker + redirect', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final sb = SupabaseClient(
      url: 'https://example.supabase.co',
      anonKey: 'anon',
    );
    final url = await sb.oauthUrl('google');
    expect(url.queryParameters['provider'], 'google');
    expect(url.queryParameters['prompt'], 'select_account');
    expect(url.queryParameters['redirect_to'], 'anivio://login-callback');
    expect(url.queryParameters['code_challenge_method'], 's256');
  });
}
