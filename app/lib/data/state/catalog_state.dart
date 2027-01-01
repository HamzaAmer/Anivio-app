part of '../app_state.dart';

Future<void> loadGenres() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getStringList('anilist_genres_v1');
    if (cached != null && cached.isNotEmpty) genreNames.value = cached;
  } catch (_) {}
  try {
    final fetched = await anilistSource.genreCollection();
    if (fetched.isNotEmpty) {
      genreNames.value = fetched;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('anilist_genres_v1', fetched);
    }
  } catch (_) {
    // Fetch failed: cached/fallback list stays — chips still work.
  }
}

enum LoadStatus { loading, ready, error }

class CatalogState {
  const CatalogState(this.status, {this.snapshot, this.error});
  final LoadStatus status;
  final CatalogSnapshot? snapshot;
  final String? error;
}

/// A paged list that grows as the user scrolls. Page 1 may be seeded from the catalog snapshot.
class Feed {
  Feed(this.sort, {this.type = 'ANIME', this.country, this.per = 18});
  final String sort, type;
  final String? country;
  final int per;
  final items = ValueNotifier<List<Media>>(const []);
  final busy = ValueNotifier<bool>(false);
  final failed = ValueNotifier<bool>(false);
  final ended = ValueNotifier<bool>(false);
  int _page = 0;
  bool _done = false;

  /// Test seam: replaces the catalog page fetch (page number in,
  /// works out) so widget tests never touch the network.
  Future<List<Media>> Function(int page)? loaderOverride;

  void seed(List<Media> l, {required bool more}) {
    items.value = l;
    _page = 1;
    _done = !more;
    ended.value = !more;
    failed.value = false;
  }

  void reset() {
    items.value = const [];
    _page = 0;
    _done = false;
    ended.value = false;
    failed.value = false;
  }

  Future<void> more() async {
    if (useMock) {
      _done = true;
      ended.value = true;
      return;
    }
    if (busy.value || _done) return;
    busy.value = true;
    failed.value = false;
    try {
      final r = loaderOverride != null
          ? await loaderOverride!(_page + 1)
          : await catalogRepo.page(
              sort,
              type: type,
              country: country,
              page: _page + 1,
              per: per,
            );
      if (r.isEmpty && items.value.isEmpty) throw StateError('empty page');
      _page++;
      if (r.length < per) {
        _done = true;
        ended.value = true;
      }
      // Dedupe across pages AND within the page (a repeated row in
      // one AniList page must not render twice); id-less rows key
      // by title so distinct works never collapse into one.
      String identity(Media m) => '${m.id ?? m.name}';
      final have = {for (final e in items.value) identity(e)};
      items.value = [
        ...items.value,
        for (final m in r)
          if (have.add(identity(m))) m,
      ];
    } catch (_) {
      failed.value = true;
    } finally {
      busy.value = false;
    }
  }
}

/// Released episodes, newest first, paged as the user scrolls.
class EpisodeFeed {
  /// Test seam, like [Feed.loaderOverride].
  Future<List<AiredEpisode>> Function(int page)? loaderOverride;
  final items = ValueNotifier<List<AiredEpisode>>(const []);
  final busy = ValueNotifier<bool>(false);
  final failed = ValueNotifier<bool>(false);
  final ended = ValueNotifier<bool>(false);
  int _page = 0;

  void reset() {
    items.value = const [];
    _page = 0;
    ended.value = false;
    failed.value = false;
  }

  Future<void> more() async {
    if (useMock || busy.value || ended.value) return;
    busy.value = true;
    failed.value = false;
    try {
      final r = loaderOverride != null
          ? await loaderOverride!(_page + 1)
          : await catalogRepo.aired(page: _page + 1, per: 20);
      _page++;
      if (r.isEmpty) {
        if (items.value.isEmpty) throw StateError('no episodes');
        ended.value = true;
      }
      // Dedupe by episode identity (work + episode number), across
      // pages and within the page itself: pages overlap as new
      // episodes air and shift the schedule under the paging.
      String identity(AiredEpisode e) =>
          '${e.media.id ?? e.media.name}:${e.episode}';
      final have = {for (final e in items.value) identity(e)};
      items.value = [
        ...items.value,
        for (final e in r)
          if (have.add(identity(e))) e,
      ];
    } catch (_) {
      failed.value = true;
    } finally {
      busy.value = false;
    }
  }
}

/// Loads trending and popular. On failure the state is `error`, the UI shows it.
Map<String, dynamic> _mediaJson(Media m) => {
  'n': m.name,
  'c': m.cover,
  'm': m.meta,
  'i': m.id,
  'b': m.banner,
  'y': m.year,
  'e': m.episodes,
};
Media _mediaFrom(Map<String, dynamic> j) => Media(
  j['n'] as String,
  j['c'] as String,
  meta: (j['m'] ?? '') as String,
  id: j['i'] as int?,
  banner: j['b'] as String?,
  year: j['y'] as int?,
  episodes: j['e'] as int?,
);

/// The last good home catalog, so the app shows titles at once while the network answers.
CatalogSnapshot? _cachedSnapshot() {
  try {
    final raw = Prefs.catalogJson;
    if (raw == null) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    List<Media> l(String k) => [
      for (final x in j[k] as List) _mediaFrom(x as Map<String, dynamic>),
    ];
    final t = l('t'), p = l('p');
    if (t.isEmpty || p.isEmpty) return null;
    return CatalogSnapshot(
      trending: t,
      popular: p,
      source: CatalogSource.anilist,
    );
  } catch (_) {
    return null;
  }
}

/// Concurrent calls (startup + a pull-to-refresh landing on top of it)
/// share one catalog fetch instead of firing the AniList pair twice.
Future<void> loadCatalog() {
  final existing = _catalogLoadInFlight;
  if (existing != null) return existing;
  final future = _loadCatalog();
  _catalogLoadInFlight = future;
  future.then(
    (_) => _catalogLoadInFlight = null,
    onError: (_) => _catalogLoadInFlight = null,
  );
  return future;
}

Future<void> _loadCatalog() async {
  unawaited(loadLastEpisodes());
  final cached = catalog.value.snapshot == null && !useMock
      ? _cachedSnapshot()
      : null;
  if (cached != null) {
    catalog.value = CatalogState(LoadStatus.ready, snapshot: cached);
    trendingFeed.seed(cached.trending, more: true);
    popularFeed.seed(cached.popular, more: true);
    dataTick.value++;
  } else if (catalog.value.snapshot == null) {
    catalog.value = const CatalogState(LoadStatus.loading);
  }
  try {
    final snap = await catalogRepo.load();
    if (snap.trending.isEmpty && snap.popular.isEmpty) {
      throw StateError('empty catalog');
    }
    if (!useMock && snap.source == CatalogSource.anilist) {
      Prefs.saveCatalogJson(
        jsonEncode({
          't': [for (final m in snap.trending) _mediaJson(m)],
          'p': [for (final m in snap.popular) _mediaJson(m)],
        }),
      );
    }
    catalog.value = CatalogState(LoadStatus.ready, snapshot: snap);
    final more = snap.source == CatalogSource.anilist;
    trendingFeed.seed(snap.trending, more: more);
    popularFeed.seed(snap.popular, more: more);
    // The other feeds own their lifecycle (home starts them, pull-to-
    // refresh resets them). Resetting them here wiped rows that had
    // already loaded while the catalog was in flight — manga/manhwa
    // on «الكل» then sat on the sakura forever, because nothing
    // re-asked for them (Hamza 2026-12-27; «المزيد» worked because
    // the category page fetches fresh).
  } catch (e) {
    // Keep showing the cached titles if there are any; otherwise show the real error.
    if (catalog.value.snapshot == null) {
      catalog.value = CatalogState(LoadStatus.error, error: '$e');
    }
  }
  dataTick.value++;
}

List<Media> get trending => catalog.value.snapshot?.trending ?? const [];
List<Media> get explore => catalog.value.snapshot?.popular ?? const [];

/// Hero: first trending title with a banner, else the first one. Null until loaded.
Media? get heroTitle {
  final t = trending;
  if (t.isEmpty) return null;
  final top = t.firstWhere((m) => m.banner != null, orElse: () => t.first);
  return Media(
    top.name,
    top.banner ?? top.cover,
    id: top.id,
    year: top.year,
    episodes: top.episodes,
    meta: [
      top.meta,
      top.year,
      top.episodes,
    ].where((e) => e != null && '$e'.isNotEmpty).join('  •  '),
  );
}

List<Media> get continueWatching => userRepo.continueWatching;
Media? get continueReading => userRepo.continueReading;
List<Media> get library => userRepo.library;
