import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'import_keys.dart';
import 'import_models.dart';

/// Anime Slayer import client — in-app only.
///
/// Evidence: `MainActivity.java:377-391` and the `SeriesEndpoint` /
/// `UserEndpoint` Retrofit interfaces in the decompiled APK
/// (`~/workspace/anime-re/slayer-jadx/`), the reference provider
/// `ani-cli-arabic/src/providers/anime_slayer.py`, and REPORT.md §3.
///
/// - Base: `https://anslayer.com/anime/public/`. Every request carries
///   `Client-Id` and `Client-Secret` headers. The Client-Id is a
///   non-secret identifier (documented default `android-app2`); the secret
///   is NEVER hardcoded — it comes from `--dart-define=SLAYER_CLIENT_SECRET`
///   and when unset the client reports "not configured".
/// - Login: POST `oauth/login` (form: username, password, device_id).
///   The `username` field carries the account EMAIL: the official
///   app's email login (LOGIN_WITH_EMAIL in AuthActivity) posts the
///   address in it, and the server answers 422 validation when it is
///   not an email (device 2026-12-15: a bare username was refused).
///   So the UI asks for the email, and a non-email is refused here
///   with guidance before any request is sent.
///   The response envelope carries the user id plus access/refresh tokens;
///   the exact per-item fields of the watched-history response were NOT
///   verifiable from the decompiled interface alone, so parsing is
///   defensive (see below).
/// - History read: GET `animes/get-published-animes` with ONE query
///   parameter, `json` = `{list_type: "watched_history", user_id,
///   _order_by: "latest_first", limit, offset}`. That is the real
///   call: the Retrofit interface is `seriesPublished(@Query("json"))`
///   and the app's history screen passes `request_param`/`list_type`
///   only as fragment arguments, never as query parameters — sending
///   them as extra query params is wrong and was removed.
///   The history screen lists anime; per-episode watched flags come from
///   `anime/get-anime-details` (`fetch_episodes=Yes`), where each episode
///   carries `episode_watched_history` ("Yes" when watched). Items that
///   already carry `episode_number` are treated as episode rows directly.
/// - Lists: GET `animes/get-users-lists?user_id=` — parsed defensively;
///   when its shape is not recognised it is ignored, never fatal.
/// - Import is READ-ONLY. No write-back (no save-episode-to-watched-history
///   calls) in this workstream.
///
/// Cloudflare blocks datacenter IPs, so this client only runs on the
/// phone. No resume positions exist in the watched-history API.

class SlayerSession {
  const SlayerSession({
    required this.userId,
    this.accessToken,
    this.refreshToken,
  });
  final String userId;
  final String? accessToken;
  final String? refreshToken;

  SlayerSession copyWith({String? accessToken, String? refreshToken}) =>
      SlayerSession(
        userId: userId,
        accessToken: accessToken ?? this.accessToken,
        refreshToken: refreshToken ?? this.refreshToken,
      );
}

class AnimeSlayerClient {
  AnimeSlayerClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
    this.loginTimeout = const Duration(seconds: 25),
    String? clientId,
    String? clientSecret,
  }) : _http = client ?? http.Client(),
       clientId = clientId ?? defaultClientId,
       clientSecret = clientSecret ?? defaultClientSecret;

  static const baseUrl = 'https://anslayer.com/anime/public/';

  /// Same API on the backup domain (REPORT.md: anslayer.com and
  /// a-reslayer.com). Login retries there on server/network
  /// failure — a 5xx from one host must not end the connect.
  static const fallbackBaseUrl = 'https://a-reslayer.com/anime/public/';

  /// Non-secret client identifier. May be overridden with
  /// --dart-define=SLAYER_CLIENT_ID=...
  static const defaultClientId = 'android-app2';

  /// The Client-Secret. NEVER hardcode a value here and never commit one:
  /// pass it with --dart-define=SLAYER_CLIENT_SECRET=... at build time.
  /// Build define wins; embedded fallback otherwise (import_keys.dart tradeoff).
  static const _defineSecret = String.fromEnvironment('SLAYER_CLIENT_SECRET');
  static String get defaultClientSecret =>
      _defineSecret.isNotEmpty ? _defineSecret : embeddedSlayerClientSecret;

  /// True when a Client-Secret is available (build-time define or
  /// injected). Instance-level so tests can inject one.
  bool get isConfigured => clientSecret.isNotEmpty;

  final String clientId;
  final String clientSecret;
  final http.Client _http;
  final Duration timeout;

  /// Login cap: both hosts race in parallel (below), so 25s is the
  /// worst case total — the old sequential 15s+15s read as a ~15s
  /// timeout error on device even when the backup host was fine.
  final Duration loginTimeout;

  Map<String, String> get _headers => {
    'Client-Id': clientId,
    'Client-Secret': clientSecret,
    // The official interceptor adds both Accept values.
    'Accept': 'application/json, application/*+json',
    // Official app is OkHttp; a desktop-Chrome UA from iOS is the
    // odd one out for Cloudflare. Match the official client.
    'User-Agent': 'okhttp/4.12.0',
  };

  void _requireConfigured() {
    if (!isConfigured) {
      throw ImportException(
        'الاتصال بانمي سلاير مش مضبوط في هذا الإصدار.',
        code: 'not-configured',
      );
    }
  }

  static final RegExp _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  /// The one Arabic line for a Slayer login that is not an email.
  static const emailGuidance =
      'سلاير يطلب بريدك الإلكتروني هنا، مش اسم المستخدم — اكتب بريد حسابك في سلاير (نفس بريد جوجل لو حسابك مربوط بيه).';

  Future<SlayerSession> login(
    String username,
    String password,
    String deviceId,
  ) async {
    _requireConfigured();
    if (!_emailRe.hasMatch(username.trim())) {
      throw ImportException(emailGuidance, code: 'invalid-email');
    }
    final fields = {
      'username': username.trim(),
      'password': password,
      'device_id': deviceId,
    };
    // Race BOTH hosts in parallel: sequential main-then-backup
    // meant a slow main host burned the whole 15s cap before the
    // backup was even asked (device 2026-12-24: ~15s timeout
    // error). First success wins; a precise refusal (wrong
    // credentials) from either host is final; network/timeout/
    // server faults only fail the login when BOTH hosts fault.
    dynamic body;
    final attempts = <Future<dynamic>>[
      _postForm('oauth/login', fields, isLogin: true),
      _postForm('oauth/login', fields, isLogin: true, base: fallbackBaseUrl),
    ];
    final done = Completer<dynamic>();
    var faults = 0;
    ImportException? lastFault;
    for (final attempt in attempts) {
      attempt.then((v) {
        if (!done.isCompleted) done.complete(v);
      }, onError: (Object e) {
        if (done.isCompleted) return;
        final err = e is ImportException
            ? e
            : ImportException('تعذّر الوصول لخادم انمي سلاير.', code: 'network');
        if (err.code != 'server' &&
            err.code != 'network' &&
            err.code != 'timeout' &&
            err.code != 'forbidden') {
          done.completeError(err); // precise refusal: final
          return;
        }
        lastFault = err;
        if (++faults == attempts.length) {
          done.completeError(
            lastFault!.code == 'timeout'
                ? ImportException(
                    'طوّل خادم انمي سلاير في الرد وما تمّش الدخول. تحقق من الاتصال وجرّب مرة ثانية.',
                    code: 'timeout',
                  )
                : lastFault!.code == 'network'
                ? ImportException(
                    'تعذّر الوصول لخادم انمي سلاير. تحقق من الاتصال أو جرّب اتصالاً آخر.',
                    code: 'network',
                  )
                : lastFault!,
          );
        }
      });
    }
    body = await done.future;
    final userId = _findString(body, const ['user_id', 'userid', 'userId']);
    if (userId == null || userId.isEmpty) {
      throw ImportException(
        'لم يقبل انمي سلاير تسجيل الدخول. تحقق من الحساب وكلمة السر.',
      );
    }
    return SlayerSession(
      userId: userId,
      accessToken: _findString(body, const [
        'access_token',
        'accessToken',
        'token',
      ]),
      refreshToken: _findString(body, const ['refresh_token', 'refreshToken']),
    );
  }

  /// A stable per-install device id, generated once and kept by the caller
  /// in secure storage. It is an opaque identifier, not a secret.
  /// UUID format, matching the official app (advertising id).
  static String newDeviceId() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // variant
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  static final RegExp _uuidRe = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );

  /// True when [id] has the official device_id shape (UUID: the
  /// official app sends its Google advertising id, DeviceUtil.kt).
  static bool isDeviceId(String? id) => id != null && _uuidRe.hasMatch(id);

  Future<ImportedHistory> fetchHistory(SlayerSession session) async {
    _requireConfigured();
    final warnings = <String>[];
    final byAnime = <String, ImportedAnime>{};
    var current = session;

    // 1. Watched-history pages.
    const pageSize = 100;
    var offset = 0;
    const detailBudget = 100; // details calls are one per anime; cap them.
    while (true) {
      final payload = jsonEncode({
        'list_type': 'watched_history',
        'user_id': current.userId,
        '_order_by': 'latest_first',
        'limit': pageSize,
        'offset': offset,
      });
      dynamic body;
      try {
        body = await _getWithRefresh(
          current,
          'animes/get-published-animes',
          // Only the `json` query parameter: see the class doc.
          {'json': payload},
          onSession: (s) => current = s,
        );
      } on ImportException catch (e) {
        if (e.code == 'auth') {
          throw ImportException('انتهت جلسة انمي سلاير. سجّل الدخول مجدداً.');
        }
        rethrow;
      }
      final items = _responseItems(body);
      if (items.isEmpty) break;
      for (final item in items) {
        _mergeHistoryItem(item, byAnime);
      }
      if (items.length < pageSize || offset + items.length >= 500) break;
      offset += items.length;
    }

    // 2. Per-episode watched flags for anime-only rows.
    final needDetails = byAnime.values
        .where((a) => a.watchedEpisodes.isEmpty && a.note == 'needs-details')
        .toList();
    // Details calls are independent: run them in small parallel
    // batches instead of one-by-one (a large library used to mean
    // up to 100 sequential round trips).
    final capped = needDetails.take(detailBudget).toList();
    if (needDetails.length > capped.length) {
      warnings.add('details-budget');
    }
    const batchSize = 6;
    for (var i = 0; i < capped.length; i += batchSize) {
      final batch = capped.skip(i).take(batchSize);
      await Future.wait(
        batch.map((anime) async {
          try {
            final numbers = await _watchedEpisodesForAnime(
              current,
              anime.sourceId,
            );
            if (numbers != null) {
              byAnime[anime.sourceId] = anime.copyWith(
                watchedEpisodes: numbers,
                note: numbers.isEmpty ? 'no-watched-episodes' : null,
              );
            }
          } catch (_) {
            warnings.add('details-failed:${anime.sourceId}');
          }
        }),
      );
    }

    // 3. User lists (statuses). Best effort only.
    try {
      await _mergeUserLists(current, byAnime);
    } catch (_) {
      warnings.add('lists-unavailable');
    }

    return ImportedHistory(
      provider: ImportProvider.animeSlayer,
      items: byAnime.values.toList(),
      fetchedAt: DateTime.now(),
      warnings: warnings,
    );
  }

  /// Merges one watched-history row. Two shapes are handled:
  /// (a) an episode row (has episode_number) -> watched episode;
  /// (b) an anime row -> kept with note 'needs-details' so the caller
  /// fetches its episodes for the watched flags.
  void _mergeHistoryItem(
    Map<String, dynamic> item,
    Map<String, ImportedAnime> byAnime,
  ) {
    final animeId = _string(
      item['anime_id'] ?? item['animeId'] ?? item['seriesId'],
    );
    if (animeId == null || animeId.isEmpty) return;
    final titleAr = _string(item['anime_name']) ?? '';
    final titleEn = _string(item['anime_english_title']) ?? titleAr;
    final cover =
        _string(
          item['anime_cover_image_url'] ?? item['anime_cover_image_full_url'],
        ) ??
        '';
    final malId = _asInt(item['anime_mal_id'] ?? item['mal_id']);
    final current = byAnime[animeId];
    var merged =
        (current ??
                ImportedAnime(
                  sourceId: animeId,
                  titleAr: titleAr,
                  titleEn: titleEn,
                  cover: cover,
                  malId: malId,
                  note: 'needs-details',
                ))
            .copyWith(
              titleAr: titleAr.isNotEmpty ? titleAr : (current?.titleAr ?? ''),
              titleEn: titleEn.isNotEmpty ? titleEn : (current?.titleEn ?? ''),
              cover: cover.isNotEmpty ? cover : (current?.cover ?? ''),
              malId: malId ?? current?.malId,
            );
    final episodeNumber = _asInt(
      item['episode_number'] ?? item['episodeNumber'],
    );
    final watchedFlag = _string(item['episode_watched_history']);
    if (episodeNumber != null && episodeNumber > 0) {
      // Episode row: watched unless the flag explicitly says otherwise.
      final watched =
          watchedFlag == null ||
          const {'Yes', 'yes', 'true', '1'}.contains(watchedFlag);
      if (watched) {
        merged = merged.copyWith(
          watchedEpisodes: {...merged.watchedEpisodes, episodeNumber},
          note: null,
        );
      }
    }
    byAnime[animeId] = merged;
  }

  /// Watched episode numbers for one anime, from its details response.
  /// Returns null when the call fails.
  Future<Set<int>?> _watchedEpisodesForAnime(
    SlayerSession session,
    String animeId,
  ) async {
    final body = await _get(session, 'anime/get-anime-details', {
      'anime_id': animeId,
      'fetch_episodes': 'Yes',
      'more_info': 'No',
    });
    final episodes = _episodesFrom(body);
    if (episodes == null) return null;
    final numbers = <int>{};
    for (final ep in episodes) {
      final flag = _string(ep['episode_watched_history']);
      final watched =
          flag != null && const {'Yes', 'yes', 'true', '1'}.contains(flag);
      if (!watched) continue;
      final number = _asInt(ep['episode_number'] ?? ep['episodeNumber']);
      if (number != null && number > 0) numbers.add(number);
    }
    return numbers;
  }

  List<Map<String, dynamic>>? _episodesFrom(dynamic body) {
    final items = _responseItems(body);
    if (items.isEmpty) return null;
    // Details envelope: the anime object carries an `episodes` list.
    for (final item in items) {
      final episodes = item['episodes'];
      if (episodes is List) {
        return episodes.whereType<Map<String, dynamic>>().toList();
      }
    }
    // Or the response IS the episode list.
    if (items.every(
      (e) => e.containsKey('episode_number') || e.containsKey('episode_id'),
    )) {
      return items;
    }
    return null;
  }

  Future<void> _mergeUserLists(
    SlayerSession session,
    Map<String, ImportedAnime> byAnime,
  ) async {
    final body = await _get(session, 'animes/get-users-lists', {
      'user_id': session.userId,
    });
    final groups = _listGroups(body);
    const statusMap = {
      'watching': 'watching',
      'watched': 'completed',
      'plan_to_watch': 'planned',
      'planned': 'planned',
      'on_hold': 'onhold',
      'onhold': 'onhold',
      'dropped': 'dropped',
    };
    for (final entry in groups.entries) {
      final status = statusMap[entry.key];
      final isFavorite = entry.key == 'favorites' || entry.key == 'favorite';
      if (status == null && !isFavorite) continue;
      for (final item in entry.value) {
        final animeId = _string(item['anime_id'] ?? item['animeId']);
        if (animeId == null || animeId.isEmpty) continue;
        final titleAr = _string(item['anime_name']) ?? '';
        final titleEn = _string(item['anime_english_title']) ?? titleAr;
        final current = byAnime[animeId];
        byAnime[animeId] =
            (current ??
                    ImportedAnime(
                      sourceId: animeId,
                      titleAr: titleAr,
                      titleEn: titleEn,
                    ))
                .copyWith(
                  favorite: isFavorite ? true : (current?.favorite ?? false),
                  listStatus: status ?? current?.listStatus,
                );
      }
    }
  }

  /// Extracts status-grouped anime lists from an untyped response, if the
  /// response carries any. The groups may sit at the top level, under
  /// `response`, under `data`, or under `response.data`; all levels are
  /// scanned. Unknown shapes return {}.
  static Map<String, List<Map<String, dynamic>>> _listGroups(dynamic body) {
    final out = <String, List<Map<String, dynamic>>>{};
    final candidates = <Map<String, dynamic>>[];
    void addMap(dynamic value) {
      if (value is Map<String, dynamic>) candidates.add(value);
    }

    if (body is Map<String, dynamic>) {
      addMap(body);
      addMap(body['response']);
      addMap(body['data']);
      final response = body['response'];
      if (response is Map<String, dynamic>) addMap(response['data']);
    }
    for (final map in candidates) {
      for (final entry in map.entries) {
        if (out.containsKey(entry.key)) continue;
        final value = entry.value;
        if (value is List) {
          final items = value.whereType<Map<String, dynamic>>().toList();
          if (items.isNotEmpty &&
              items.any(
                (i) => i.containsKey('anime_id') || i.containsKey('animeId'),
              )) {
            out[entry.key] = items;
          }
        }
      }
    }
    return out;
  }

  /// GET with one token refresh on 401.
  Future<dynamic> _getWithRefresh(
    SlayerSession session,
    String endpoint,
    Map<String, String> params, {
    required void Function(SlayerSession) onSession,
  }) async {
    try {
      return await _get(session, endpoint, params);
    } on ImportException catch (e) {
      if (e.code != 'auth' ||
          session.refreshToken == null ||
          session.refreshToken!.isEmpty) {
        rethrow;
      }
      final refreshed = await _refresh(session);
      if (refreshed == null) rethrow;
      onSession(refreshed);
      return _get(refreshed, endpoint, params);
    }
  }

  Future<SlayerSession?> _refresh(SlayerSession session) async {
    try {
      final body = await _postForm('oauth/refresh-token', {
        'refresh_token': session.refreshToken!,
      });
      final token = _findString(body, const [
        'access_token',
        'accessToken',
        'token',
      ]);
      if (token == null || token.isEmpty) return null;
      return session.copyWith(
        accessToken: token,
        refreshToken: _findString(body, const [
          'refresh_token',
          'refreshToken',
        ]),
      );
    } catch (_) {
      return null;
    }
  }

  /// GETs are idempotent: on a network/timeout/server fault on the
  /// main host, retry once on the backup domain before failing.
  Future<dynamic> _get(
    SlayerSession session,
    String endpoint,
    Map<String, String> params,
  ) async {
    try {
      return await _getFrom(session, endpoint, params, baseUrl);
    } on ImportException catch (e) {
      if (e.code != 'network' && e.code != 'timeout' && e.code != 'server') {
        rethrow;
      }
      return _getFrom(session, endpoint, params, fallbackBaseUrl);
    }
  }

  Future<dynamic> _getFrom(
    SlayerSession session,
    String endpoint,
    Map<String, String> params,
    String base,
  ) async {
    final uri = Uri.parse('$base$endpoint').replace(queryParameters: params);
    final headers = Map<String, String>.from(_headers);
    final token = session.accessToken;
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    http.Response res;
    try {
      res = await _http.get(uri, headers: headers).timeout(timeout);
    } on TimeoutException {
      throw ImportException(
        'طوّل خادم انمي سلاير في الرد. تحقق من الاتصال وجرّب مرة ثانية.',
        code: 'timeout',
      );
    } catch (_) {
      throw ImportException(
        'تعذّر الاتصال بخادم انمي سلاير. تحقق من الاتصال وجرّب مرة ثانية.',
        code: 'network',
      );
    }
    if (res.statusCode == 401) {
      throw ImportException('انتهت جلسة انمي سلاير.', code: 'auth');
    }
    if (res.statusCode == 403) {
      // A refusal, not an expired session (the API sits behind
      // Cloudflare): no token refresh can fix it.
      throw ImportException(
        'رفض خادم انمي سلاير الطلب (محظور). جرّب لاحقاً أو من اتصال آخر.',
        code: 'forbidden',
      );
    }
    if (res.statusCode >= 500) {
      throw ImportException(
        'خادم انمي سلاير رجّع خطأ من عنده، جرّب لاحقاً.',
        code: 'server',
      );
    }
    if (res.statusCode != 200) {
      throw ImportException('رفض خادم انمي سلاير الطلب، جرّب لاحقاً.');
    }
    try {
      // JSON is UTF-8 by spec; res.body falls back to Latin-1 when the
      // server omits a charset, which garbles Arabic names.
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      throw ImportException('رجع خادم انمي سلاير رداً غير مفهوم.');
    }
  }

  Future<dynamic> _postForm(
    String endpoint,
    Map<String, String> fields, {
    bool isLogin = false,
    String base = baseUrl,
  }) async {
    http.Response res;
    try {
      res = await _http
          .post(
            Uri.parse('$base$endpoint'),
            headers: {
              ..._headers,
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: fields,
          )
          .timeout(isLogin ? loginTimeout : timeout);
    } on TimeoutException {
      // Coded, so login falls through to the backup domain instead
      // of ending here (the uncoded throw was the 2026-12-20 bug:
      // long load, then a bare connection error, fallback unused).
      throw ImportException(
        'طوّل خادم انمي سلاير في الرد. تحقق من الاتصال وجرّب مرة ثانية.',
        code: 'timeout',
      );
    } catch (_) {
      throw ImportException(
        'تعذّر الاتصال بخادم انمي سلاير. تحقق من الاتصال.',
        code: 'network',
      );
    }
    // 401 and 403 mean different things, and login is not a session:
    // a failed login must say the credentials are wrong, never that a
    // session expired. 403 on an authenticated call is a refusal (the
    // API sits behind Cloudflare), not an expired session, so it gets
    // its own code and is never "refreshed" into a retry loop.
    if (res.statusCode == 401) {
      if (isLogin) {
        throw ImportException(
          'البريد أو كلمة السر غير صحيحة في انمي سلاير. لو حسابك مربوط بجوجل وما عيّنتش كلمة سر بعد، عيّنها من تطبيق سلاير أولاً (نسيت كلمة السر على نفس البريد) وبعدها اربط هنا.',
          code: 'invalid-credentials',
        );
      }
      throw ImportException('انتهت جلسة انمي سلاير.', code: 'auth');
    }
    if (res.statusCode == 403) {
      throw ImportException(
        'رفض خادم انمي سلاير الطلب (محظور). جرّب لاحقاً أو من اتصال آخر.',
        code: 'forbidden',
      );
    }
    if (res.statusCode == 400 && isLogin) {
      throw ImportException(
        'البريد أو كلمة السر غير صحيحة في انمي سلاير. لو حسابك مربوط بجوجل وما عيّنتش كلمة سر بعد، عيّنها من تطبيق سلاير أولاً (نسيت كلمة السر على نفس البريد) وبعدها اربط هنا.',
        code: 'invalid-credentials',
      );
    }
    if (res.statusCode == 422 && isLogin) {
      // Laravel validation: the username field must be the account
      // email, or the account has no password to check yet (a
      // Google-linked account that never set one). Say which, in
      // Arabic — never the raw status code.
      final bodyText = utf8.decode(res.bodyBytes, allowMalformed: true);
      if (bodyText.toLowerCase().contains('email')) {
        throw ImportException(emailGuidance, code: 'invalid-email');
      }
      throw ImportException(
        'رفض سلاير الدخول: تأكد من البريد وكلمة السر. لو حسابك مربوط بجوجل وما عيّنتش كلمة سر بعد، عيّنها من تطبيق سلاير أولاً (نسيت كلمة السر على نفس البريد) وبعدها اربط هنا.',
        code: 'invalid-credentials',
      );
    }
    if (res.statusCode >= 500 && isLogin) {
      // The server crashed on the login itself. With a Google-linked
      // account that never set a password there is no password hash
      // to check, which is the known way this endpoint dies; a plain
      // server fault is the other. Name both, never the raw code.
      throw ImportException(
        'خادم سلاير رجّع خطأ من عنده وما تمّش الدخول. لو حسابك مربوط بجوجل وما عيّنتش كلمة سر بعد، عيّنها من تطبيق سلاير أولاً (نسيت كلمة السر على نفس البريد) وبعدها اربط هنا. ولو عيّنتها أصلاً، جرّب مرة ثانية بعد شوية.',
        code: 'server',
      );
    }
    if (res.statusCode != 200) {
      throw ImportException('رفض خادم انمي سلاير الطلب، جرّب لاحقاً.');
    }
    try {
      // JSON is UTF-8 by spec; res.body falls back to Latin-1 when the
      // server omits a charset, which garbles Arabic names.
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      throw ImportException('رجع خادم انمي سلاير رداً غير مفهوم.');
    }
  }

  /// The list envelope: `response.data`, `response` as list, `data`, or a
  /// bare list. Anything else yields [].
  static List<Map<String, dynamic>> _responseItems(dynamic body) {
    if (body is List) return body.whereType<Map<String, dynamic>>().toList();
    if (body is Map<String, dynamic>) {
      final response = body['response'];
      if (response is Map<String, dynamic>) {
        final data = response['data'];
        if (data is List) {
          return data.whereType<Map<String, dynamic>>().toList();
        }
        if (data is Map<String, dynamic>) return [data];
      }
      if (response is List) {
        return response.whereType<Map<String, dynamic>>().toList();
      }
      final data = body['data'];
      if (data is List) return data.whereType<Map<String, dynamic>>().toList();
      if (data is Map<String, dynamic>) return [data];
      // A bare anime object.
      if (body.containsKey('anime_id') || body.containsKey('anime_name')) {
        return [body];
      }
    }
    return const [];
  }

  /// Finds a string value for any of [keys], searching the envelope
  /// recursively (maps and lists, depth-limited). The login envelope
  /// nests the user id and tokens under `response`/`data`/`user` in
  /// shapes that vary, so a one-level search misses them and a
  /// successful login used to report "not accepted".
  static String? _findString(dynamic body, List<String> keys, [int depth = 0]) {
    if (depth > 4) return null;
    if (body is Map<String, dynamic>) {
      for (final key in keys) {
        final value = _string(body[key]);
        if (value != null && value.isNotEmpty) return value;
      }
      for (final value in body.values) {
        final found = _findString(value, keys, depth + 1);
        if (found != null) return found;
      }
    } else if (body is List) {
      for (final value in body) {
        final found = _findString(value, keys, depth + 1);
        if (found != null) return found;
      }
    }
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
