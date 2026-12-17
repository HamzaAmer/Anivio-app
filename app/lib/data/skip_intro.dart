import 'api/api_client.dart';

/// Real opening (OP) timestamps for one episode, from AniSkip.
///
/// The player used to guess: button in the first 90 seconds, seek to
/// 1:30. That failed whenever the OP did not start at 0:00 or end at
/// 1:30 (cold opens, longer/shorter openings). AniSkip carries
/// per-episode intervals keyed by MyAnimeList id, so the flow is:
/// AniList media id -> `idMal` (AniList GraphQL) -> AniSkip
/// `GET /v2/skip-times/{malId}/{episode}?types[]=op&episodeLength=…`.
///
/// Honest fallback: no MAL id, no AniSkip entry, an implausible
/// interval, or any network failure all return null and the player
/// shows no skip button and never auto-skips. Nothing is invented.
class SkipInterval {
  const SkipInterval({required this.start, required this.end});

  /// Where the opening starts / ends in the episode timeline.
  final Duration start;
  final Duration end;

  bool contains(Duration position) => position >= start && position < end;

  @override
  bool operator ==(Object other) =>
      other is SkipInterval && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'SkipInterval($start..$end)';
}

/// What the player asks for: the OP interval of [episode] of the
/// AniList work [anilistId], or null when none is known. Injected
/// into the player so widget tests drive it with a fake and never
/// touch the network. [episodeLength] is the playing file's real
/// duration when known (AniSkip matches intervals recorded against
/// a cut of that length); zero/unknown still queries, and the
/// player re-validates the interval against the real duration.
abstract interface class SkipIntroSource {
  /// Warm the AniList->MAL mapping for [anilistId] while the episode
  /// is still resolving, so [introFor] is one fast call once the
  /// real duration is known. Fire-and-forget; never throws.
  Future<void> prefetch(int? anilistId);

  Future<SkipInterval?> introFor({
    required int? anilistId,
    required int episode,
    Duration episodeLength = Duration.zero,
  });
}

/// Parses an AniSkip v2 skip-times payload into the OP interval, or
/// null when the payload carries none / only an implausible one.
///
/// Only `op` counts: `mixed-op` overlaps story content, so skipping
/// it could cut scenes, and `ed`/`recap` are not the intro.
/// Plausible means: starts at/after 0, ends after it starts, the
/// opening itself is 5s..5min, and it ends inside the episode when
/// [episodeLength] is known (with 2s of slack for container rounding).
SkipInterval? parseAniSkipOp(dynamic payload, {Duration? episodeLength}) {
  if (payload is! Map || payload['found'] != true) return null;
  final results = payload['results'];
  if (results is! List) return null;
  for (final r in results) {
    if (r is! Map || r['skipType'] != 'op') continue;
    final interval = r['interval'];
    if (interval is! Map) continue;
    final start = (interval['startTime'] as num?)?.toDouble();
    final end = (interval['endTime'] as num?)?.toDouble();
    if (start == null || end == null) continue;
    if (start < 0 || end <= start) continue;
    final length = end - start;
    if (length < 5 || length > 300) continue;
    if (episodeLength != null &&
        episodeLength > Duration.zero &&
        end > episodeLength.inMilliseconds / 1000 + 2) {
      continue;
    }
    return SkipInterval(
      start: Duration(milliseconds: (start * 1000).round()),
      end: Duration(milliseconds: (end * 1000).round()),
    );
  }
  return null;
}

/// Live source: AniList for the MAL mapping, AniSkip for the times.
/// Both are free, keyless, and called directly from the app — the
/// backend is not involved, so a cold Render instance can never
/// delay (or lose) the intro window.
///
/// Answers are cached for the session: MAL id per AniList id, and
/// interval (including a confirmed "none") per work+episode. A
/// transient network failure is NOT cached as "none" — the next
/// episode open retries honestly.
class AniSkipIntroSource implements SkipIntroSource {
  AniSkipIntroSource(this._api);

  final ApiClient _api;

  static const _anilistEndpoint = 'https://graphql.anilist.co';
  static const _aniSkipBase = 'https://api.aniskip.com/v2';
  static const _timeout = Duration(seconds: 8);

  final Map<int, int?> _malByAnilist = {};
  final Map<String, SkipInterval?> _intervalCache = {};

  @override
  Future<void> prefetch(int? anilistId) async {
    if (anilistId == null || anilistId <= 0) return;
    try {
      await _malId(anilistId);
    } catch (_) {
      // Warm-up only: introFor retries and decides honestly.
    }
  }

  @override
  Future<SkipInterval?> introFor({
    required int? anilistId,
    required int episode,
    Duration episodeLength = Duration.zero,
  }) async {
    if (anilistId == null || anilistId <= 0 || episode <= 0) return null;
    final key = '$anilistId:$episode';
    if (_intervalCache.containsKey(key)) return _intervalCache[key];
    try {
      final malId = await _malId(anilistId);
      if (malId == null) {
        _intervalCache[key] = null;
        return null;
      }
      final secs = episodeLength.inSeconds;
      final payload = await _api.getJson(
        '$_aniSkipBase/skip-times/$malId/$episode'
        '?types%5B%5D=op&episodeLength=$secs',
        timeout: _timeout,
      );
      final interval = parseAniSkipOp(payload, episodeLength: episodeLength);
      _intervalCache[key] = interval;
      return interval;
    } on ApiException catch (e) {
      // AniSkip answers 404 when nobody marked this episode: that is
      // a confirmed "none", cacheable. Anything else is transient.
      if (e.status == 404) _intervalCache[key] = null;
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<int?> _malId(int anilistId) async {
    if (_malByAnilist.containsKey(anilistId)) return _malByAnilist[anilistId];
    final j = await _api.postJson(_anilistEndpoint, {
      'query': r'query ($id: Int) { Media(id: $id, type: ANIME) { idMal } }',
      'variables': {'id': anilistId},
    }, timeout: _timeout);
    final data = j is Map ? j['data'] : null;
    final media = data is Map ? data['Media'] : null;
    final malId = media is Map ? (media['idMal'] as num?)?.toInt() : null;
    _malByAnilist[anilistId] = (malId != null && malId > 0) ? malId : null;
    return _malByAnilist[anilistId];
  }
}
