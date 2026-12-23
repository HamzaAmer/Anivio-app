import 'api/api_client.dart';
import 'repositories/username_repository.dart';
import 'supabase/supabase_client.dart';

/// The auth operations the new shell's screens use, behind one interface so
/// widget tests inject a fake instead of touching the network. The real
/// implementation is [SupabaseAuthGateway] over the app's shared
/// [SupabaseClient]; screens default to the global one in app_state.
abstract class AuthGateway {
  bool get configured;
  bool get signedIn;

  /// The signed-in address, when the session carries one.
  String? get email;

  /// Last known display name, available synchronously (persisted with
  /// the session) so screens show the current name on the first frame
  /// after a restart, before currentUser() answers.
  String? get cachedDisplayName;

  /// Signs in. [remember] false keeps the session for this run only: it is
  /// not written to secure storage, so the next launch starts signed out.
  Future<void> signIn(String email, String password, {bool remember = true});

  /// Creates the account. True when signed in straight away; false when the
  /// project wants the email confirmed first (a confirmation mail is out).
  Future<bool> signUp(String email, String password, {String? displayName});

  /// Sends the password-recovery mail (link, and a code when the dashboard
  /// template includes one).
  Future<void> requestPasswordReset(String email);

  /// Verifies the recovery code from that mail; signs in on success so the
  /// new password can be set.
  Future<void> verifyRecoveryCode(String email, String code);

  Future<void> updatePassword(String newPassword);

  /// Updates the profile display name; returns the name the server
  /// reports. Throws on failure — nothing is renamed locally first.
  Future<String?> updateDisplayName(String name);

  /// Starts an email change; returns the pending address. The current
  /// address stays active until the confirmation link is opened.
  Future<String?> updateEmail(String email);

  /// Re-sends the signup confirmation mail.
  Future<void> resendConfirmation(String email);

  /// Re-sends the email-change confirmation mail to the pending address.
  Future<void> resendEmailChange(String email);

  /// A valid Supabase access token for the own backend (Mia), refreshed
  /// when near expiry. Null when signed out (guest mode).
  Future<String?> accessToken();

  /// The signed-in user as the server reports it, or null when signed out.
  Future<AuthUser?> currentUser();

  Future<void> signOut();

  /// Deletes the account. When [password] is given it is verified first by
  /// signing in again, so a wrong password deletes nothing. Throws while
  /// the server has no `delete_account` RPC (see
  /// [SupabaseClient.deleteAccount]) — callers report that honestly.
  Future<void> deleteAccount({String? password});

  /// The Google sign-in URL to open in the browser (PKCE; the return link
  /// is anivio://login-callback). Needs the Google provider enabled in the
  /// Supabase dashboard; email/password works without it.
  Future<Uri> oauthUrl(String provider);

  /// The current username, or null when none is chosen (or signed out).
  Future<String?> username();
  Future<bool> usernameAvailable(String name);
  Future<void> setUsername(String name);
}

class SupabaseAuthGateway implements AuthGateway {
  SupabaseAuthGateway(this._sb) : _usernames = UsernameRepository(_sb);
  final SupabaseClient _sb;
  final UsernameRepository _usernames;

  @override
  bool get configured => _sb.configured;
  @override
  bool get signedIn => _sb.signedIn;
  @override
  String? get email => _sb.session?.email;
  @override
  String? get cachedDisplayName => _sb.session?.displayName;

  @override
  Future<void> signIn(String email, String password, {bool remember = true}) {
    _sb.persist = remember;
    return _sb.signIn(email, password);
  }

  @override
  Future<bool> signUp(String email, String password, {String? displayName}) {
    _sb.persist = true;
    return _sb.signUp(email, password, displayName: displayName);
  }

  @override
  Future<void> requestPasswordReset(String email) =>
      _sb.requestPasswordReset(email);

  @override
  Future<void> verifyRecoveryCode(String email, String code) =>
      _sb.verifyOtp(email, code, type: 'recovery');

  @override
  Future<void> updatePassword(String newPassword) =>
      _sb.updatePassword(newPassword);

  @override
  Future<String?> updateDisplayName(String name) => _sb.updateDisplayName(name);

  @override
  Future<String?> updateEmail(String email) => _sb.updateEmail(email);

  @override
  Future<void> resendConfirmation(String email) =>
      _sb.resend(email, type: 'signup');

  @override
  Future<void> resendEmailChange(String email) =>
      _sb.resend(email, type: 'email_change');

  @override
  Future<String?> accessToken() => _sb.validAccessToken();

  @override
  Future<AuthUser?> currentUser() => _sb.currentUser();

  @override
  Future<void> signOut() => _sb.signOut();

  @override
  Future<void> deleteAccount({String? password}) async {
    if (!_sb.signedIn) throw ApiException('not signed in');
    final address = _sb.session?.email;
    // An email/password account must prove the password before the
    // destructive RPC; only a proven passwordless (Google) account
    // may delete on the strength of its recent session alone.
    if (password == null || password.isEmpty) {
      final user = await _sb.currentUser();
      if (user == null || !user.passwordlessOnly) {
        throw ApiException('password required', code: 'password_required');
      }
    }
    if (password != null && password.isNotEmpty) {
      if (address == null) throw ApiException('not signed in');
      // Re-authenticate: a wrong password throws here and nothing is deleted.
      await _sb.signIn(address, password);
    }
    await _sb.deleteAccount();
  }

  @override
  Future<Uri> oauthUrl(String provider) => _sb.oauthUrl(provider);

  @override
  Future<String?> username() => _usernames.mine();

  @override
  Future<bool> usernameAvailable(String name) => _usernames.available(name);

  @override
  Future<void> setUsername(String name) => _usernames.set(name);
}

/// Classifies [e] against [gateway]'s configuration, for the screens.
AuthErrorKind authErrorKind(AuthGateway gateway, Object e) =>
    classifyAuthError(e, configured: gateway.configured);

/// The Arabic line for an auth failure, in the screens' own voice. Raw
/// server text is never shown; the kind is what the user is told.
String authErrorMessageAr(AuthErrorKind kind) => switch (kind) {
  AuthErrorKind.notConfigured => 'تسجيل الدخول مش مضبوط في هذا الإصدار',
  AuthErrorKind.notSignedIn => 'سجّل دخولك أولاً عشان تكمل',
  AuthErrorKind.emailNotConfirmed =>
    'بريدك ما تأكدش بعد — افتح رسالة التأكيد في بريدك وبعدها سجّل دخولك',
  AuthErrorKind.wrongCredentials =>
    'البريد أو كلمة السر مش صحيحة، تأكد وحاول مرة ثانية',
  AuthErrorKind.alreadyRegistered => 'هذا البريد مسجّل من قبل — سجّل دخولك بيه',
  AuthErrorKind.invalidEmail =>
    'البريد الإلكتروني مش صحيح، تأكد منه وحاول مرة ثانية',
  AuthErrorKind.weakPassword => 'كلمة السر ضعيفة، جرّب وحدة أقوى',
  AuthErrorKind.rateLimited =>
    'محاولات هلبا في وقت قصير، استنى شوية وحاول مرة ثانية',
  AuthErrorKind.reauthenticationRequired =>
    'لحمايتك، أكّد حسابك من جديد وبعدها يتم الحذف',
  AuthErrorKind.offline =>
    'ما فيش اتصال بالإنترنت توا، تأكد من اتصالك وحاول مرة ثانية',
  AuthErrorKind.unknown => 'صار خطأ وما تمّتش العملية، حاول مرة ثانية',
};
