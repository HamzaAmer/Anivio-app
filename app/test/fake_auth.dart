// A fake AuthGateway for widget tests: records calls, answers from fields,
// never touches the network. Set an *Error field to make that call throw.
import 'package:anivio/data/auth_gateway.dart';
import 'package:anivio/data/supabase/supabase_client.dart';

class FakeAuthGateway implements AuthGateway {
  @override
  bool configured = true;
  @override
  bool signedIn = false;
  @override
  String? email;
  @override
  String? cachedDisplayName;

  final List<String> calls = [];

  Object? signInError;
  Object? signUpError;
  Object? resetError;
  Object? otpError;
  Object? updatePasswordError;
  Object? updateEmailError;
  Object? resendError;
  Object? deleteError;
  Object? usernameError;
  Object? updateDisplayNameError;

  /// What signUp reports: true signed in, false confirmation pending.
  bool signUpSignedIn = true;
  String? usernameValue;
  bool usernameAvailableValue = true;
  AuthUser? user;
  String? accessTokenValue;

  void _maybeThrow(Object? e) {
    if (e != null) throw e;
  }

  @override
  Future<void> signIn(
    String email,
    String password, {
    bool remember = true,
  }) async {
    calls.add('signIn:$email:$remember');
    _maybeThrow(signInError);
    signedIn = true;
    this.email = email;
  }

  @override
  Future<bool> signUp(
    String email,
    String password, {
    String? displayName,
  }) async {
    calls.add('signUp:$email:$displayName');
    _maybeThrow(signUpError);
    if (signUpSignedIn) {
      signedIn = true;
      this.email = email;
    }
    return signUpSignedIn;
  }

  @override
  Future<void> requestPasswordReset(String email) async {
    calls.add('reset:$email');
    _maybeThrow(resetError);
  }

  @override
  Future<void> verifyRecoveryCode(String email, String code) async {
    calls.add('otp:$email:$code');
    _maybeThrow(otpError);
    signedIn = true;
    this.email = email;
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    calls.add('updatePassword');
    _maybeThrow(updatePasswordError);
  }

  @override
  Future<String?> updateDisplayName(String name) async {
    calls.add('updateDisplayName:$name');
    _maybeThrow(updateDisplayNameError);
    cachedDisplayName = name;
    return name;
  }

  @override
  Future<String?> updateEmail(String email) async {
    calls.add('updateEmail:$email');
    _maybeThrow(updateEmailError);
    return email;
  }

  @override
  Future<void> resendConfirmation(String email) async {
    calls.add('resendConfirmation:$email');
    _maybeThrow(resendError);
  }

  @override
  Future<void> resendEmailChange(String email) async {
    calls.add('resendEmailChange:$email');
    _maybeThrow(resendError);
  }

  @override
  Future<String?> accessToken() async {
    calls.add('accessToken');
    return signedIn ? accessTokenValue : null;
  }

  @override
  Future<AuthUser?> currentUser() async {
    calls.add('currentUser');
    return user;
  }

  @override
  Future<void> signOut() async {
    calls.add('signOut');
    signedIn = false;
    email = null;
  }

  @override
  Future<void> deleteAccount({String? password}) async {
    calls.add('deleteAccount:${password != null}');
    _maybeThrow(deleteError);
    signedIn = false;
    email = null;
  }

  @override
  Future<Uri> oauthUrl(String provider) async {
    calls.add('googleAuthUrl');
    return Uri.parse('https://example.test/auth/v1/authorize?provider=google');
  }

  @override
  Future<String?> username() async {
    calls.add('username');
    return usernameValue;
  }

  @override
  Future<bool> usernameAvailable(String name) async {
    calls.add('usernameAvailable:$name');
    _maybeThrow(usernameError);
    return usernameAvailableValue;
  }

  @override
  Future<void> setUsername(String name) async {
    calls.add('setUsername:$name');
    _maybeThrow(usernameError);
    usernameValue = name;
  }
}
