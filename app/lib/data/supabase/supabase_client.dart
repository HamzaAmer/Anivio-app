import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data' show Uint8List;

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;

import '../api/api_client.dart';

/// Why a sign-in (or sign-up) failed, so the login screen can say the real
/// reason instead of a generic message.
enum AuthErrorKind {
  notConfigured,
  notSignedIn,
  emailNotConfirmed,
  wrongCredentials,
  alreadyRegistered,
  invalidEmail,
  weakPassword,
  rateLimited,
  reauthenticationRequired,
  offline,
  unknown,
}

/// Classifies a sign-in/sign-up failure. [configured] is the client's
/// `configured` flag: without the build-time Supabase defines nothing else
/// can be diagnosed.
AuthErrorKind classifyAuthError(Object e, {required bool configured}) {
  if (!configured) return AuthErrorKind.notConfigured;
  final m = e is ApiException ? e.message : '$e';
  // GoTrue's stable error_code (kept on ApiException.code by _send) decides
  // first: message text alone misclassified e.g. email_address_invalid and
  // over_email_send_rate_limit as a generic signup failure.
  final code = e is ApiException ? (e.code ?? '') : '';
  switch (code) {
    case 'email_address_invalid':
    case 'email_address_not_authorized':
      return AuthErrorKind.invalidEmail;
    case 'user_already_exists':
    case 'email_exists':
    case 'identity_already_exists':
      return AuthErrorKind.alreadyRegistered;
    case 'weak_password':
      return AuthErrorKind.weakPassword;
    case 'email_not_confirmed':
      return AuthErrorKind.emailNotConfirmed;
    case 'invalid_credentials':
      return AuthErrorKind.wrongCredentials;
    case 'over_email_send_rate_limit':
    case 'over_request_rate_limit':
      return AuthErrorKind.rateLimited;
  }
  final lower = m.toLowerCase();
  // delete_account_now (migration 0014) requires a session created
  // in the last ten minutes; an old Google session fails here even
  // though the user is online — never report that as offline.
  if (lower.contains('reauthentication_required')) {
    return AuthErrorKind.reauthenticationRequired;
  }
  if (lower.contains('socketexception') ||
      lower.contains('timeoutexception') ||
      lower.contains('clientexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('connection closed') ||
      lower.contains('connection refused') ||
      lower.contains('network is unreachable')) {
    return AuthErrorKind.offline;
  }
  if (lower.contains('not confirmed') ||
      lower.contains('email_not_confirmed')) {
    return AuthErrorKind.emailNotConfirmed;
  }
  if (lower.contains('not signed in') || lower.contains('no session')) {
    return AuthErrorKind.notSignedIn;
  }
  if (lower.contains('already registered') ||
      lower.contains('already exists') ||
      lower.contains('email_exists') ||
      lower.contains('user_already_exists')) {
    return AuthErrorKind.alreadyRegistered;
  }
  if (lower.contains('password') &&
      (lower.contains('weak') ||
          lower.contains('at least') ||
          lower.contains('too short'))) {
    return AuthErrorKind.weakPassword;
  }
  if ((e is ApiException && e.status == 429) ||
      lower.contains('rate limit') ||
      lower.contains('too many requests') ||
      lower.contains('over_email_send_rate_limit') ||
      lower.contains('over_request_rate_limit')) {
    return AuthErrorKind.rateLimited;
  }
  if (e is ApiException && (e.status == 400 || e.status == 401)) {
    return AuthErrorKind.wrongCredentials;
  }
  return AuthErrorKind.unknown;
}

/// Public project values, passed at build time. Never commit them, never use a service-role key.
const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');

/// Resolves a stored avatar reference to a loadable URL. Only this
/// project's own avatars bucket is ever loaded: an arbitrary https
/// value (a tracking pixel planted in profiles.avatar_url) resolves
/// to null instead of being fetched by other users' phones.
String? resolveAvatarReference(String? value, {String baseUrl = supabaseUrl}) {
  if (value == null || value.isEmpty || baseUrl.isEmpty) return null;
  final base = baseUrl.replaceAll(RegExp(r'/+$'), '');
  final token = RegExp(
    r'^anivio-avatar-storage:([0-9a-fA-F-]{36}/avatar\.png)(\?v=[0-9]+)?$',
  ).firstMatch(value);
  if (token != null) {
    return '$base/storage/v1/object/public/avatars/${token.group(1)}${token.group(2) ?? ''}';
  }
  // Legacy full URL from before references were stored relatively:
  // accepted only on this project's own storage path.
  if (RegExp(
    '^${RegExp.escape(base)}/storage/v1/object/public/avatars/[0-9a-fA-F-]{36}/avatar\\.png(\\?v=[0-9]+)?\$',
  ).hasMatch(value)) {
    return value;
  }
  return null;
}

class AuthSession {
  AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.userId,
    required this.email,
    this.displayName,
  });
  String accessToken;
  String refreshToken;
  final String userId;
  final String? email;

  /// Last display name the server reported (or the user just saved),
  /// persisted with the session so a restart shows the current name
  /// immediately instead of falling back to the email prefix until a
  /// fresh currentUser() round-trip lands.
  String? displayName;
}

/// The signed-in user as GoTrue reports it (GET /auth/v1/user). [newEmail]
/// is set while an email change waits for its confirmation link;
/// [emailConfirmed] is false until the signup address is confirmed.
class AuthUser {
  const AuthUser({
    required this.id,
    this.email,
    this.newEmail,
    this.emailConfirmed = false,
    this.displayName,
    this.createdAt,
    this.providers = const [],
  });
  final String id;
  final String? email;
  final String? newEmail;
  final bool emailConfirmed;
  final String? displayName;

  /// Sign-in providers GoTrue reports ('email', 'google', …). Empty
  /// when the server did not say; callers must not assume a password
  /// exists — or does not — from an empty list alone.
  final List<String> providers;

  /// True only when an email/password identity is proven present.
  bool get hasPassword => providers.contains('email');

  /// True only when every proven provider is passwordless (Google).
  bool get passwordlessOnly =>
      providers.isNotEmpty && !providers.contains('email');

  /// Account creation time (GoTrue created_at), when reported.
  final DateTime? createdAt;
}

/// Thin REST client for Supabase Auth (GoTrue) and PostgREST, anon key only.
/// Row level security (supabase/migrations) is what protects the data.
class SupabaseClient {
  SupabaseClient({
    http.Client? client,
    this.url = supabaseUrl,
    this.anonKey = supabaseAnonKey,
    FlutterSecureStorage? store,
    this.persist = true,
  }) : _http = client ?? http.Client(),
       _store = store ?? const FlutterSecureStorage();
  final http.Client _http;
  final FlutterSecureStorage _store;
  bool persist;
  final String url;
  final String anonKey;
  AuthSession? _session;
  int _sessionRevision = 0;
  Future<void> _sessionWrites = Future<void>.value();
  static const _kSession = 'anivio_session_v1';

  /// Called when a refresh token is rejected by the server and the user is
  /// signed out because of it. The app wires this to a visible notice: a
  /// rejected refresh must not look like a silent sign-out.
  void Function()? onRefreshRejected;

  AuthSession? get session => _session;

  /// Setting a session keeps it in the Keychain so the user stays signed in across launches.
  set session(AuthSession? s) {
    _sessionRevision++;
    _session = s;
    _refreshing = null;
    _sessionWrites = _sessionWrites.then((_) => _saveSession(s));
  }

  Future<void> _saveSession(AuthSession? s) async {
    try {
      if (s == null || !persist) {
        await _store.delete(key: _kSession);
      } else {
        await _store.write(
          key: _kSession,
          value: jsonEncode({
            'a': s.accessToken,
            'r': s.refreshToken,
            'u': s.userId,
            'e': s.email,
            'n': s.displayName,
          }),
        );
      }
    } catch (_) {}
  }

  /// Loads the saved session from secure storage only — no network.
  /// Returns true when a saved session was loaded and still needs its
  /// token renewed via [refreshSession]. Startup awaits this before the
  /// first frame so the auth gate and the account scope are right with
  /// no flash, then renews in the background: the network refresh used
  /// to block `runApp` for seconds on the launch screen.
  Future<bool> restoreLocal() async {
    if (!configured || !persist) return false;
    final revision = _sessionRevision;
    try {
      await _sessionWrites;
      final raw = await _store.read(key: _kSession);
      if (revision != _sessionRevision) return false;
      if (raw == null) return false;
      final j = jsonDecode(raw) as Map;
      _session = AuthSession(
        accessToken: j['a'] as String,
        refreshToken: (j['r'] ?? '') as String,
        userId: (j['u'] ?? '') as String,
        email: j['e'] as String?,
        displayName: j['n'] as String?,
      );
    } catch (_) {
      return false;
    }
    return true;
  }

  /// Loads the saved session and renews it. Returns true when signed in afterwards.
  /// A rejected refresh token signs out; a network failure keeps the saved session.
  Future<bool> restore() async {
    if (await restoreLocal()) await refreshSession();
    return signedIn;
  }

  Completer<bool>? _refreshing;

  /// Swaps the refresh token for a new access token. Returns false if the server rejected it.
  Future<bool> refreshSession() {
    final cur = _refreshing;
    if (cur != null) return cur.future;
    final c = _refreshing = Completer<bool>();
    () async {
      final s = _session;
      if (s == null || s.refreshToken.isEmpty) return false;
      try {
        final res = await _http
            .post(
              Uri.parse('$url/auth/v1/token?grant_type=refresh_token'),
              headers: _headers(auth: false),
              body: jsonEncode({'refresh_token': s.refreshToken}),
            )
            .timeout(const Duration(seconds: 12));
        if (!identical(_session, s)) return false;
        if (res.statusCode == 400 ||
            res.statusCode == 401 ||
            res.statusCode == 403) {
          session = null;
          onRefreshRejected?.call();
          return false;
        }
        if (res.statusCode != 200) return true;
        final n = _toSession(jsonDecode(res.body));
        if (n == null) return true;
        session = AuthSession(
          accessToken: n.accessToken,
          refreshToken: n.refreshToken.isEmpty
              ? s.refreshToken
              : n.refreshToken,
          userId: n.userId.isEmpty ? s.userId : n.userId,
          email: n.email ?? s.email,
          displayName: n.displayName ?? s.displayName,
        );
        return true;
      } catch (_) {
        return true; // offline: keep what we have
      }
    }().then(c.complete, onError: (_) => c.complete(true)).whenComplete(() {
      if (identical(_refreshing, c)) _refreshing = null;
    });
    return c.future;
  }

  bool get configured => url.isNotEmpty && anonKey.isNotEmpty;
  bool get signedIn => session != null;

  /// A session access token safe to hand to the own backend (Mia):
  /// refreshes first when the JWT is expired or about to expire. The exp
  /// claim is read client-side only to time the refresh — the backend
  /// verifies the signature itself. Null when signed out or the refresh
  /// was rejected (session cleared by [refreshSession]).
  Future<String?> validAccessToken() async {
    final s = _session;
    if (s == null) return null;
    if (_expiresWithin(s.accessToken, const Duration(minutes: 2))) {
      await refreshSession();
    }
    return _session?.accessToken;
  }

  static bool _expiresWithin(String jwt, Duration window) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return true;
      var payload = parts[1].replaceAll('-', '+').replaceAll('_', '/');
      payload += '=' * ((4 - payload.length % 4) % 4);
      final claims = jsonDecode(utf8.decode(base64Decode(payload))) as Map;
      final exp = claims['exp'];
      if (exp is! num) return true;
      final expiry = DateTime.fromMillisecondsSinceEpoch((exp * 1000).round());
      return expiry.isBefore(DateTime.now().add(window));
    } catch (_) {
      return true;
    }
  }

  Map<String, String> _headers({bool auth = true}) => {
    'apikey': anonKey,
    'Content-Type': 'application/json',
    'Authorization':
        'Bearer ${auth && session != null ? session!.accessToken : anonKey}',
  };

  Future<dynamic> _send(
    Future<http.Response> Function() call, {
    void Function(http.Response)? onResponse,
  }) async {
    if (!configured) throw ApiException('الخدمة مش مضبوطة في هذا الإصدار');
    final userId = session?.userId;
    void checkAccount() {
      if (userId != session?.userId) {
        throw ApiException('account changed', code: 'account_changed');
      }
    }

    try {
      http.Response res;
      // Android on weak/mobile networks intermittently failed the first
      // auth request (email signup showed a network error while the same
      // account worked elsewhere). Retry transport failures only; HTTP
      // answers below are never retried.
      for (var attempt = 0; ; attempt++) {
        try {
          checkAccount();
          res = await call().timeout(const Duration(seconds: 20));
          checkAccount();
          break;
        } catch (e) {
          if (e is ApiException || attempt >= 2) rethrow;
          await Future<void>.delayed(
            Duration(milliseconds: 700 * (attempt + 1)),
          );
        }
      }
      if (res.statusCode == 401 &&
          _session != null &&
          _session!.refreshToken.isNotEmpty) {
        if (await refreshSession() && _session != null) {
          checkAccount();
          res = await call().timeout(const Duration(seconds: 20));
          checkAccount();
        }
      }
      if (res.statusCode >= 400) {
        String msg = 'HTTP ${res.statusCode}';
        String? code;
        try {
          final j = jsonDecode(res.body);
          msg = (j['msg'] ?? j['error_description'] ?? j['message'] ?? msg)
              .toString();
          // PostgREST reports a stable `code` (PGRST205 table missing,
          // PGRST204 column missing, 42501 permission denied, ...);
          // GoTrue uses `error_code`. Keep it: callers must tell a
          // not-yet-applied migration apart from schema drift or an
          // RLS/grant refusal instead of guessing from the message.
          // Storage wraps its real status in the body: deleting a
          // missing object answers HTTP 400 with
          // {"statusCode":"404","error":"not_found",...}.
          code = (j['code'] ?? j['error_code'] ?? j['statusCode'])
              ?.toString();
        } catch (_) {}
        throw ApiException(msg, status: res.statusCode, code: code);
      }
      onResponse?.call(res);
      return res.body.isEmpty ? null : jsonDecode(res.body);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('$e');
    }
  }

  AuthSession? _toSession(dynamic j) {
    if (j is! Map || j['access_token'] == null) return null;
    final u = j['user'] as Map?;
    final meta = u?['user_metadata'] as Map?;
    return AuthSession(
      accessToken: j['access_token'] as String,
      refreshToken: (j['refresh_token'] ?? '') as String,
      userId: (u?['id'] ?? '') as String,
      email: u?['email'] as String?,
      displayName: meta?['display_name'] as String?,
    );
  }

  /// True when signed in. False means the project wants email confirmation first.
  Future<bool> signUp(
    String email,
    String password, {
    String? displayName,
  }) async {
    final challenge = await _startPkce('signup');
    final j = await _send(
      () => _http.post(
        Uri.parse(
          '$url/auth/v1/signup?redirect_to=${Uri.encodeQueryComponent(oauthRedirect)}',
        ),
        headers: _headers(auth: false),
        body: jsonEncode({
          'email': email,
          'password': password,
          'code_challenge': challenge,
          'code_challenge_method': 's256',
          if (displayName != null) 'data': {'display_name': displayName},
        }),
      ),
    );
    session = _toSession(j);
    if (session != null) {
      _verifier = null;
      try {
        await _store.delete(key: _kVerifier);
        await _store.delete(key: _kPkcePurpose);
      } catch (_) {}
      try {
        await (await SharedPreferences.getInstance()).remove(_kVerifier);
      } catch (_) {}
      return true;
    }
    // GoTrue answers a repeat signup for a confirmed address with an
    // obfuscated user whose identities list is empty and no session.
    // That is "already registered", not "confirmation mail sent".
    final identities = j is Map ? j['identities'] : null;
    if (identities is List && identities.isEmpty) {
      throw ApiException(
        'User already registered',
        status: 422,
        code: 'user_already_exists',
      );
    }
    return false;
  }

  Future<void> signIn(String email, String password) async {
    final j = await _send(
      () => _http.post(
        Uri.parse('$url/auth/v1/token?grant_type=password'),
        headers: _headers(auth: false),
        body: jsonEncode({'email': email, 'password': password}),
      ),
    );
    session = _toSession(j);
    if (session == null) throw ApiException('sign-in returned no session');
  }

  /// Verifies a one-time code from an auth email (recovery or signup) and
  /// signs in with the session it returns. The recovery code only exists in
  /// the email when the dashboard's recovery template includes the token.
  Future<void> verifyOtp(
    String email,
    String token, {
    String type = 'recovery',
  }) async {
    final j = await _send(
      () => _http.post(
        Uri.parse('$url/auth/v1/verify'),
        headers: _headers(auth: false),
        body: jsonEncode({'type': type, 'email': email, 'token': token}),
      ),
    );
    session = _toSession(j);
    if (session == null) {
      throw ApiException('code verification returned no session');
    }
  }

  /// Re-sends an auth email: [type] 'signup' for the confirmation mail,
  /// 'email_change' while a new address waits for confirmation.
  Future<void> resend(String email, {String type = 'signup'}) async {
    final challenge = await _startPkce(
      type == 'email_change' ? 'email_change' : 'signup',
    );
    await _send(
      () => _http.post(
        Uri.parse(
          '$url/auth/v1/resend?redirect_to=${Uri.encodeQueryComponent(oauthRedirect)}',
        ),
        headers: _headers(auth: false),
        body: jsonEncode({
          'type': type,
          'email': email,
          'code_challenge': challenge,
          'code_challenge_method': 's256',
        }),
      ),
    );
  }

  /// The signed-in user, or null when signed out. Throws on network/server
  /// failure so callers do not mistake "could not check" for "signed out".
  Future<AuthUser?> currentUser() async {
    if (!signedIn) return null;
    final expectedUser = _session?.userId;
    final j = await _send(
      () => _http.get(Uri.parse('$url/auth/v1/user'), headers: _headers()),
    );
    if (j is! Map || expectedUser != _session?.userId) return null;
    final meta = j['user_metadata'] as Map?;
    final freshName = meta?['display_name'] as String?;
    if (freshName != null &&
        _session != null &&
        _session!.displayName != freshName) {
      final savedSession = _session!;
      savedSession.displayName = freshName;
      _sessionWrites = _sessionWrites.then((_) => _saveSession(savedSession));
    }
    final appMeta = j['app_metadata'] as Map?;
    final providers = <String>{
      if (appMeta?['providers'] is List)
        for (final v in appMeta!['providers'] as List)
          if (v is String && v.isNotEmpty) v,
      if (appMeta?['provider'] is String &&
          (appMeta!['provider'] as String).isNotEmpty)
        appMeta['provider'] as String,
      if (j['identities'] is List)
        for (final v in j['identities'] as List)
          if (v is Map && v['provider'] is String) v['provider'] as String,
    };
    return AuthUser(
      id: (j['id'] ?? '') as String,
      email: j['email'] as String?,
      newEmail: j['new_email'] as String?,
      emailConfirmed:
          j['email_confirmed_at'] != null || j['confirmed_at'] != null,
      displayName: meta?['display_name'] as String?,
      createdAt: DateTime.tryParse('${j['created_at'] ?? ''}'),
      providers: providers.toList(),
    );
  }

  /// Starts an email change. The current address stays active until the
  /// confirmation link sent to [email] is opened (and, with secure email
  /// change on, the one sent to the current address too). Returns the
  /// pending address GoTrue reports, when it reports one.
  Future<String?> updateEmail(String email) async {
    if (!signedIn) throw ApiException('not signed in');
    final challenge = await _startPkce('email_change');
    final j = await _send(
      () => _http.put(
        Uri.parse(
          '$url/auth/v1/user?redirect_to=${Uri.encodeQueryComponent(oauthRedirect)}',
        ),
        headers: _headers(),
        body: jsonEncode({
          'email': email,
          'code_challenge': challenge,
          'code_challenge_method': 's256',
        }),
      ),
    );
    return j is Map ? (j['new_email'] as String? ?? email) : email;
  }

  /// Updates the profile display name (user_metadata.display_name, the
  /// same value signup stores and currentUser reports, so the account
  /// card, profile and greeting all read the new name), then mirrors
  /// it into profiles.display_name — the column the leaderboard and
  /// comment stamps read — best-effort: a failed mirror never fails
  /// the rename (the server also resolves metadata directly).
  /// Returns the name the server reports back.
  Future<String?> updateDisplayName(String name) async {
    if (!signedIn) throw ApiException('not signed in');
    final expectedUser = _session?.userId;
    final j = await _send(
      () => _http.put(
        Uri.parse('$url/auth/v1/user'),
        headers: _headers(),
        body: jsonEncode({
          'data': {'display_name': name},
        }),
      ),
    );
    final meta = j is Map ? j['user_metadata'] as Map? : null;
    final saved = meta?['display_name'] as String? ?? name;
    if (_session != null && expectedUser == _session?.userId) {
      final savedSession = _session!;
      savedSession.displayName = saved;
      _sessionWrites = _sessionWrites.then((_) => _saveSession(savedSession));
    }
    if (expectedUser != null && expectedUser == _session?.userId) {
      try {
        await patch('profiles', 'id=eq.$expectedUser', {'display_name': saved});
      } catch (_) {
        // Best-effort mirror only; metadata already holds the name.
      }
    }
    return saved;
  }

  /// Immediately deletes this account through migration 0014.
  /// The server requires a recently created session for all providers.
  /// The avatar file is removed through the Storage API first —
  /// that is what deletes the real object; the RPC's metadata
  /// delete is only a backstop (newer Supabase projects reject
  /// direct storage.objects deletes). A missing avatar is fine;
  /// any other failure aborts before the account is gone so the
  /// file is not orphaned publicly.
  Future<void> deleteAccount() async {
    final userId = session?.userId;
    if (!signedIn || userId == null || userId.isEmpty) {
      throw ApiException('not signed in');
    }
    try {
      await _send(
        () => _http.delete(
          Uri.parse('$url/storage/v1/object/avatars/$userId/avatar.png'),
          headers: _headers(),
        ),
      );
    } on ApiException catch (e) {
      // Missing avatar: HTTP 404, or Storage's HTTP 400 carrying
      // statusCode 404 / "Object not found" in the body. Anything
      // else still aborts so a real file is never orphaned.
      final missing =
          e.status == 404 ||
          e.code == '404' ||
          e.message.toLowerCase().contains('object not found');
      if (!missing) rethrow;
    }
    await rpc('delete_account_now');
    session = null;
    await _sessionWrites;
  }

  String? _verifier;
  String? _pkcePurpose;

  /// Purpose of the PKCE flow whose code was just exchanged
  /// ('recovery', 'signup', 'email_change', 'oauth'), so the app can
  /// route a recovery link to the new-password screen. Null after
  /// any other sign-in path.
  String? get lastPkcePurpose => _pkcePurpose;
  static const _kVerifier = 'anivio_pkce_verifier_v1';
  static const _kPkcePurpose = 'anivio_pkce_purpose_v1';

  /// Redirect the browser returns to after Google. Must be in Supabase > Auth > URL Configuration.
  static const oauthRedirect = 'anivio://login-callback';

  /// Starts a PKCE flow: stores a fresh verifier on this device and
  /// returns its challenge. Email links (signup, resend, recovery,
  /// email change) and Google all use it, so a link minted for
  /// somebody else's account cannot sign this phone into it — the
  /// returning code only exchanges with the verifier kept here.
  Future<String> _startPkce(String purpose) async {
    final rnd = Random.secure();
    _verifier = base64Url
        .encode(List<int>.generate(48, (_) => rnd.nextInt(256)))
        .replaceAll('=', '');
    // Android may kill the app while the browser/mail app is in
    // front; the verifier must survive that or the returning code
    // cannot be exchanged.
    _pkcePurpose = purpose;
    await _store.write(key: _kVerifier, value: _verifier);
    await _store.write(key: _kPkcePurpose, value: purpose);
    return base64Url
        .encode(sha256.convert(utf8.encode(_verifier!)).bytes)
        .replaceAll('=', '');
  }

  /// Starts Google sign-in (PKCE). Returns the URL to open in the browser.
  Future<Uri> oauthUrl(String provider) async {
    final challenge = await _startPkce('oauth');
    return Uri.parse('$url/auth/v1/authorize').replace(
      queryParameters: {
        'provider': provider,
        'redirect_to': oauthRedirect,
        'code_challenge': challenge,
        'code_challenge_method': 's256',
        // Always show Google's account picker instead of silently
        // reusing whichever account the browser remembers.
        'prompt': 'select_account',
      },
    );
  }

  /// Handles the anivio://login-callback?code=... link. Returns true if it was ours and signed in.
  Future<bool> completeOAuth(Uri link) async {
    if (link.scheme != 'anivio' || link.host != 'login-callback') return false;
    final code = link.queryParameters['code'];
    var v = _verifier;
    if (v == null) {
      try {
        v = await _store.read(key: _kVerifier);
        _pkcePurpose = await _store.read(key: _kPkcePurpose);
      } catch (_) {}
    }
    if (code == null || v == null) return false;
    final j = await _send(
      () => _http.post(
        Uri.parse('$url/auth/v1/token?grant_type=pkce'),
        headers: _headers(auth: false),
        body: jsonEncode({'auth_code': code, 'code_verifier': v}),
      ),
    );
    session = _toSession(j);
    if (session != null) {
      _verifier = null;
      try {
        await _store.delete(key: _kVerifier);
        await _store.delete(key: _kPkcePurpose);
      } catch (_) {}
      try {
        await (await SharedPreferences.getInstance()).remove(_kVerifier);
      } catch (_) {}
    }
    return session != null;
  }

  /// Sends the reset email. The link returns to the app (anivio://login-callback).
  Future<void> requestPasswordReset(String email) async {
    final challenge = await _startPkce('recovery');
    await _send(
      () => _http.post(
        Uri.parse(
          '$url/auth/v1/recover?redirect_to=${Uri.encodeQueryComponent(oauthRedirect)}',
        ),
        headers: _headers(auth: false),
        body: jsonEncode({
          'email': email,
          'code_challenge': challenge,
          'code_challenge_method': 's256',
        }),
      ),
    );
  }

  /// Fragment links carry raw session tokens. They are never
  /// accepted: anyone can mint one for their own account and send
  /// it to a victim, signing the victim's phone into the attacker's
  /// account. Email flows return a PKCE code instead (completeOAuth)
  /// that only exchanges with this device's stored verifier.
  Future<bool> completeRecovery(Uri link) async => false;

  Future<bool> completeFragmentSession(Uri link) async => false;

  Future<void> updatePassword(String newPassword) {
    if (!signedIn) throw ApiException('not signed in');
    return _send(
      () => _http.put(
        Uri.parse('$url/auth/v1/user'),
        headers: _headers(),
        body: jsonEncode({'password': newPassword}),
      ),
    );
  }

  Future<void> signOut() async {
    final s = session;
    session = null;
    await _sessionWrites;
    if (s == null || !configured) return;
    try {
      await _http
          .post(
            Uri.parse('$url/auth/v1/logout'),
            headers: {
              'apikey': anonKey,
              'Authorization': 'Bearer ${s.accessToken}',
            },
          )
          .timeout(const Duration(seconds: 12));
    } catch (_) {}
  }

  Future<List<dynamic>> select(String table, {String query = ''}) async =>
      (await _send(
        () => _http.get(
          Uri.parse('$url/rest/v1/$table?$query'),
          headers: _headers(),
        ),
      )) as List<dynamic>;

  /// Fetch a complete snapshot before reconciling local deletions. The query
  /// must use a stable, unique order. A missing range/count or a failed later
  /// page is an error, never evidence that local rows were deleted remotely.
  Future<List<dynamic>> selectAll(String table, {required String query}) async {
    final userId = session?.userId;
    final rows = <dynamic>[];
    int? total;
    const pageSize = 500;
    while (true) {
      if (userId != session?.userId) {
        throw ApiException('account changed', code: 'account_changed');
      }
      final offset = rows.length;
      String? contentRange;
      final page = await _send(
        () => _http.get(
          Uri.parse(
            '$url/rest/v1/$table?$query&offset=$offset&limit=$pageSize',
          ),
          headers: {..._headers(), 'Prefer': 'count=exact'},
        ),
        onResponse: (response) =>
            contentRange = response.headers['content-range'],
      );
      final range = RegExp(r'^(?:(\d+)-(\d+)|\*)/(\d+)$')
          .firstMatch(contentRange ?? '');
      if (page is! List || range == null) {
        throw ApiException(
          'incomplete server snapshot',
          code: 'incomplete_snapshot',
        );
      }
      final pageTotal = int.parse(range[3]!);
      total ??= pageTotal;
      if (pageTotal != total ||
          (page.isNotEmpty &&
              (int.tryParse(range[1] ?? '') != offset ||
                  int.tryParse(range[2] ?? '') != offset + page.length - 1)) ||
          (page.isEmpty && offset != total) ||
          offset + page.length > total) {
        throw ApiException(
          'server snapshot changed',
          code: 'incomplete_snapshot',
        );
      }
      rows.addAll(page);
      if (rows.length == total) return rows;
    }
  }

  /// Calls a Postgres function (security definer RPC) with the signed-in user's token.
  Future<dynamic> rpc(String fn, [Map<String, dynamic> args = const {}]) =>
      _send(
        () => _http.post(
          Uri.parse('$url/rest/v1/rpc/$fn'),
          headers: _headers(),
          body: jsonEncode(args),
        ),
      );

  Future<dynamic> insert(String table, Map<String, dynamic> row) => _send(
    () => _http.post(
      Uri.parse('$url/rest/v1/$table'),
      headers: {..._headers(), 'Prefer': 'return=minimal'},
      body: jsonEncode(row),
    ),
  );

  Future<void> upsert(
    String table,
    Map<String, dynamic> row, {
    String onConflict = '',
  }) => _send(
    () => _http.post(
      Uri.parse(
        '$url/rest/v1/$table${onConflict.isEmpty ? '' : '?on_conflict=$onConflict'}',
      ),
      headers: {
        ..._headers(),
        'Prefer': 'resolution=merge-duplicates,return=minimal',
      },
      body: jsonEncode(row),
    ),
  );

  /// Bulk upsert: one request for many rows (PostgREST accepts a
  /// JSON array), instead of one request per row.
  Future<void> upsertAll(
    String table,
    List<Map<String, dynamic>> rows, {
    String onConflict = '',
  }) => _send(
    () => _http.post(
      Uri.parse(
        '$url/rest/v1/$table${onConflict.isEmpty ? '' : '?on_conflict=$onConflict'}',
      ),
      headers: {
        ..._headers(),
        'Prefer': 'resolution=merge-duplicates,return=minimal',
      },
      body: jsonEncode(rows),
    ),
  );

  Future<void> patch(String table, String filter, Map<String, dynamic> body) =>
      _send(
        () => _http.patch(
          Uri.parse('$url/rest/v1/$table?$filter'),
          headers: {..._headers(), 'Prefer': 'return=minimal'},
          body: jsonEncode(body),
        ),
      );

  Future<void> delete(String table, String filter) => _send(
    () => _http.delete(
      Uri.parse('$url/rest/v1/$table?$filter'),
      headers: _headers(),
    ),
  );

  /// Uploads the cropped avatar PNG to the public `avatars` bucket
  /// (migration 0018: owner writes own folder, anyone reads) and
  /// returns its relative storage reference for profiles.avatar_url
  /// (resolved against this project's host when displayed). Throws
  /// ApiException when the bucket/policies are not applied yet —
  /// the caller keeps the local copy and says so honestly.
  Future<String> uploadAvatarPng(Uint8List bytes) async {
    final userId = session?.userId;
    if (!signedIn || userId == null || userId.isEmpty) {
      throw ApiException('not signed in');
    }
    final path = '$userId/avatar.png';
    await _send(
      () => _http.post(
        Uri.parse('$url/storage/v1/object/avatars/$path'),
        headers: {
          ..._headers(),
          'Content-Type': 'image/png',
          'x-upsert': 'true',
        },
        body: bytes,
      ),
    );
    final v = DateTime.now().millisecondsSinceEpoch;
    return 'anivio-avatar-storage:$path?v=$v';
  }
}
