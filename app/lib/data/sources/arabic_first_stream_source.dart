import 'dart:async';

import '../api/backend_client.dart';
import '../title_match.dart';
import '../typed_models.dart';
import '../../player/backend_stream_source.dart';
import '../../player/stream_source.dart';

/// Whether an anime title has Arabic subtitles, as far as the backend can
/// tell from an exact title match. `unknown` means the title matched
/// nothing exactly (often an English/romaji title mismatch), so the UI
/// must say nothing rather than claim Arabic or English.
enum ArabicAvailability { arabic, englishOnly, unknown }

/// [StreamSource] that guarantees Arabic wins — without touching the
/// player. It wraps [BackendStreamSource] and fixes two ways the app
/// silently served English-subbed video as if it were Arabic:
///
/// 1. Quality-first sort. The inner source sorts streams by quality
///    (1080p first), so a higher-tier English stream beat a hardsubbed
///    Arabic one. [streams] re-sorts Arabic-first (hardsub, then a soft
///    Arabic subtitle track, then everything else) inside the
///    playable-container rule: an MKV still never becomes the default
///    on iOS, even when it is the Arabic variant. No tier is invented,
///    and variants without Arabic subtitles are dropped outright: the
///    app is Arabic-only, so an episode with no Arabic variant is
///    honestly unavailable instead of silently English.
///
/// 2. English/romaji title mismatch. The app knows anime by its AniList
///    English title ("Attack on Titan") while the Arabic backend lists
///    the same show under its romaji title ("Shingeki no Kyojin"), so
///    the inner source's strict exact-title match found no Arabic
///    source at all and resolved SDK-only — silently English.
///    [episodes] therefore also tries [altTitle] (the AniList romaji
///    title, supplied by the detail screen) when the primary title has
///    no Arabic exact match. Exact normalized matches count, plus the season-suffix
///    equivalence in [sameTitle] ("Season 2" = "2nd Season" = trailing
///    "2"); a fuzzy hit could play a different show, so there is no
///    fuzzy fallback here.
class ArabicFirstStreamSource implements StreamSource {
  ArabicFirstStreamSource({
    required this.title,
    this.altTitle,
    this.altTitles = const [],
    this.presetHits = const [],
    this.presetEpisodes = const [],
    required this._backend,
  });

  /// Display title (AniList English title when one exists).
  final String title;

  /// Alternate title for the same show (AniList romaji), or null when
  /// unknown.
  final String? altTitle;

  /// Every other name AniList gives the show (native, synonyms):
  /// resolution matches by all of them, and searches them (phase 2)
  /// when the display + romaji titles match nothing, so a work the
  /// Arabic catalogs carry under any name is found.
  final List<String> altTitles;

  /// Exact matches + episode numbers the details screen already
  /// resolved for this work (PlayerArgs.resolvedHits/Episodes).
  /// With them, [episodes] skips the title search — and, when
  /// [presetEpisodes] is present, the listing fetch too — that
  /// details already paid for. A preset failure falls back to
  /// the full resolution below, never to a dead end.
  final List<TitleHit> presetHits;
  final List<int> presetEpisodes;

  final BackendClient _backend;

  static const _arabicProviders = {
    'arabic_backend',
    'animeify',
    'animecloud-legacy',
    'animecloud_legacy',
    'animerift',
    'anime_rift',
    'anime4up',
    'anime_4up',
    'animeluxe',
    'anime_luxe',
    'luxe',
    'slayer',
    'animeslayer',
    'anime_slayer',
  };

  /// A hit is Arabic-family by its provider field or by the source
  /// prefix encoded in its id ('anime4up:…' under 'arabic_backend').
  static bool _isArabicHit(TitleHit h) {
    if (_arabicProviders.contains(h.provider)) return true;
    final colon = h.id.indexOf(':');
    return colon > 0 && _arabicProviders.contains(h.id.substring(0, colon));
  }

  /// Inner source for the title [episodes] resolved to. Created per
  /// [episodes] call; [streams] delegates to it.
  BackendStreamSource? _inner;
  List<TitleHit> _hits = const [];

  /// Primary candidates: display first, romaji alt second.
  List<String> get _candidates => titleCandidates(title, altTitle: altTitle);

  /// Every candidate including native/synonym spellings.
  List<String> get _allCandidates =>
      titleCandidates(title, altTitle: altTitle, altTitles: altTitles);

  /// Backend titles to try, best first: the backend's own spelling of
  /// every Arabic hit matching any candidate (exact matches before
  /// season-suffix variants), then the candidates themselves.
  ///
  /// All search queries (candidates plus their pre-subtitle heads,
  /// [searchQueriesFor]) run in parallel and pool, matched against all
  /// candidates — searching the English title often returns the romaji
  /// listing and vice versa, and the head query surfaces listings the
  /// full English title misses (Frieren, verified live 2026-12-14).
  /// Sequential candidate searches also stacked their latencies inside
  /// the player's 60s budget. A failed search (backend 503 while its
  /// providers are momentarily down) does not abort the others; it is
  /// reported so [episodes] can tell a flaky partial answer from an
  /// honest no-match. Passing the backend's own spelling to the inner
  /// source is what fixes season titles: AniList "Black Clover
  /// Season 2" exact-matches nothing, but the backend lists the same
  /// season as "Black Clover 2nd Season", and that spelling resolves.
  Future<({List<String> titles, bool hadHits, bool searchFailed})>
  _resolveTitles() async {
    var searchFailed = false;
    final pooled = <dynamic>[];
    Future<void> searchAll(List<String> queries) async {
      final answers = await Future.wait([
        for (final q in queries)
          () async {
            try {
              return await _backend.searchAnime(q, includeRaw: true);
            } catch (_) {
              // The other candidates may still answer; if none does,
              // the candidates themselves are tried and the inner
              // source throws its honest error.
              searchFailed = true;
              return const <dynamic>[];
            }
          }(),
      ]);
      for (final a in answers) {
        pooled.addAll(a);
      }
    }

    // Phase 1: display + romaji (plus pre-subtitle heads). Phase 2
    // (native/synonyms) only on a total miss, so the common case
    // costs no extra backend searches. Hits must carry Arabic
    // evidence ([_isArabicHit]: Arabic provider, or Arabic source
    // prefix in the id).
    final phase1Queries = searchQueriesFor(_candidates);
    await searchAll(phase1Queries);
    bool usable(TitleHit h) => _isArabicHit(h) || h.raw;
    var hits = matchTitleHits(pooled, _allCandidates).where(usable).toList();
    if (hits.where(_isArabicHit).isEmpty &&
        _allCandidates.length > _candidates.length) {
      await searchAll([
        for (final q in searchQueriesFor(_allCandidates))
          if (!phase1Queries.any((p) => normTitle(p) == normTitle(q))) q,
      ]);
      hits = matchTitleHits(pooled, _allCandidates).where(usable).toList();
    }
    final out = <String>[];
    for (final t in [...hits.map((h) => h.title), ..._allCandidates]) {
      if (!out.any((x) => normTitle(x) == normTitle(t))) out.add(t);
    }
    _hits = hits;
    return (titles: out, hadHits: hits.isNotEmpty, searchFailed: searchFailed);
  }

  @override
  Future<List<Episode>> episodes(String animeId) async {
    // One retry when the first pass failed but the backend had either
    // matched this title on an Arabic source or failed a search: that
    // is a flaky partial answer, not proof of no Arabic translation.
    // Frieren ep 1 read "no Arabic translation yet" on first open and
    // played after manual retries — the retry now happens here, once,
    // before the honest unavailable is shown. A clean no-match (every
    // search answered, nothing matched) is not retried.
    for (var attempt = 0; attempt < 2; attempt++) {
      // Details already resolved this work: reuse its matches (and
      // listing) instead of searching again. Only the first pass
      // uses the preset — if it fails, the retry below resolves
      // from scratch exactly as before.
      final usePreset = attempt == 0 && presetHits.isNotEmpty;
      final resolved = usePreset
          ? (titles: const <String>[], hadHits: true, searchFailed: false)
          : await _resolveTitles();
      final hits = usePreset ? presetHits : _hits;
      // Try each resolved backend title until one serves episodes:
      // the first spelling's provider being down must not fail the
      // episode when the same work matched under another
      // spelling/source.
      final arabicHits = [
        for (final h in hits)
          if (h.arabic || _isArabicHit(h)) h,
      ];
      final rawHits = [
        for (final h in hits)
          if (!h.arabic && !_isArabicHit(h) && h.raw) h,
      ];
      final attempts = <BackendStreamSource>[
        if (arabicHits.isNotEmpty)
          BackendStreamSource(
            title: arabicHits.first.title,
            backend: _backend,
            matches: arabicHits,
            presetEpisodes: usePreset ? presetEpisodes : const [],
          ),
        // With a preset Arabic listing in hand the Arabic source
        // is the winner by construction; starting the raw listing
        // too would only repeat a request details already made.
        if (rawHits.isNotEmpty &&
            !(usePreset && presetEpisodes.isNotEmpty && arabicHits.isNotEmpty))
          BackendStreamSource(
            title: rawHits.first.title,
            backend: _backend,
            matches: rawHits,
            allowRaw: true,
            // The details listing is Arabic when an Arabic hit
            // served it; only hand its numbers to the raw source
            // when no Arabic hit exists (raw served the listing).
            presetEpisodes: usePreset && arabicHits.isEmpty
                ? presetEpisodes
                : const [],
          ),
        if (arabicHits.isEmpty && rawHits.isEmpty)
          for (final useTitle in resolved.titles)
            BackendStreamSource(title: useTitle, backend: _backend),
      ];
      // Arabic listing starts at once; the raw listing is delayed:
      // starting both together meant raw usually landed first and
      // then sat out a grace wait for Arabic anyway, while its
      // fan-out competed with the Arabic listing on the backend
      // (measured player re-list raw-first 0.8-2.3s vs Arabic
      // 0.07-0.2s cached, 2026-12-20). Raw now starts only if
      // Arabic has not answered within 1.5s (or failed), and a raw
      // winner still yields to an Arabic answer within 1.5s.
      Object? lastError;
      final arabicDone = Completer<bool>();
      final rawIndex = (arabicHits.isNotEmpty && rawHits.isNotEmpty) ? 1 : -1;
      final futures = <Future<(BackendStreamSource, List<Episode>)?>>[
        for (var i = 0; i < attempts.length; i++)
          () async {
            final inner = attempts[i];
            if (i == rawIndex) {
              final arabicWon = await Future.any([
                Future<void>.delayed(const Duration(milliseconds: 1500))
                    .then((_) => false),
                arabicDone.future,
              ]);
              if (arabicWon) return null;
            }
            try {
              final eps = await inner.episodes(animeId);
              if (i == 0 && !arabicDone.isCompleted) {
                arabicDone.complete(eps.isNotEmpty);
              }
              return eps.isEmpty ? null : (inner, eps);
            } catch (e) {
              if (i == 0 && !arabicDone.isCompleted) {
                arabicDone.complete(false);
              }
              lastError = e;
              return null;
            }
          }(),
      ];
      (BackendStreamSource, List<Episode>)? winner;
      if (futures.isEmpty) {
        winner = null;
      } else if (futures.length == 1) {
        winner = await futures.first;
      } else {
        final first = await Future.any(futures);
        if (first != null && identical(first.$1, attempts.first)) {
          winner = first;
        } else if (first != null) {
          winner = await futures.first
              .timeout(
                const Duration(milliseconds: 1500),
                onTimeout: () => null,
              )
              .then((arabic) => arabic ?? first);
        } else {
          for (final f in futures.skip(1)) {
            winner = await f;
            if (winner != null) break;
          }
        }
      }
      if (winner != null) {
        _inner = winner.$1;
        return winner.$2;
      }
      final flaky = resolved.hadHits || resolved.searchFailed;
      if (attempt == 0 && flaky) continue;
      throw lastError ?? const NoArabicSourceException();
    }
    throw const NoArabicSourceException();
  }

  @override
  Future<List<PlayableStream>> streams(Episode episode) async {
    final inner = _inner;
    if (inner == null) throw StateError('episodes() must be called first');
    // Arabic-only, enforced client-side as well as on the backend: a
    // variant with no Arabic subtitles (not hardsub, no Arabic track)
    // is dropped, never kept as a silent English fallback. When nothing
    // Arabic remains the episode is honestly unavailable.
    final variants = await inner.streams(episode);
    final arabic = [
      for (final v in variants)
        if (v.isArabic) v,
    ];
    if (arabic.isNotEmpty) return sortArabicFirst(arabic);
    // No Arabic source: raw video only, and the player must attach
    // addon Arabic/auto-translated Arabic before playing it.
    final raw = [
      for (final v in variants)
        if (v.isAddonEligible) v,
    ];
    if (raw.isEmpty) throw const NoArabicSourceException();
    return sortArabicFirst(raw);
  }

  /// Arabic-first order for one episode's variants. Static so tests can
  /// call it directly. The player plays the first variant by default, so
  /// this order is what decides the language the user actually hears.
  /// IP-bound last (its token is bound to the backend's address and
  /// will usually refuse the phone): every playable variant ahead of
  /// it, whatever the tier. Then container (the iOS rule, unchanged):
  /// an MKV never becomes the default when a playable container
  /// exists. Then Arabic first, then the same quality/HLS order the
  /// inner source uses. Full ties keep the inner source's order.
  static List<PlayableStream> sortArabicFirst(List<PlayableStream> streams) {
    final out = [...streams];
    const qualityOrder = ['1080p', '720p', '480p', 'default'];
    int qualityRank(String q) {
      final i = qualityOrder.indexOf(q);
      return i < 0 ? qualityOrder.length : i;
    }

    int arabicRank(PlayableStream s) {
      if (s.hardsub) return 0; // Arabic burned into the video.
      if (s.subtitles.any((t) => t.lang == 'ar')) return 1; // soft Arabic subs.
      return 2; // no Arabic subtitles on this variant.
    }

    out.sort((a, b) {
      final bound = (a.ipBound ? 1 : 0).compareTo(b.ipBound ? 1 : 0);
      if (bound != 0) return bound;
      final container = (a.isMkv ? 1 : 0).compareTo(b.isMkv ? 1 : 0);
      if (container != 0) return container;
      final arabic = arabicRank(a).compareTo(arabicRank(b));
      if (arabic != 0) return arabic;
      final rank = qualityRank(a.quality).compareTo(qualityRank(b.quality));
      if (rank != 0) return rank;
      final hls = (b.isM3u8 ? 1 : 0) - (a.isM3u8 ? 1 : 0);
      if (hls != 0) return hls;
      return 0;
    });
    return out;
  }

  /// Title-level subtitle availability, for the detail screen's honest
  /// label. Uses the same exact-match rule (primary title, then the romaji
  /// alt title) the player resolution uses, so the label never promises
  /// Arabic the player cannot serve. Any failure (backend down, cold
  /// start timeout) is `unknown`: the screen shows no chip at all rather
  /// than a wrong one.
  static Future<ArabicAvailability> checkArabicAvailability(
    BackendClient backend,
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
  }) async {
    final primary = titleCandidates(title, altTitle: altTitle);
    final candidates = titleCandidates(
      title,
      altTitle: altTitle,
      altTitles: altTitles,
    );
    final pooled = <dynamic>[];
    var answered = 0;
    Future<void> searchAll(List<String> queries) async {
      final answers = await Future.wait([
        for (final q in queries)
          () async {
            try {
              final r = await backend.searchAnime(q, includeRaw: true);
              answered++;
              return r;
            } catch (_) {
              return const <dynamic>[];
            }
          }(),
      ]);
      for (final a in answers) {
        pooled.addAll(a);
      }
    }

    final phase1Queries = searchQueriesFor(primary);
    await searchAll(phase1Queries);
    if (matchTitleHits(pooled, candidates).isEmpty &&
        candidates.length > primary.length) {
      await searchAll([
        for (final q in searchQueriesFor(candidates))
          if (!phase1Queries.any((p) => normTitle(p) == normTitle(q))) q,
      ]);
    }
    if (answered == 0) return ArabicAvailability.unknown;
    final hits = matchTitleHits(pooled, candidates);
    if (hits.any(_isArabicHit)) {
      return ArabicAvailability.arabic;
    }
    if (hits.isEmpty) return ArabicAvailability.unknown;
    return ArabicAvailability.englishOnly;
  }
}
