import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'import_keys.dart';
import 'import_models.dart';

/// Anime Witcher import client — in-app only, via the Firebase REST APIs.
///
/// Evidence: `FireStoreHelper.java` (collection names, `episodes_watched`
/// doc shape), `LastWatchedModel.java`, `AnimeListFragmentByIds.java`
/// (`anime_doc_id` fields), `HomeActivity.java` (silent registration), and
/// REPORT.md §7.
///
/// - No REST API of its own: the catalog and user data live in Google
///   Cloud Firestore, project `animewitcher-1c66d`. This client uses the
///   public Firestore REST API over plain HTTPS, so it needs no Firebase
///   plugin, no google-services.json, and no native config:
///   `GET https://firestore.googleapis.com/v1/projects/{project}/
///   databases/(default)/documents/users/{uid}/...` with the user's ID
///   token as a Bearer token.
/// - Auth: the user's own Witcher account (email + password) through the
///   IdentityToolkit REST API (`accounts:signInWithPassword`). The
///   original app silently registers accounts with a fixed default
///   password — that behaviour is a security flaw and is NOT replicated
///   here: the user enters their own credentials, the password lives only
///   in memory for the one call, and only the ID token / uid are stored
///   (secure storage, deleted on disconnect).
/// - User data read:
///   `users/{uid}/episodes_watched/{animeDocId}` — doc with an
///   `episodes_watched` array of episode ids plus
///   `last_episode_watched_id` (FireStoreHelper.updateEpisodesWatched);
///   `users/{uid}/user_anime` — status list docs with `anime_doc_id`;
///   `users/{uid}/fav_anime` — favorite docs with `anime_doc_id`;
///   `users/{uid}/last_watched` — docs with `anime_doc_id` + server
///   timestamp only (NO episode number, NO position).
/// - Episode ids are mapped to episode numbers through
///   `anime_list/{animeDocId}/episodes_summery/summery` (array of
///   `{doc_id, name}`) when the id itself carries no number.
/// - Anime docs (`anime_list/{docId}`) carry `mal_id` plus Arabic titles,
///   which is the strong matching key.
///
/// The Firebase web API key is a public client key, not a secret: build
/// define wins, embedded fallback otherwise (import_keys.dart). The
/// project id defaults to the public
/// `animewitcher-1c66d` and can be overridden with
/// `--dart-define=WITCHER_FIREBASE_PROJECT_ID`.
///
/// Known limitation: Witcher creates its accounts silently inside its own
/// app, so a user may not know the email/password it registered. The
/// connect screen says so. Nothing here guesses credentials.

class WitcherSession {
  const WitcherSession({
    required this.uid,
    required this.idToken,
    this.refreshToken,
  });
  final String uid;
  final String idToken;
  final String? refreshToken;
}

class AnimeWitcherClient {
  AnimeWitcherClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
    this.loginTimeout = const Duration(seconds: 15),
    String? projectId,
    String? apiKey,
  }) : _http = client ?? http.Client(),
       projectId = projectId ?? defaultProjectId,
       apiKey = apiKey ?? defaultApiKey;

  /// Public Firebase project id (from the decompiled app). Override with
  /// --dart-define=WITCHER_FIREBASE_PROJECT_ID=...
  static const defaultProjectId = String.fromEnvironment(
    'WITCHER_FIREBASE_PROJECT_ID',
    defaultValue: 'animewitcher-1c66d',
  );

  /// Firebase web API key (public client key). NEVER commit a value:
  /// pass --dart-define=WITCHER_FIREBASE_API_KEY=... at build time.
  /// Empty means "not configured".
  static const _defineKey = String.fromEnvironment('WITCHER_FIREBASE_API_KEY');
  static String get defaultApiKey =>
      _defineKey.isNotEmpty ? _defineKey : embeddedWitcherApiKey;

  /// True when a Firebase API key is available (build-time define or
  /// injected). Instance-level so tests can inject one.
  bool get isConfigured => apiKey.isNotEmpty;

  final String projectId;
  final String apiKey;

  static const _identityBase = 'https://identitytoolkit.googleapis.com/v1';
  static const _firestoreBase = 'https://firestore.googleapis.com/v1';

  final http.Client _http;
  final Duration timeout;

  /// Per-attempt sign-in cap (one retry on network/timeout).
  final Duration loginTimeout;

  void _requireConfigured() {
    if (!isConfigured) {
      throw ImportException(
        'الاتصال بانمي ويتشر مش مضبوط في هذا الإصدار.',
        code: 'not-configured',
      );
    }
  }

  Future<WitcherSession> signIn(String email, String password) async {
    _requireConfigured();
    final uri = Uri.parse(
      '$_identityBase/accounts:signInWithPassword?key=$apiKey',
    );
    http.Response res;
    // One retry on a network/timeout fault: a single dropped
    // connection must not end the connect. Coded faults keep
    // timeout («طوّل») distinct from unreachable and from wrong
    // credentials.
    for (var attempt = 0; ; attempt++) {
      try {
        res = await _http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'email': email,
                'password': password,
                'returnSecureToken': true,
              }),
            )
            .timeout(loginTimeout);
        break;
      } on TimeoutException {
        if (attempt > 0) {
          throw ImportException(
            'طوّل خادم انمي ويتشر في الرد وما تمّش الدخول. تحقق من الاتصال وجرّب مرة ثانية.',
            code: 'timeout',
          );
        }
      } catch (_) {
        if (attempt > 0) {
          throw ImportException(
            'تعذّر الوصول لخادم انمي ويتشر. تحقق من الاتصال أو جرّب اتصالاً آخر.',
            code: 'network',
          );
        }
      }
    }
    final body = _decodeJson(res);
    if (res.statusCode != 200) {
      final message = _errorMessage(body);
      // INVALID_LOGIN_CREDENTIALS is Firebase's current spelling;
      // the older pair still appears on some projects.
      if (message.contains('INVALID_LOGIN_CREDENTIALS') ||
          message.contains('INVALID_PASSWORD') ||
          message.contains('EMAIL_NOT_FOUND')) {
        throw ImportException(
          'البريد أو كلمة السر غير صحيحة لحساب انمي ويتشر.',
          code: 'invalid-credentials',
        );
      }
      if (message.contains('INVALID_EMAIL')) {
        throw ImportException(
          'اكتب بريد حسابك في انمي ويتشر بصيغة صحيحة.',
          code: 'invalid-email',
        );
      }
      if (message.contains('USER_DISABLED')) {
        throw ImportException('حساب انمي ويتشر هذا موقوف.', code: 'disabled');
      }
      if (message.contains('TOO_MANY_ATTEMPTS')) {
        throw ImportException(
          'محاولات كثيرة فاشلة. انتظر قليلاً ثم حاول مجدداً.',
          code: 'too-many-attempts',
        );
      }
      if (message.contains('OPERATION_NOT_ALLOWED') ||
          message.contains('API_KEY_INVALID') ||
          message.contains('API key not valid')) {
        throw ImportException(
          'الاتصال بانمي ويتشر مش مضبوط في هذا الإصدار.',
          code: 'not-configured',
        );
      }
      throw ImportException('تعذّر تسجيل الدخول إلى انمي ويتشر.');
    }
    final uid = _string(body['localId']);
    final idToken = _string(body['idToken']);
    if (uid == null || uid.isEmpty || idToken == null || idToken.isEmpty) {
      throw ImportException('رجع خادم انمي ويتشر رداً غير مفهوم.');
    }
    return WitcherSession(
      uid: uid,
      idToken: idToken,
      refreshToken: _string(body['refreshToken']),
    );
  }

  /// Refreshes an expired ID token with the stored refresh token
  /// (IdentityToolkit securetoken endpoint). Returns null when the
  /// refresh fails — the caller then asks the user to sign in again.
  /// Without this, a stored token older than ~1 hour made every later
  /// fetch fail with "session expired" and the only recovery was a
  /// full disconnect/reconnect.
  Future<WitcherSession?> refreshSession(WitcherSession session) async {
    final refreshToken = session.refreshToken;
    if (!isConfigured || refreshToken == null || refreshToken.isEmpty) {
      return null;
    }
    http.Response res;
    try {
      res = await _http
          .post(
            Uri.parse(
              'https://securetoken.googleapis.com/v1/token?key=$apiKey',
            ),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'grant_type': 'refresh_token',
              'refresh_token': refreshToken,
            }),
          )
          .timeout(timeout);
    } catch (_) {
      return null;
    }
    if (res.statusCode != 200) return null;
    dynamic body;
    try {
      // JSON is UTF-8 by spec; res.body falls back to Latin-1 when the
      // server omits a charset, which garbles Arabic names.
      body = jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      return null;
    }
    if (body is! Map<String, dynamic>) return null;
    final idToken = _string(body['id_token']);
    if (idToken == null || idToken.isEmpty) return null;
    return WitcherSession(
      uid: _string(body['user_id']) ?? session.uid,
      idToken: idToken,
      refreshToken: _string(body['refresh_token']) ?? refreshToken,
    );
  }

  /// The user document id is NOT reliably the uid: email signup
  /// creates `users/{uid}`, but Google-created accounts use an
  /// auto-ID doc with a `uid` field (SocialSignInActivity in the
  /// decompiled app). Resolve via the same uid query the app uses;
  /// fall back to the uid on any failure.
  Future<String> _resolveUserDocId(WitcherSession session) async {
    try {
      final uri = Uri.parse(
        '$_firestoreBase/projects/$projectId/databases/(default)/documents:runQuery',
      );
      final res = await _http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${session.idToken}',
            },
            body: jsonEncode({
              'structuredQuery': {
                'from': [
                  {'collectionId': 'users'},
                ],
                'where': {
                  'fieldFilter': {
                    'field': {'fieldPath': 'uid'},
                    'op': 'EQUAL',
                    'value': {'stringValue': session.uid},
                  },
                },
                'limit': 2,
              },
            }),
          )
          .timeout(timeout);
      if (res.statusCode != 200) return session.uid;
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is List) {
        for (final row in body) {
          if (row is Map && row['document'] is Map) {
            final name = (row['document'] as Map)['name'];
            if (name is String && name.contains('/users/')) {
              return name.split('/users/').last;
            }
          }
        }
      }
    } catch (_) {
      // Fall through to uid.
    }
    return session.uid;
  }

  Future<ImportedHistory> fetchHistory(WitcherSession session) async {
    _requireConfigured();
    final warnings = <String>[];
    final byAnime = <String, ImportedAnime>{};
    final uid = await _resolveUserDocId(session);

    // 1. Watched episode ids per anime.
    final watchedDocs = await _listDocuments(
      session,
      'users/$uid/episodes_watched',
    );
    final episodeSummaries = <String, Map<String, int>>{};
    for (final doc in watchedDocs) {
      final animeDocId = _docId(doc);
      if (animeDocId == null || animeDocId.isEmpty) continue;
      final fields = _fields(doc);
      final rawIds = _arrayStrings(fields['episodes_watched']);
      final numbers = <int>{};
      for (final rawId in rawIds) {
        final direct = _episodeNumberFromId(rawId);
        if (direct != null) {
          numbers.add(direct);
          continue;
        }
        // Resolve through the episode summary document.
        final summary = episodeSummaries[animeDocId] ??= await _episodeSummary(
          session,
          animeDocId,
        );
        final mapped = summary[rawId];
        if (mapped != null) numbers.add(mapped);
      }
      final current = byAnime[animeDocId];
      byAnime[animeDocId] =
          (current ??
                  ImportedAnime(sourceId: animeDocId, titleAr: '', titleEn: ''))
              .copyWith(
                watchedEpisodes: {...?current?.watchedEpisodes, ...numbers},
              );
      if (rawIds.isNotEmpty && numbers.isEmpty) {
        warnings.add('episodes-unresolved:$animeDocId');
        byAnime[animeDocId] = byAnime[animeDocId]!.copyWith(
          note: 'episodes-unresolved',
        );
      }
    }

    // 2. Status list.
    try {
      for (final doc in await _listDocuments(
        session,
        'users/$uid/user_anime',
      )) {
        final animeDocId = _animeDocId(doc);
        if (animeDocId == null) continue;
        final status = _statusFromFields(_fields(doc));
        final current = byAnime[animeDocId];
        byAnime[animeDocId] =
            (current ??
                    ImportedAnime(
                      sourceId: animeDocId,
                      titleAr: '',
                      titleEn: '',
                    ))
                .copyWith(listStatus: status ?? current?.listStatus);
      }
    } catch (_) {
      warnings.add('lists-unavailable');
    }

    // 3. Favorites.
    try {
      for (final doc in await _listDocuments(session, 'users/$uid/fav_anime')) {
        final animeDocId = _animeDocId(doc);
        if (animeDocId == null) continue;
        final current = byAnime[animeDocId];
        byAnime[animeDocId] =
            (current ??
                    ImportedAnime(
                      sourceId: animeDocId,
                      titleAr: '',
                      titleEn: '',
                    ))
                .copyWith(favorite: true);
      }
    } catch (_) {
      warnings.add('lists-unavailable');
    }

    // 4. Last watched (anime + date only — no episode, no position).
    try {
      for (final doc in await _listDocuments(
        session,
        'users/$uid/last_watched',
      )) {
        final animeDocId = _animeDocId(doc);
        if (animeDocId == null) continue;
        final at = _timestamp(_fields(doc)['date']);
        final current = byAnime[animeDocId];
        byAnime[animeDocId] =
            (current ??
                    ImportedAnime(
                      sourceId: animeDocId,
                      titleAr: '',
                      titleEn: '',
                    ))
                .copyWith(lastWatchedAt: at ?? current?.lastWatchedAt);
      }
    } catch (_) {
      warnings.add('lists-unavailable');
    }

    // 5. Anime docs for titles + mal_id (strong matching key).
    // Independent reads: small parallel batches, not one-by-one
    // (a large library meant hundreds of sequential round trips).
    final animeList = byAnime.values.toList();
    const batchSize = 6;
    for (var i = 0; i < animeList.length; i += batchSize) {
      await Future.wait(
        animeList.skip(i).take(batchSize).map((anime) async {
          try {
            final doc = await _getDocument(
              session,
              'anime_list/${anime.sourceId}',
            );
            if (doc == null) return;
            final fields = _fields(doc);
            final titleAr = _string(_decodeValue(fields['name'])) ?? '';
            final titleEn =
                _string(
                  _decodeValue(fields['english_name'] ?? fields['name_en']),
                ) ??
                '';
            final malId = _asInt(
              _decodeValue(fields['mal_id'] ?? fields['malId']),
            );
            final year = _yearFromDetails(fields['details']);
            final current = byAnime[anime.sourceId] ?? anime;
            byAnime[anime.sourceId] = current.copyWith(
              titleAr: titleAr.isNotEmpty ? titleAr : current.titleAr,
              titleEn: titleEn.isNotEmpty ? titleEn : current.titleEn,
              malId: malId ?? current.malId,
              year: year ?? current.year,
            );
          } catch (_) {
            warnings.add('anime-doc-failed:${anime.sourceId}');
          }
        }),
      );
    }

    return ImportedHistory(
      provider: ImportProvider.animeWitcher,
      items: byAnime.values.toList(),
      fetchedAt: DateTime.now(),
      warnings: warnings,
    );
  }

  /// doc_id -> episode number from the episodes summary document.
  Future<Map<String, int>> _episodeSummary(
    WitcherSession session,
    String animeDocId,
  ) async {
    final out = <String, int>{};
    try {
      final doc = await _getDocument(
        session,
        'anime_list/$animeDocId/episodes_summery/summery',
      );
      if (doc == null) return out;
      final episodes = _arrayMaps(_fields(doc)['episodes']);
      for (var i = 0; i < episodes.length; i++) {
        final ep = episodes[i];
        final docId = _string(ep['doc_id'] ?? ep['docId']);
        if (docId == null || docId.isEmpty) continue;
        final number = _episodeNumberFromName(_string(ep['name'])) ?? i + 1;
        out[docId] = number;
      }
    } catch (_) {
      // Unresolvable summary: callers keep the raw ids and warn.
    }
    return out;
  }

  /// Episode number from an episode id: leading digits win ("001" -> 1,
  /// "ep_12" -> 12). Returns null when the id carries no number.
  static int? _episodeNumberFromId(String id) {
    final match = RegExp(r'\d+').firstMatch(id);
    if (match == null) return null;
    final number = int.tryParse(match.group(0)!);
    return number != null && number > 0 ? number : null;
  }

  static int? _episodeNumberFromName(String? name) {
    if (name == null) return null;
    final match = RegExp(r'\d+').firstMatch(name);
    if (match == null) return null;
    final number = int.tryParse(match.group(0)!);
    return number != null && number > 0 ? number : null;
  }

  static int? _yearFromDetails(dynamic details) {
    final decoded = _decodeValue(details);
    if (decoded is! Map<String, dynamic>) return null;
    for (final key in ['season', 'year']) {
      final text = _string(decoded[key]);
      if (text == null) continue;
      final match = RegExp(r'(19|20)\d{2}').firstMatch(text);
      if (match != null) return int.tryParse(match.group(0)!);
    }
    return null;
  }

  static String? _statusFromFields(Map<String, dynamic> fields) {
    const map = {
      'watching': 'watching',
      'watched': 'completed',
      'completed': 'completed',
      'plan_to_watch': 'planned',
      'planned': 'planned',
      'on_hold': 'onhold',
      'onhold': 'onhold',
      'dropped': 'dropped',
    };
    for (final key in ['status', 'list_status', 'anime_status', 'type']) {
      final raw = _string(_decodeValue(fields[key]));
      if (raw == null) continue;
      final mapped = map[raw.trim().toLowerCase()];
      if (mapped != null) return mapped;
    }
    return null;
  }

  /// Lists every document in a collection (paged). Throws [ImportException]
  /// on auth failure or HTTP errors; callers decide whether it is fatal.
  Future<List<Map<String, dynamic>>> _listDocuments(
    WitcherSession session,
    String collection,
  ) async {
    final docs = <Map<String, dynamic>>[];
    String? pageToken;
    do {
      final query = <String, String>{'pageSize': '100'};
      if (pageToken != null) query['pageToken'] = pageToken;
      final uri = Uri.parse(
        '$_firestoreBase/projects/$projectId/databases/(default)/documents/$collection',
      ).replace(queryParameters: query);
      final res = await _authorizedGet(session, uri);
      final body = _decodeJson(res);
      if (res.statusCode == 401) {
        throw ImportException(
          'انتهت جلسة انمي ويتشر. سجّل الدخول مجدداً.',
          code: 'auth',
        );
      }
      if (res.statusCode == 403) {
        throw ImportException(
          'لا يسمح انمي ويتشر بقراءة هذه البيانات من هذا الحساب.',
          code: 'forbidden',
        );
      }
      if (res.statusCode != 200) {
        throw ImportException('رفض خادم انمي ويتشر الطلب، جرّب لاحقاً.');
      }
      final list = body['documents'];
      if (list is List) docs.addAll(list.whereType<Map<String, dynamic>>());
      pageToken = _string(body['nextPageToken']);
    } while (pageToken != null && pageToken.isNotEmpty);
    return docs;
  }

  Future<Map<String, dynamic>?> _getDocument(
    WitcherSession session,
    String path,
  ) async {
    final uri = Uri.parse(
      '$_firestoreBase/projects/$projectId/databases/(default)/documents/$path',
    );
    final res = await _authorizedGet(session, uri);
    if (res.statusCode == 404) return null;
    if (res.statusCode == 401) {
      throw ImportException(
        'انتهت جلسة انمي ويتشر. سجّل الدخول مجدداً.',
        code: 'auth',
      );
    }
    if (res.statusCode == 403) {
      throw ImportException(
        'لا يسمح انمي ويتشر بقراءة هذه البيانات من هذا الحساب.',
        code: 'forbidden',
      );
    }
    if (res.statusCode != 200) {
      throw ImportException('رفض خادم انمي ويتشر الطلب، جرّب لاحقاً.');
    }
    final body = _decodeJson(res);
    return body is Map<String, dynamic> ? body : null;
  }

  /// GETs are idempotent: retry once on a network/timeout fault or
  /// a 5xx before failing, with timeout coded apart from network.
  Future<http.Response> _authorizedGet(WitcherSession session, Uri uri) async {
    for (var attempt = 0; ; attempt++) {
      try {
        final res = await _http
            .get(
              uri,
              headers: {
                'Authorization': 'Bearer ${session.idToken}',
                'Accept': 'application/json',
              },
            )
            .timeout(timeout);
        if (res.statusCode >= 500 && attempt == 0) continue;
        return res;
      } on TimeoutException {
        if (attempt > 0) {
          throw ImportException(
            'طوّل خادم انمي ويتشر في الرد. تحقق من الاتصال وجرّب مرة ثانية.',
            code: 'timeout',
          );
        }
      } catch (_) {
        if (attempt > 0) {
          throw ImportException(
            'تعذّر الاتصال بخادم انمي ويتشر. تحقق من الاتصال وجرّب مرة ثانية.',
            code: 'network',
          );
        }
      }
    }
  }

  dynamic _decodeJson(http.Response res) {
    try {
      // JSON is UTF-8 by spec; res.body falls back to Latin-1 when the
      // server omits a charset, which garbles Arabic names.
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      throw ImportException('رجع خادم انمي ويتشر رداً غير مفهوم.');
    }
  }

  static String _errorMessage(dynamic body) {
    if (body is Map<String, dynamic>) {
      final error = body['error'];
      if (error is Map<String, dynamic>) return _string(error['message']) ?? '';
    }
    return '';
  }

  /// Document id: last segment of the resource name.
  static String? _docId(Map<String, dynamic> doc) {
    final name = _string(doc['name']);
    if (name == null || name.isEmpty) return null;
    final parts = name.split('/');
    return parts.isEmpty ? null : parts.last;
  }

  /// The anime doc id a user-list document points at: its `anime_doc_id`
  /// field (with any `anime_list/` prefix stripped), else the doc id.
  static String? _animeDocId(Map<String, dynamic> doc) {
    final fields = _fields(doc);
    final raw = _string(
      _decodeValue(fields['anime_doc_id'] ?? fields['animeDocId']),
    );
    if (raw != null && raw.isNotEmpty) {
      return raw.replaceFirst('anime_list/', '');
    }
    return _docId(doc);
  }

  /// Raw Firestore `fields` map (values still in typed form).
  static Map<String, dynamic> _fields(Map<String, dynamic> doc) {
    final fields = doc['fields'];
    return fields is Map<String, dynamic> ? fields : const {};
  }

  /// Decodes one Firestore typed value to plain Dart (String/int/double/
  /// bool/DateTime/List/Map/null). Unknown shapes yield null.
  static dynamic _decodeValue(dynamic value) {
    if (value is! Map<String, dynamic>) return value;
    if (value.containsKey('stringValue')) {
      return value['stringValue'] as String?;
    }
    if (value.containsKey('integerValue')) {
      return int.tryParse('${value['integerValue']}');
    }
    if (value.containsKey('doubleValue')) {
      final raw = value['doubleValue'];
      return raw is num ? raw.toDouble() : double.tryParse('$raw');
    }
    if (value.containsKey('booleanValue')) {
      return value['booleanValue'] as bool?;
    }
    if (value.containsKey('timestampValue')) return _timestamp(value);
    if (value.containsKey('nullValue')) return null;
    if (value.containsKey('arrayValue')) {
      final array = value['arrayValue'];
      if (array is Map<String, dynamic>) {
        final values = array['values'];
        if (values is List) return [for (final v in values) _decodeValue(v)];
      }
      return const [];
    }
    if (value.containsKey('mapValue')) {
      final map = value['mapValue'];
      if (map is Map<String, dynamic>) {
        final fields = map['fields'];
        if (fields is Map<String, dynamic>) {
          return {for (final e in fields.entries) e.key: _decodeValue(e.value)};
        }
      }
      return const {};
    }
    return null;
  }

  static List<String> _arrayStrings(dynamic typedValue) {
    final decoded = _decodeValue(typedValue);
    if (decoded is! List) return const [];
    return [
      for (final v in decoded)
        if (v is String) v,
    ];
  }

  static List<Map<String, dynamic>> _arrayMaps(dynamic typedValue) {
    final decoded = _decodeValue(typedValue);
    if (decoded is! List) return const [];
    return decoded.whereType<Map<String, dynamic>>().toList();
  }

  static DateTime? _timestamp(dynamic typedValue) {
    if (typedValue is Map<String, dynamic>) {
      final raw = typedValue['timestampValue'];
      if (raw is String) return DateTime.tryParse(raw);
      return _timestamp(raw);
    }
    if (typedValue is String) return DateTime.tryParse(typedValue);
    return null;
  }

  static String? _string(dynamic value) {
    if (value == null) return null;
    if (value is String) return value;
    if (value is num) return value.toString();
    return null;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}
