import 'dart:async';

import 'api_client.dart';

/// Client for the own backend (animemanga-backend, FastAPI).
///
/// Configure the base URL with:
///   flutter run --dart-define=ANIVIO_BACKEND_URL=https://your-backend.example.com
/// or set [defaultBaseUrl] below. Leave it empty to keep the backend
/// disabled: the app then keeps its current direct sources (MangaDex for
/// chapters, test stream for video). An empty base URL means "backend not
/// configured" and every method throws [StateError].
///
/// Cold start: the backend runs on Render Free, which sleeps when idle
/// and takes ~25-60s to wake. Every call below therefore uses a 90s
/// timeout and one retry, so a waking backend does not fail the episode
/// the way the old 12s single-attempt timeout did. The retry only covers
/// transport/API failures ([ApiException]); a missing base URL
/// ([StateError]) is a configuration error and is never retried.
class BackendClient {
  BackendClient(this._api, {String? baseUrlOverride})
    : _baseUrl = (baseUrlOverride ?? _envUrl).trim().replaceAll(
        RegExp(r'/+$'),
        '',
      );

  /// Hardcoded default base URL. Set this to your deployed backend URL to
  /// enable the backend without passing --dart-define. Leave empty to keep
  /// the backend disabled until a URL is provided.
  static const defaultBaseUrl = 'https://animemanga-backend.onrender.com';

  static const _envUrl = String.fromEnvironment(
    'ANIVIO_BACKEND_URL',
    defaultValue: defaultBaseUrl,
  );

  final ApiClient _api;
  final String _baseUrl;

  /// Timeout for one backend attempt: long enough to survive a Render
  /// Free cold start (~25-60s observed), short enough to fail loudly
  /// instead of hanging forever.
  static const _backendTimeout = Duration(seconds: 90);

  /// GETs are idempotent, so a failed attempt is retried once after a
  /// short pause (the backend is often just waking up).
  static const _maxAttempts = 2;
  static const _retryDelay = Duration(seconds: 2);

  /// Warm-up timeout: deliberately short. The request only has to reach
  /// Render so the service starts waking; the client does not need to
  /// wait for the ~25-60s boot to finish, and the server keeps booting
  /// after the client gives up. Real requests still use [_get] with its
  /// own 90s timeout + retry.
  static const _warmUpTimeout = Duration(seconds: 10);

  /// Identical GETs already on the wire, by URL. Details, the player
  /// and prefetch routinely ask for the same search/episodes/chapters
  /// at the same moment; without this each one was its own backend
  /// request (with its own 90s timeout + retry). Concurrent callers
  /// now share one request and one answer. This is in-flight dedupe
  /// only, never a cache: once the answer lands the entry is dropped,
  /// so the next call always fetches fresh data.
  final Map<String, Future<dynamic>> _inFlightGets = {};

  Future<dynamic> _get(String url, {Duration? timeout, int? attempts}) {
    final key = '$url|${timeout?.inMilliseconds}|$attempts';
    final existing = _inFlightGets[key];
    if (existing != null) return existing;
    final future = _getWithRetry(url, timeout: timeout, attempts: attempts);
    _inFlightGets[key] = future;
    // Drop the entry when it settles; ignoreErrors keeps this cleanup
    // listener from surfacing as an unhandled async error — callers
    // still see the original future's result or failure.
    // Block bodies on purpose: Map.remove returns the stored future,
    // and an arrow body would make this cleanup future adopt (and
    // re-report) that future's error as unhandled.
    future.then(
      (_) {
        _inFlightGets.remove(key);
      },
      onError: (_) {
        _inFlightGets.remove(key);
      },
    );
    return future;
  }

  Future<dynamic> _getWithRetry(
    String url, {
    Duration? timeout,
    int? attempts,
  }) async {
    var attempt = 0;
    while (true) {
      attempt++;
      try {
        return await _api.getJson(url, timeout: timeout ?? _backendTimeout);
      } on ApiException catch (e) {
        final retryable =
            e.status == null || e.status == 429 || (e.status ?? 0) >= 500;
        if (!retryable || attempt >= (attempts ?? _maxAttempts)) rethrow;
        await Future.delayed(_retryDelay);
      }
    }
  }

  /// The configured base URL, or '' when the backend is not configured.
  String get baseUrl => _baseUrl;

  /// True when a backend URL is configured.
  bool get isConfigured => _baseUrl.isNotEmpty;

  String _url(String path) {
    if (!isConfigured) {
      throw StateError('backend not configured: set ANIVIO_BACKEND_URL');
    }
    return '$_baseUrl$path';
  }

  /// Fire-and-forget warm-up for app launch (Render Free cold start).
  ///
  /// One single-attempt GET /health, fired once at startup so Render
  /// starts waking the backend while the user is still browsing, before
  /// they open any episode or manga chapter. Never throws, never retries
  /// and never shows anything: if the backend is asleep this request
  /// times out long before the boot finishes, and that is fine — the
  /// wake was already triggered — while the real requests keep their
  /// own 90s timeout + retry. A backend that is not configured is a
  /// silent no-op. Callers must not await this: it must never delay
  /// startup or any screen.
  Future<void> warmUp() async {
    if (!isConfigured) return;
    try {
      await _api.getJson(_url('/health'), timeout: _warmUpTimeout);
    } catch (_) {
      // Silent by design: waking is best-effort; real requests retry.
    }
  }

  /// Privacy aggregate analytics ping (once per install per day,
  /// enforced by AnalyticsPing): platform + version only, no ids.
  /// Returns true only when the backend confirms it was stored.
  Future<bool> analyticsPing({
    required String platform,
    required String appVersion,
    required bool firstSeen,
  }) async {
    if (!isConfigured) return false;
    try {
      final res = await _api.postJson(_url('/analytics/ping'), {
        'platform': platform,
        'app_version': appVersion,
        'first_seen': firstSeen,
      }, timeout: _backendTimeout);
      return res is Map && res['stored'] == true;
    } catch (_) {
      return false;
    }
  }

  /// Backend providers whose streams carry burned-in Arabic subtitles.
  /// Search results from them sort first, so title resolution (and the
  /// import matcher) meets the Arabic source before any English-subbed
  /// one. The backend already answers in priority order; this is a
  /// client-side guarantee for a backend that answers out of order.
  static const _arabicFirstProviders = {
    'arabic_backend',
    'animeify',
    'animecloud_legacy',
  };

  Future<List<dynamic>> searchAnime(String q, {bool includeRaw = false}) async {
    final res = (await _get(
      _url(
        '/anime/search?q=${Uri.encodeQueryComponent(q)}'
        '${includeRaw ? '&include_raw=true' : ''}',
      ),
    )) as List<dynamic>;
    // Stable partition: Arabic-family hits first, the rest in backend order.
    final arabic = <dynamic>[];
    final rest = <dynamic>[];
    for (final r in res) {
      final provider = r is Map<String, dynamic>
          ? '${r['provider'] ?? ''}'
          : '';
      (_arabicFirstProviders.contains(provider) ? arabic : rest).add(r);
    }
    return [...arabic, ...rest];
  }

  Future<Map<String, dynamic>> animeEpisodes(
    String provider,
    String animeId, {
    String? animeTitle,
    bool allowRaw = false,
    bool forceRefresh = false,
  }) async {
    final params = <String>[
      if (animeTitle != null)
        'anime_title=${Uri.encodeQueryComponent(animeTitle)}',
      if (allowRaw) 'allow_raw=true',
      // Sakura pull-to-refresh: the backend bypasses its episode-list
      // caches and re-asks every source, so a just-landed episode shows.
      if (forceRefresh) 'force_refresh=true',
    ];
    final query = params.isEmpty ? '' : '?${params.join('&')}';
    return (await _get(
      _url(
        '/anime/${Uri.encodeComponent(provider)}/${Uri.encodeComponent(animeId)}/episodes$query',
      ),
    )) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> animeEpisode(
    String provider,
    String animeId,
    int episode, {
    String? animeTitle,
    bool allowRaw = false,
  }) async {
    final params = <String>[
      if (animeTitle != null)
        'anime_title=${Uri.encodeQueryComponent(animeTitle)}',
      if (allowRaw) 'allow_raw=true',
    ];
    final query = params.isEmpty ? '' : '?${params.join('&')}';
    return (await _get(
      _url(
        '/anime/${Uri.encodeComponent(provider)}/${Uri.encodeComponent(animeId)}/episode/$episode$query',
      ),
    )) as Map<String, dynamic>;
  }

  /// The matched source's own Arabic synopsis for one search hit
  /// (description_ar). The backend answers 404 when that source
  /// publishes none — the caller tries the next title-matched hit.
  Future<Map<String, dynamic>> animeSynopsis(
    String provider,
    String animeId,
  ) async => (await _get(
    _url(
      '/anime/${Uri.encodeComponent(provider)}/${Uri.encodeComponent(animeId)}/synopsis',
    ),
  )) as Map<String, dynamic>;

  /// Arabic story by title in ONE backend call (server-side search
  /// + source race + 6h title cache + peer race): replaces the
  /// search-then-per-hit fan-out over device RTT.
  Future<Map<String, dynamic>> animeSynopsisByTitle(String title) async =>
      (await _get(
        _url('/anime/synopsis/by-title?q=${Uri.encodeQueryComponent(title)}'),
      )) as Map<String, dynamic>;

  Future<Map<String, dynamic>> mangaSynopsis(String title) async => (await _get(
    _url('/manga/synopsis?title=${Uri.encodeQueryComponent(title)}'),
  )) as Map<String, dynamic>;

  /// Free cached server translation of an English synopsis: the
  /// Arabic-story guarantee when no Arabic source publishes one.
  Future<Map<String, dynamic>> translateSynopsis(String text) async =>
      (await _api.postJson(_url('/manga/synopsis/translate'), {
        'text': text,
      }, timeout: _backendTimeout)) as Map<String, dynamic>;

  /// AniList id -> IMDb/Kitsu/MAL ids, for subtitle addons (they
  /// declare which id prefixes they answer for). Nulls mean the
  /// backend's free mapping sources do not know that id.
  Future<Map<String, dynamic>> subtitleIds(int anilistId) async =>
      (await _get(_url('/subtitles/ids/$anilistId'))) as Map<String, dynamic>;

  /// English subtitle cue lines -> Arabic lines (same count/order),
  /// cached per episode on the backend. Throws [ApiException] when
  /// no free translation route answered — the caller then shows no
  /// addon subtitles, never the English lines.
  Future<Map<String, dynamic>> translateSubtitleLines(
    List<String> lines, {
    int? anilistId,
    int? episode,
    String sourceLang = 'en',
  }) async => (await _api.postJson(_url('/subtitles/translate'), {
    'lines': lines,
    'anilist_id': ?anilistId,
    'episode': ?episode,
    'source_lang': sourceLang,
  }, timeout: _backendTimeout)) as Map<String, dynamic>;

  /// Speech-to-text Arabic subtitles (Groq Whisper server-side,
  /// cached per trailer): timed Arabic SRT for a trailer with no
  /// captions ([youtubeId]) or an episode stream with no subtitle
  /// file ([audioUrl]). Null on honest failure — never non-Arabic.
  Future<String?> transcribeArabicSrt({
    String? youtubeId,
    String? audioUrl,
    int? anilistId,
  }) async {
    try {
      final res = await _api.postJson(_url('/subtitles/transcribe'), {
        'youtube_id': ?youtubeId,
        'audio_url': ?audioUrl,
        'anilist_id': ?anilistId,
      }, timeout: const Duration(seconds: 180)) as Map<String, dynamic>;
      final cues = res['cues'];
      if (cues is! List || cues.isEmpty) return null;
      String stamp(num seconds) {
        final ms = (seconds * 1000).round();
        final d = Duration(milliseconds: ms);
        String two(int v) => v.toString().padLeft(2, '0');
        return '${two(d.inHours)}:${two(d.inMinutes % 60)}:'
            '${two(d.inSeconds % 60)},${(ms % 1000).toString().padLeft(3, '0')}';
      }

      final out = StringBuffer();
      var i = 0;
      for (final cue in cues) {
        if (cue is! Map) continue;
        final text = '${cue['text'] ?? ''}'.trim();
        if (text.isEmpty) continue;
        final start = (cue['start'] as num?) ?? 0;
        var end = (cue['end'] as num?) ?? start + 2;
        if (end <= start) end = start + 2;
        i++;
        out
          ..writeln(i)
          ..writeln('${stamp(start)} --> ${stamp(end)}')
          ..writeln(text)
          ..writeln();
      }
      final srt = out.toString();
      return srt.contains(RegExp(r'[\u0600-\u06FF]')) ? srt : null;
    } catch (_) {
      return null;
    }
  }

  /// Real episode/chapter titles (Arabic) by unit number, cached
  /// server-side. Empty map = truly unknown; app shows «الحلقة N».
  Future<Map<String, String>> unitTitles({
    required bool chapters,
    required int anilistId,
    String title = '',
  }) async {
    try {
      final path = chapters
          ? '/subtitles/titles/chapters/$anilistId'
                '?title=${Uri.encodeQueryComponent(title)}'
          : '/subtitles/titles/episodes/$anilistId';
      final res = await _api.getJson(_url(path),
          timeout: const Duration(seconds: 120)) as Map<String, dynamic>;
      final titles = res['titles'];
      if (titles is! Map) return const {};
      return {
        for (final e in titles.entries)
          if (e.value is String && (e.value as String).isNotEmpty)
            '${e.key}': e.value as String,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, dynamic>> animeStatus() async =>
      (await _get(_url('/anime/status'))) as Map<String, dynamic>;

  /// Manga catalog search. The app-search merge passes a short
  /// [timeout] with one attempt: AniList results must not wait out a
  /// cold backend (90s + retry) — a slow backend simply joins late
  /// or not at all, and chapter resolution keeps the long timeout.
  Future<List<dynamic>> searchManga(
    String q, {
    Duration? timeout,
    int? attempts,
  }) async => (await _get(
    _url('/manga/search?q=${Uri.encodeQueryComponent(q)}'),
    timeout: timeout,
    attempts: attempts,
  )) as List<dynamic>;

  Future<Map<String, dynamic>> mangaChapters(
    String provider,
    String mangaId, {
    String lang = 'ar',
    String? mangaTitle,
    bool forceRefresh = false,
  }) async {
    final params = <String, String>{'lang': lang};
    if (mangaTitle != null) params['manga_title'] = mangaTitle;
    // Sakura pull-to-refresh: bypass the backend's chapter-list caches
    // and re-ask every source, so a just-landed chapter shows.
    if (forceRefresh) params['force_refresh'] = 'true';
    final query = Uri(queryParameters: params).query;
    return (await _get(
      _url(
        '/manga/${Uri.encodeComponent(provider)}/${Uri.encodeComponent(mangaId)}/chapters?$query',
      ),
    )) as Map<String, dynamic>;
  }

  /// Chapter pages. [mangaTitle] + [chapterNumber] let the backend fail
  /// over at page level: when the chapter's own provider cannot serve the
  /// pages, it re-resolves the same chapter number of the same title on
  /// the next Arabic provider instead of failing the chapter.
  Future<Map<String, dynamic>> mangaPages(
    String provider,
    String chapterId, {
    String? mangaTitle,
    String? chapterNumber,
  }) async {
    final params = <String, String>{
      if (mangaTitle != null && mangaTitle.isNotEmpty)
        'manga_title': mangaTitle,
      if (chapterNumber != null && chapterNumber.isNotEmpty)
        'chapter_number': chapterNumber,
    };
    final query = params.isEmpty
        ? ''
        : '?${Uri(queryParameters: params).query}';
    return (await _get(
      _url(
        '/manga/${Uri.encodeComponent(provider)}/chapter/${Uri.encodeComponent(chapterId)}/pages$query',
      ),
    )) as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> mangaStatus() async =>
      (await _get(_url('/manga/status'))) as Map<String, dynamic>;

  Future<Map<String, dynamic>> health() async =>
      (await _get(_url('/health'))) as Map<String, dynamic>;

  /// Raw text fetch (subtitle files).
  ///
  /// Backend subtitle routes can generate on first request
  /// (translated.vtt measured 22-43s cold in the 2026-12-29 audit,
  /// stt.vtt longer), so they get a generation-length timeout; the
  /// old bare 12s ApiClient default timed the Arabic track out and
  /// the player honestly failed an episode the backend was about
  /// to serve. External subtitle files get the backend timeout.
  Future<String> fetchText(String url) => _api.getText(
    url,
    timeout: url.startsWith(_baseUrl) && url.contains('/subtitles/')
        ? const Duration(seconds: 150)
        : _backendTimeout,
  );

  Map<String, String> _authHeaders(String? accessToken) =>
      accessToken == null || accessToken.isEmpty
      ? const {}
      : {'Authorization': 'Bearer $accessToken'};

  /// Mia chat (POST /ai/chat). [accessToken] is the Supabase session JWT
  /// when signed in; null runs the backend's limited guest mode. No
  /// retry: a chat POST is not idempotent (usage limits, action tokens),
  /// so a failed attempt surfaces honestly instead.
  Future<Map<String, dynamic>> miaChat(
    Map<String, dynamic> body, {
    String? accessToken,
  }) async => (await _api.postJson(
    _url('/ai/chat'),
    body,
    headers: _authHeaders(accessToken),
    timeout: _backendTimeout,
  )) as Map<String, dynamic>;

  /// Confirms a proposed Mia write action (or undoes one) by token.
  Future<Map<String, dynamic>> miaConfirmAction(
    String token, {
    String? accessToken,
  }) async => (await _api.postJson(
    _url('/ai/actions/confirm'),
    {'token': token},
    headers: _authHeaders(accessToken),
    timeout: _backendTimeout,
  )) as Map<String, dynamic>;
}
