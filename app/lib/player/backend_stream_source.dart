import 'dart:async';

import '../data/api/api_client.dart';
import '../data/api/backend_client.dart';
import '../data/title_match.dart' show TitleHit;
import '../data/typed_models.dart';
import 'stream_source.dart';

/// [StreamSource] backed by the own backend (animemanga-backend).
///
/// The app knows anime by its AniList id, which the backend does not.
/// The source is therefore built with the anime's title (from the detail
/// screen, via the shell) and resolves the title on the backend: search ->
/// episodes -> episode stream. Episode ids encode `provider|backendAnimeId|number`
/// so [streams] can call the episode endpoint without another search.
///
/// Title matching is strict: only an exact normalized title match counts.
/// A fuzzy first hit would play a different show, so no match throws
/// instead (same rule as MangaDexSource.findManga for manga). Known gap:
/// when the AniList title and the provider title differ (e.g. English vs
/// romaji), the episode list fails even though the show is available.
///
/// Quality: [streams] surfaces ALL sources the backend returns for the
/// episode, each with the real quality the source serves ([PlayableStream.quality],
/// [PlayableStream.isM3u8]). A single adaptive HLS URL stays one 'auto'
/// entry and is never split into fake tiers. 360p is never offered: it is
/// dropped whenever any other variant exists (kept only if it is the only
/// way to play the episode at all).
///
/// Sources: the search usually matches the title on several backend
/// providers (Arabic backend + anime-sdk). [streams] fetches the episode
/// from every matched provider, best-effort, and tags each stream with the
/// provider that actually served it ([PlayableStream.provider]) so the
/// player can pick the best serving stream silently, in provider priority
/// order. The provider is never shown in the UI. A provider that fails is
/// skipped; it never fails the whole episode.
///
/// Hardsub evidence is per serving source, never the umbrella provider:
/// the live backend answers every Arabic source as provider
/// 'arabic_backend' with the real source encoded in the anime id
/// ('animeify:…', 'anime4up:…') and no `hardsub` flag at all (verified
/// live 2026-12-14, Frieren ep 1). Treating 'arabic_backend' itself as
/// hardsub stripped Anime4Up's Arabic VTT track and played its raw
/// video with no subtitles. So: an Arabic subtitle track in the answer
/// means softsub (the track is attached, never discarded); otherwise
/// hardsub requires an explicit `hardsub: true` flag or a known
/// hardsub source id prefix. Anything else carries no Arabic evidence
/// and the Arabic-only wrapper drops it.
class BackendStreamSource implements StreamSource {
  BackendStreamSource({
    required this.title,
    required this._backend,
    this.matches,
    this.allowRaw = false,
    this.presetEpisodes = const [],
  });

  final String title;
  final BackendClient _backend;

  /// Pre-resolved exact hits (provider/id/title/classification) from
  /// the wrapper's multi-candidate search. When present, no second
  /// full-title search runs — a title found only via a head query
  /// ("Dark Summoner") stays resolved.
  final List<TitleHit>? matches;

  /// Opt in to raw-video streams for addon Arabic subtitles.
  final bool allowRaw;

  /// Episode numbers the details listing already served for
  /// [matches]. When present, [episodes] builds the list from
  /// them with no listing request — details paid that fan-out
  /// already. [streams] still races every match by number, so
  /// which match served the listing does not matter.
  final List<int> presetEpisodes;

  /// Provider and backend id of the title resolved by [episodes].
  String? _provider;
  String? _animeId;

  /// Every exact title match from the search, in backend order. The first
  /// is the primary provider; the rest are silent fallbacks the player
  /// tries in order when a tier is not served by the primary.
  List<(String provider, String id, String title)> _matches = const [];

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), '');

  static const _qualityOrder = ['1080p', '720p', '480p', 'default'];

  static int _qualityRank(String q) {
    final i = _qualityOrder.indexOf(q);
    return i < 0 ? _qualityOrder.length : i;
  }

  /// Sources whose streams carry burned-in Arabic subtitles, named by
  /// the id prefix the backend encodes ('animeify:x…') or by provider
  /// when the backend serves them unmerged. 'arabic_backend' is absent
  /// on purpose: it is the umbrella every Arabic source answers under,
  /// softsub ones included, so it proves nothing about the video.
  /// Anime4Up is absent on purpose: it is softsub (Arabic VTT in
  /// `subtitles`), and without that track it must not play at all.
  static const _hardsubProviders = {
    'animeify',
    'animecloud-legacy',
    'animecloud_legacy',
    'animerift',
    'anime_rift',
    'animeluxe',
    'anime_luxe',
    'luxe',
    'slayer',
    'animeslayer',
    'anime_slayer',
  };

  /// The real serving source of one backend answer: the anime id's
  /// prefix when it has one ('anime4up:sousou-…' -> 'anime4up'), else
  /// the provider field itself.
  static String _servingSource(Map<String, dynamic> j) {
    final id = '${j['anime_id'] ?? ''}';
    final colon = id.indexOf(':');
    if (colon > 0) return id.substring(0, colon);
    return '${j['provider'] ?? ''}';
  }

  @override
  Future<List<Episode>> episodes(String animeId) async {
    // animeId is the AniList id; the backend resolves by title instead.
    final matches = <(String, String, String)>[];
    final preset = this.matches;
    if (preset != null) {
      for (final h in preset) {
        matches.add((h.provider, h.id, h.title));
      }
    } else {
      final results = await _backend.searchAnime(title, includeRaw: allowRaw);
      final want = _norm(title);
      for (final r in results) {
        final m = r as Map<String, dynamic>;
        if (_norm('${m['title']}') == want) {
          matches.add(('${m['provider']}', '${m['id']}', '${m['title']}'));
        }
      }
    }
    if (matches.isEmpty) {
      throw NoArabicSourceException('not found on backend: $title');
    }
    _matches = matches;
    if (preset != null && presetEpisodes.isNotEmpty) {
      _provider = matches.first.$1;
      _animeId = matches.first.$2;
      return [
        for (final n in presetEpisodes)
          Episode(id: '$_provider|$_animeId|$n', number: n, title: 'الحلقة $n'),
      ];
    }
    // Fail over across the matched sources, like the details screen's
    // episode list already does: the first match's provider being down
    // (or answering its honest 404 for that one listing) must not read
    // as "no Arabic translation" when the same title matched on
    // another source. Frieren ep 1 did exactly that on device: the
    // details list had resolved, the player's single first-match call
    // failed, and only a manual retry played. Only when every match
    // answered 404/empty is this the honest unavailable; any transport
    // failure with no success is a retryable error, never a claim that
    // no Arabic source exists.
    // All matched listings race in parallel; the first non-empty
    // answer wins. Walking them sequentially let one slow listing
    // delay the player's episode list by its full timeout even when
    // another source answered instantly.
    final done = Completer<List<Episode>>();
    var remaining = matches.length;
    Object? lastError;
    for (final match in matches) {
      () async {
        try {
          final j = await _backend.animeEpisodes(
            match.$1,
            match.$2,
            animeTitle: match.$3,
            allowRaw: allowRaw,
          );
          final numbers = j['episodes'];
          if (numbers is List && numbers.isNotEmpty && !done.isCompleted) {
            // The backend may have fallen back: use the provider/id
            // it actually served.
            _provider = '${j['provider']}';
            _animeId = '${j['anime_id']}';
            done.complete([
              for (final n in numbers)
                if (n is num)
                  Episode(
                    id: '$_provider|$_animeId|$n',
                    number: n.toInt(),
                    title: 'الحلقة ${n.toInt()}',
                  ),
            ]);
            return;
          }
        } on ApiException catch (e) {
          // 404 is that listing's honest unavailable; anything else
          // is a failure another match may still recover from.
          if (e.status != 404) lastError = e;
        } catch (e) {
          lastError = e;
        }
        if (--remaining == 0 && !done.isCompleted) {
          if (lastError != null) {
            done.completeError(lastError!);
          } else {
            // Every match answered 404/empty: honestly unavailable.
            done.completeError(const NoArabicSourceException());
          }
        }
      }();
    }
    return done.future;
  }

  @override
  Future<List<PlayableStream>> streams(Episode episode) async {
    final provider = _provider;
    final animeId = _animeId;
    if (provider == null || animeId == null) {
      throw StateError('episodes() must be called first');
    }
    final wanted = _matches.isEmpty ? [(provider, animeId, title)] : _matches;
    // Providers are fetched in parallel, not one after another: with a
    // cold backend each call can take tens of seconds, and sequential
    // fetches added up to ~1 minute of loading before anything played.
    // A provider that fails is skipped; it never fails the whole episode.
    var sawNotFound = false;
    var sawFailure = false;
    // First-seen order of serving providers, for a stable sort tiebreak.
    final providerOrder = <String, int>{};
    final out = <PlayableStream>[];
    // url -> index in out. The same stream can arrive twice: first
    // raw with no Arabic track, then with the Arabic track attached
    // (Deadverse Reloaded 2026-12-29). Dropping the second copy by
    // url alone threw the Arabic subtitles away and playback
    // failed, so a duplicate carrying Arabic replaces a copy
    // without it.
    final seenUrls = <String, int>{};

    void addAnswer(Map<String, dynamic> j) {
      final serving = _servingSource(j);
      providerOrder.putIfAbsent(serving, () => providerOrder.length);
      final subtitles = <SubtitleTrack>[
        for (final s in (j['subtitles'] as List? ?? const []))
          if (s is Map &&
              s['lang'] == 'ar' &&
              '${s['url'] ?? ''}'.isNotEmpty &&
              '${s['url']}' != 'null')
            SubtitleTrack(
              lang: '${s['lang']}',
              label: 'العربية',
              loadSrt: () => _backend.fetchText('${s['url']}'),
              url: '${s['url']}',
            ),
      ];
      final hasArabicTrack = subtitles.any((t) => t.lang == 'ar');
      final rawEpisode = j['raw'] == true;
      final hardsub =
          !hasArabicTrack &&
          !rawEpisode &&
          j['hardsub'] != false &&
          ((j['hardsub'] == true &&
                  (j['arabic'] == true ||
                      (j['arabic'] == null &&
                          j['provider'] == 'arabic_backend'))) ||
              _hardsubProviders.contains(serving));
      final sources = (j['sources'] as List? ?? const [])
          .whereType<Map<String, dynamic>>();
      for (final s in sources) {
        final url = '${s['url'] ?? ''}';
        if (url.isEmpty || url == 'null') continue;
        final seenAt = seenUrls[url];
        if (seenAt != null &&
            !(hasArabicTrack &&
                !out[seenAt].subtitles.any((t) => t.lang == 'ar'))) {
          continue;
        }
        final stream =
          PlayableStream(
            url: url,
            audio: AudioKind.sub,
            quality: '${s['quality']}',
            isM3u8:
                s['is_m3u8'] == true ||
                (Uri.tryParse(url)?.path ?? url).toLowerCase().endsWith(
                  '.m3u8',
                ),
            hardsub: hasArabicTrack
                ? false
                : (s['hardsub'] is bool ? s['hardsub'] as bool : hardsub),
            provider: serving,
            masterUrl: (s['master_url'] as String?)?.isNotEmpty == true
                ? s['master_url'] as String
                : null,
            rawVideo: rawEpisode && s['raw_video'] == true,
            ipBound: s['ip_bound'] == true,
            proxyUrl: (s['proxy_url'] as String?)?.isNotEmpty == true
                ? s['proxy_url'] as String
                : null,
            subtitles: subtitles,
            headers: Map<String, String>.from((s['headers'] as Map?) ?? {}),
          );
        if (seenAt != null) {
          out[seenAt] = stream;
        } else {
          seenUrls[url] = out.length;
          out.add(stream);
        }
      }
    }

    // Race providers and stop waiting once a usable Arabic (or raw
    // addon-eligible) variant is in hand, plus a short grace window
    // for a better tier from a near-simultaneous answer. Waiting for
    // the slowest provider was the long dead time after tapping an
    // episode: one hanging source held the watch button hostage
    // even though another had already answered playably.
    final done = Completer<void>();
    var remaining = wanted.length;
    Timer? grace;
    var graceForPlayable = false;
    void finish() {
      grace?.cancel();
      if (!done.isCompleted) done.complete();
    }

    for (final match in wanted) {
      () async {
        try {
          final j = await _backend.animeEpisode(
            match.$1,
            match.$2,
            episode.number,
            animeTitle: match.$3,
            allowRaw: allowRaw,
          );
          if (!done.isCompleted) {
            addAnswer(j);
            final usablePlayable = out.any(
              (v) => !v.ipBound && (v.isArabic || v.isAddonEligible),
            );
            final usableBound = out.any(
              (v) => v.ipBound && (v.isArabic || v.isAddonEligible),
            );
            if (usablePlayable && !graceForPlayable) {
              // Short 450ms window for a better tier / another
              // variant from a near-simultaneous answer — the old
              // flat 1.2s was mostly dead time before the watch
              // button (measured 2026-12-20: first usable source
              // ~0.7-1.5s, then +1.2s of nothing). Finishing with
              // zero grace on a 1080p answer dropped later variants
              // (softsub track, fallback source) from the menu.
              grace?.cancel();
              graceForPlayable = true;
              grace = Timer(const Duration(milliseconds: 450), finish);
            } else if (usableBound && grace == null) {
              // IP-bound only so far: its token is bound to the
              // backend's address and will usually refuse the
              // phone, so the other matched hits get a longer —
              // but bounded — chance to answer playably instead of
              // being cut off at 450ms. A playable answer inside
              // the window shortens it back to 450ms above; a
              // hanging hit cannot hold the button past 3s, and
              // the bound copy is still tried, then re-resolved.
              grace = Timer(const Duration(seconds: 3), finish);
            }
          }
        } on ApiException catch (e) {
          if (e.status == 404) {
            sawNotFound = true;
          } else {
            sawFailure = true;
          }
        } catch (_) {
          sawFailure = true;
        }
        if (--remaining == 0) finish();
      }();
    }
    await done.future;
    if (out.isEmpty) {
      // Every provider answered the honest 404: unavailable, not broken.
      if (sawNotFound && !sawFailure) throw const NoArabicSourceException();
      throw StateError('no streams for episode ${episode.number}');
    }
    // No 360p anywhere in the UI: drop it whenever a better tier exists.
    if (out.any((s) => s.quality != '360p')) {
      out.removeWhere((s) => s.quality == '360p');
    }
    out.sort((a, b) {
      // IP-bound last: a token bound to the backend's address will
      // usually refuse the phone, so every playable variant comes
      // first whatever its tier/container; the bound copy stays
      // listed as the final fallback only.
      final bound = (a.ipBound ? 1 : 0).compareTo(b.ipBound ? 1 : 0);
      if (bound != 0) return bound;
      // Container first: an MKV must never be the automatic default when
      // a playable container exists. The backend serves e.g. Attack on
      // Titan ep 1 as 1080p MKV + 720p/480p MP4; the old quality-first
      // sort picked the MKV, which does not play on iOS, and the player
      // then failed with no fallback. The MKV stays in the list for
      // manual quality selection; it is just never the default.
      final container = (a.isMkv ? 1 : 0).compareTo(b.isMkv ? 1 : 0);
      if (container != 0) return container;
      final rank = _qualityRank(a.quality).compareTo(_qualityRank(b.quality));
      if (rank != 0) return rank;
      // Prefer HLS when quality ties.
      final hls = (b.isM3u8 ? 1 : 0) - (a.isM3u8 ? 1 : 0);
      if (hls != 0) return hls;
      return (providerOrder[a.provider] ?? 99).compareTo(
        providerOrder[b.provider] ?? 99,
      );
    });
    return out;
  }
}
