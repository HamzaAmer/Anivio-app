// Season, built to the approved standalone Season preview spec: opens on
// the current season, a season/year selector, a 2:3 poster grid with
// English titles and ratings, popularity/score sort, a genre filter, and
// an Upcoming section (anime / manga / manhwa) with release dates, day
// countdowns and reminder bells. Loading, empty, error and offline states
// each render in the design system with a retry where one makes sense.
//
// Data is AniList through [SeasonSource] (injected; tests pass a fake).
// Reminder bells are a local persisted mark via Prefs — there is no push
// infrastructure yet, so marking one schedules nothing; the mark is what
// a future notification pass will read.
//
// Tokens: app/lib/design/anivio_tokens.dart. Icons: anivio_icons.dart.
// Flat fallback surfaces (#141418 / #26262e), no gradients, no shadows,
// simple fades only.
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, RefreshIndicator;

import '../data/api/api_client.dart' show ApiClient, ApiException;
import '../data/app_state.dart' show genreNames;
import '../data/models.dart';
import '../data/prefs.dart';
import '../data/sources/anilist_source.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_design_system.dart';
import 'nav_args.dart';
import 'real_data_widgets.dart' show CoverImage, genreAr, showPosterStatusSheet;

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _rowInk => anivioTone(0xFFE8E5EA);

/// Genre filter chips: الكل + AniList's fetched GenreCollection
/// (cached; built-in list only until the first fetch lands).
List<(String, String?)> get _genres => [
  ('الكل', null),
  for (final g in genreNames.value) (genreAr(g), g),
];

/// Upcoming tabs: label, AniList type, countryOfOrigin (manhwa = KR manga).
const List<(String, String, String?)> _upcomingTabs = [
  ('أنمي', 'ANIME', null),
  ('مانجا', 'MANGA', 'JP'),
  ('مانهوا', 'MANGA', 'KR'),
];

enum _Load { loading, ready, empty, error, offline }

class ReferenceSeasonScreen extends StatefulWidget {
  const ReferenceSeasonScreen({
    super.key,
    this.source,
    this.now,
    this.onOpenDetails,
  });

  /// Season/upcoming data. Null builds the real AniList source; the shell
  /// passes the shared one, tests pass a fake.
  final SeasonSource? source;

  /// Clock for "current season" and countdowns. Tests pin it.
  final DateTime Function()? now;

  /// Poster / upcoming-row tap: opens details for that work.
  final OpenDetails? onOpenDetails;

  @override
  State<ReferenceSeasonScreen> createState() => _ReferenceSeasonScreenState();
}

class _ReferenceSeasonScreenState extends State<ReferenceSeasonScreen> {
  late final SeasonSource _source = widget.source ?? AniListSource(ApiClient());

  late SeasonKind _season;

  /// «الكل»: all four seasons of the year mixed in one endless list.
  bool _allSeasons = false;
  late int _year;
  String _sort = 'POPULARITY_DESC';
  String? _genre;

  _Load _state = _Load.loading;
  List<Media> _works = const [];

  /// The season/year/sort/genre [_works] belongs to. A failed refresh
  /// of the same selection keeps showing it instead of an error card;
  /// a different selection never shows the old selection's works.
  String? _worksKey;
  int _gen = 0;

  String get _selectionKey =>
      '${_allSeasons ? 'ALL' : _season.api}:$_year:$_sort:${_genre ?? ''}';

  /// One page of the current selection. «الكل» fetches the four
  /// seasons in parallel and interleaves them (sort/genre apply to
  /// each), deduped — one mixed endless list for the year.
  /// (works, ended): ended only when every queried season returned
  /// a short page — a merged «الكل» page can exceed one season's
  /// page size while individual seasons still have more.
  Future<(List<Media>, bool)> _fetchSeasonPage(int page) async {
    if (!_allSeasons) {
      final works = await _source.season(
        season: _season,
        year: _year,
        sort: _sort,
        genre: _genre,
        page: page,
      );
      return (works, works.length < 30);
    }
    // One season failing/slow must not blank the whole «الكل» grid:
    // partial results populate, skeleton never sticks.
    final lists = await Future.wait([
      for (final s in SeasonKind.values)
        _source
            .season(
              season: s,
              year: _year,
              sort: _sort,
              genre: _genre,
              page: page,
            )
            .timeout(const Duration(seconds: 25))
            .catchError((_) => <Media>[]),
    ]);
    if (lists.every((l) => l.isEmpty) && page == 1) {
      throw StateError('season all empty');
    }
    final out = <Media>[];
    final seen = <int?>{};
    for (var i = 0; i < 30; i++) {
      for (final list in lists) {
        if (i < list.length && seen.add(list[i].id)) out.add(list[i]);
      }
    }
    return (out, lists.every((l) => l.length < 30));
  }

  /// Endless season grid + upcoming rows: pages append on scroll,
  /// deduped, ending only when AniList runs out.
  final ScrollController _scroll = ScrollController();
  int _seasonPage = 1;
  bool _seasonMoreBusy = false;
  bool _seasonMoreFailed = false;
  bool _seasonEnded = false;
  final Map<int, int> _upPage = {};
  final Set<int> _upEnded = {};
  final Set<int> _upMoreFailed = {};
  bool _upMoreBusy = false;

  int _upTab = 0;
  final Map<int, _Load> _upState = {};
  final Map<int, List<Media>> _upWorks = {};
  int _upGen = 0;

  DateTime get _now => widget.now?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    final now = _now;
    _season = seasonOf(now);
    _year = now.year;
    _scroll.addListener(_onScroll);
    genreNames.addListener(_rebuild);
    _loadSeason();
    _loadUpcoming(0);
  }

  @override
  void dispose() {
    genreNames.removeListener(_rebuild);
    _scroll.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels < pos.maxScrollExtent - 800) return;
    _loadMoreSeason();
    _loadMoreUpcoming(_upTab);
  }

  Future<void> _loadMoreSeason() async {
    if (_seasonMoreBusy ||
        _seasonEnded ||
        _seasonMoreFailed ||
        _state != _Load.ready) {
      return;
    }
    final gen = _gen;
    setState(() => _seasonMoreBusy = true);
    try {
      final (works, ended) = await _fetchSeasonPage(_seasonPage + 1);
      if (!mounted || gen != _gen) return;
      setState(() {
        _seasonPage++;
        _seasonEnded = ended;
        final have = {for (final m in _works) m.id};
        _works = [
          ..._works,
          for (final m in works)
            if (have.add(m.id)) m,
        ];
      });
    } catch (_) {
      if (mounted && gen == _gen) {
        setState(() => _seasonMoreFailed = true);
      }
    } finally {
      if (mounted) setState(() => _seasonMoreBusy = false);
    }
  }

  Future<void> _loadMoreUpcoming(int tab) async {
    if (_upMoreBusy || _upEnded.contains(tab) || _upMoreFailed.contains(tab)) {
      return;
    }
    if ((_upWorks[tab] ?? const []).isEmpty) return;
    _upMoreBusy = true;
    try {
      final (_, type, country) = _upcomingTabs[tab];
      final page = (_upPage[tab] ?? 1) + 1;
      final works = await _source.upcoming(
        type: type,
        country: country,
        page: page,
      );
      if (!mounted) return;
      setState(() {
        _upMoreFailed.remove(tab);
        _upPage[tab] = page;
        if (works.length < 20) _upEnded.add(tab);
        final have = {for (final m in _upWorks[tab]!) m.id};
        _upWorks[tab] = [
          ..._upWorks[tab]!,
          for (final m in works)
            if (have.add(m.id)) m,
        ];
      });
    } catch (_) {
      // Keep the last good list; the footer offers retry instead of
      // silently ending the upcoming list.
      if (mounted) setState(() => _upMoreFailed.add(tab));
    } finally {
      _upMoreBusy = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _loadSeason() async {
    final gen = ++_gen;
    final key = _selectionKey;
    // Refreshing the selection already on screen keeps it visible
    // while loading (and if the refresh fails); switching selection
    // shows the skeleton, never the previous selection's works.
    final keepStale = _worksKey == key && _works.isNotEmpty;
    if (!keepStale) setState(() => _state = _Load.loading);
    try {
      final (works, ended) = await _fetchSeasonPage(1);
      if (!mounted || gen != _gen) return;
      setState(() {
        _works = works;
        _seasonPage = 1;
        _seasonEnded = ended;
        _seasonMoreFailed = false;
        _worksKey = key;
        _state = works.isEmpty ? _Load.empty : _Load.ready;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      if (keepStale) return; // last good list stays; pull to retry
      setState(() => _state = _isOffline(e) ? _Load.offline : _Load.error);
    }
  }

  Future<void> _loadUpcoming(int tab) async {
    final gen = ++_upGen;
    if ((_upWorks[tab] ?? const []).isEmpty) {
      setState(() => _upState[tab] = _Load.loading);
    }
    try {
      final (_, type, country) = _upcomingTabs[tab];
      final works = await _source.upcoming(type: type, country: country);
      if (!mounted || gen != _upGen) return;
      setState(() {
        _upWorks[tab] = works;
        _upPage[tab] = 1;
        if (works.length < 20) {
          _upEnded.add(tab);
        } else {
          _upEnded.remove(tab);
        }
        _upState[tab] = works.isEmpty ? _Load.empty : _Load.ready;
      });
    } catch (e) {
      if (!mounted || gen != _upGen) return;
      // A failed refresh keeps the tab's last good list on screen.
      if ((_upWorks[tab] ?? const []).isNotEmpty) {
        setState(() => _upState[tab] = _Load.ready);
        return;
      }
      setState(
        () => _upState[tab] = _isOffline(e) ? _Load.offline : _Load.error,
      );
    }
  }

  /// No HTTP status means the request never reached AniList (no
  /// connection, DNS, timeout) — that is the offline state, distinct
  /// from the server answering with an error.
  bool _isOffline(Object e) => e is ApiException && e.status == null;

  void _pickSeason(SeasonKind s) {
    if (!_allSeasons && s == _season) return;
    setState(() {
      _season = s;
      _allSeasons = false;
    });
    _loadSeason();
  }

  void _pickAllSeasons() {
    if (_allSeasons) return;
    setState(() => _allSeasons = true);
    _loadSeason();
  }

  void _pickYear(int delta) {
    setState(() => _year += delta);
    _loadSeason();
  }

  void _pickSort(String sort) {
    if (sort == _sort) return;
    setState(() => _sort = sort);
    _loadSeason();
  }

  void _pickGenre(String? genre) {
    if (genre == _genre) return;
    setState(() => _genre = genre);
    _loadSeason();
  }

  void _pickUpTab(int tab) {
    setState(() => _upTab = tab);
    if (!_upState.containsKey(tab)) _loadUpcoming(tab);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () async {
              await Future.wait([_loadSeason(), _loadUpcoming(_upTab)]);
            },
            child: SingleChildScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 122),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _head(),
                  _seasonSelector(),
                  _sortRow(),
                  _genreRow(),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: KeyedSubtree(
                      key: ValueKey(_state),
                      child: _seasonBody(),
                    ),
                  ),
                  _upcomingHead(),
                  _upcomingTabsRow(),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: KeyedSubtree(
                      key: ValueKey('up-$_upTab-${_upState[_upTab]}'),
                      child: _upcomingBody(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// .app-head in the library/profile shape: title, the season label
  /// under it, and the calendar circle at the end.
  Widget _head() {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'الموسم',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: _allSeasons
                            ? 'أنمي السنة كاملة · '
                            : 'أنمي ${_season.arabic} · ',
                      ),
                      TextSpan(
                        text: _allSeasons
                            ? '$_year'
                            : '${_season.label} $_year',
                        style: const TextStyle(
                          fontFamily: AnivioType.latinFace,
                        ),
                      ),
                    ],
                  ),
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: AnivioColour.muted,
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: _surface,
              shape: BoxShape.circle,
              border: Border.all(color: _surfaceBorder),
            ),
            child: Center(
              child: AnivioIcon(
                'calendar-days',
                size: 21,
                color: AnivioColour.accent2,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Four season chips for the chosen year, with a year stepper.
  Widget _seasonSelector() {
    return Row(
      children: [
        _stepButton('chevron-right', () => _pickYear(-1)),
        const SizedBox(width: 8),
        Text(
          '$_year',
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontFamily: AnivioType.latinFace,
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: AnivioColour.ink,
          ),
        ),
        const SizedBox(width: 8),
        _stepButton('chevron-left', () => _pickYear(1)),
        const SizedBox(width: 12),
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip('الكل', _allSeasons, _pickAllSeasons),
              for (final s in SeasonKind.values)
                _chip(
                  s.arabic,
                  !_allSeasons && s == _season,
                  () => _pickSeason(s),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stepButton(String icon, VoidCallback onTap) {
    return AnivioPressable(
      onTap: onTap,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: _surface,
          shape: BoxShape.circle,
          border: Border.all(color: _surfaceBorder),
        ),
        child: Center(
          child: AnivioIcon(icon, size: 18, color: AnivioColour.ink),
        ),
      ),
    );
  }

  Widget _sortRow() {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          AnivioIcon(
            'sliders-horizontal',
            size: 17,
            color: AnivioColour.accent2,
          ),
          _chip(
            'الأكثر شعبية',
            _sort == 'POPULARITY_DESC',
            () => _pickSort('POPULARITY_DESC'),
          ),
          _chip(
            'الأعلى تقييمًا',
            _sort == 'SCORE_DESC',
            () => _pickSort('SCORE_DESC'),
          ),
        ],
      ),
    );
  }

  Widget _genreRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < _genres.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              _chip(
                _genres[i].$1,
                _genre == _genres[i].$2,
                () => _pickGenre(_genres[i].$2),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The reference chip: panel fill, accent fill when on, radius 999.
  Widget _chip(String label, bool on, VoidCallback onTap) {
    return AnivioPressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: on ? AnivioColour.accent : _surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: on ? AnivioColour.accent : _surfaceBorder),
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: on ? anivioTone(0xFFFFFFFF) : anivioTone(0xFFD9D4DC),
            ),
          ),
        ),
      ),
    );
  }

  Widget _seasonBody() {
    return switch (_state) {
      _Load.loading => _skeletonGrid(),
      _Load.ready => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _posterGrid(_works),
          if (_seasonMoreFailed)
            Padding(
              padding: const EdgeInsets.only(top: 24),
              child: _notice(
                'triangle-alert',
                'ما قدرناش نجيبوا المزيد',
                'صار خطأ من المصدر. حاول مرة ثانية.',
                onRetry: () {
                  setState(() => _seasonMoreFailed = false);
                  _loadMoreSeason();
                },
              ),
            )
          else if (_seasonMoreBusy)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text('جارٍ تحميل المزيد…', textAlign: TextAlign.center),
            )
          else if (_seasonEnded && _works.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text(
                'وصلت لآخر أعمال الموسم',
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
      _Load.empty => _notice(
        'search-x',
        'ما فيش أعمال هنا',
        'الموسم هذا بالتصفية هذي ما عنداش أعمال. جرّب تصنيف ثاني أو موسم ثاني.',
      ),
      _Load.offline => _notice(
        'wifi-off',
        'ما فيش اتصال',
        'يبدو إن الاتصال مقطوع. تأكد من النت وحاول مرة ثانية.',
        onRetry: _loadSeason,
      ),
      _Load.error => _notice(
        'triangle-alert',
        'ما قدرناش نجيبوا أعمال الموسم',
        'صار خطأ من المصدر. حاول مرة ثانية بعد شوية.',
        onRetry: _loadSeason,
      ),
    };
  }

  /// Flat placeholder posters while loading — static, no pulse.
  Widget _skeletonGrid() {
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 13.0;
        final w = (box.maxWidth - gap * 2) / 3;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < 6; i++)
              SizedBox(
                width: w,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(
                      aspectRatio: 2 / 3,
                      child: Container(
                        decoration: BoxDecoration(
                          color: _surface,
                          borderRadius: BorderRadius.circular(AnivioRadius.row),
                          border: Border.all(color: _surfaceBorder),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 12,
                      decoration: BoxDecoration(
                        color: _surface,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  /// Three-column poster grid, 2:3 covers, English title, rating pill.
  Widget _posterGrid(List<Media> works) {
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 13.0;
        final w = (box.maxWidth - gap * 2) / 3;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final work in works) SizedBox(width: w, child: _poster(work)),
          ],
        );
      },
    );
  }

  Widget _poster(Media work) {
    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: work.id == null
            ? null
            : () => showPosterStatusSheet(context, work),
        child: AnivioPressable(
          onTap: widget.onOpenDetails == null
              ? null
              : () => widget.onOpenDetails!(DetailsArgs.fromMedia(work)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 2 / 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AnivioRadius.row),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _cover(work.cover),
                      if (work.meta.isNotEmpty)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: anivioTone(0xD1000000),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const AnivioIcon(
                                  'star',
                                  size: 11,
                                  color: AnivioColour.gold,
                                  filled: true,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  work.meta,
                                  textDirection: TextDirection.ltr,
                                  style: TextStyle(
                                    fontFamily: AnivioType.latinFace,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                    color: anivioTone(0xFFFFFFFF),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                work.name,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.right,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  height: 1.25,
                  color: AnivioColour.ink,
                ),
              ),
              if (work.genres.isNotEmpty)
                Text(
                  genreAr(work.genres.first),
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: AnivioColour.faint,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Full artwork, never zoom-cropped (user 2026-12-15, as the home
  /// hero and details): contain over the panel, so a cover whose
  /// aspect differs from the 2:3 frame shows whole instead of
  /// losing its edges.
  Widget _cover(String url) => ColoredBox(
    color: _surface,
    child: CoverImage(url, fit: BoxFit.contain, decodeWidth: 140),
  );

  /// Empty / error / offline panel with an optional retry button.
  Widget _notice(
    String icon,
    String title,
    String body, {
    VoidCallback? onRetry,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Column(
        children: [
          AnivioIcon(icon, size: 34, color: AnivioColour.accent2),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 17,
              fontWeight: FontWeight.w900,
              color: AnivioColour.ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              height: 1.5,
              color: AnivioColour.muted,
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: 16),
            AnivioPressable(
              onTap: onRetry,
              child: Container(
                constraints: const BoxConstraints(minHeight: 46),
                padding: const EdgeInsets.symmetric(horizontal: 22),
                decoration: BoxDecoration(
                  color: AnivioColour.accent,
                  borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                ),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    'حاول مرة ثانية',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w900,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _upcomingHead() {
    return Padding(
      padding: EdgeInsets.only(top: 28, bottom: 14),
      child: Row(
        children: [
          AnivioIcon('clock', size: 19, color: AnivioColour.accent2),
          SizedBox(width: 9),
          Text(
            'قادم قريبًا',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 19,
              fontWeight: FontWeight.w900,
              color: AnivioColour.ink,
            ),
          ),
        ],
      ),
    );
  }

  Widget _upcomingTabsRow() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          for (var i = 0; i < _upcomingTabs.length; i++) ...[
            if (i > 0) const SizedBox(width: 8),
            _chip(_upcomingTabs[i].$1, _upTab == i, () => _pickUpTab(i)),
          ],
        ],
      ),
    );
  }

  Widget _upcomingBody() {
    final state = _upState[_upTab] ?? _Load.loading;
    return switch (state) {
      _Load.loading => _notice('clock', 'جارٍ التحميل…', 'نجيبوا في القادم.'),
      _Load.ready => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final work in _upWorks[_upTab] ?? const <Media>[])
            _upcomingRow(work),
          if (_upMoreFailed.contains(_upTab))
            _notice(
              'triangle-alert',
              'ما قدرناش نجيبوا المزيد',
              'صار خطأ من المصدر. حاول مرة ثانية.',
              onRetry: () {
                setState(() => _upMoreFailed.remove(_upTab));
                _loadMoreUpcoming(_upTab);
              },
            )
          else if (_upEnded.contains(_upTab) &&
              (_upWorks[_upTab] ?? const []).isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'وصلت لآخر القادم المعلن',
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
      _Load.empty => _notice(
        'calendar',
        'ما فيش قادم معلن',
        'ما فيش أعمال معلنة بتاريخ إصدار في القسم هذا توا.',
      ),
      _Load.offline => _notice(
        'wifi-off',
        'ما فيش اتصال',
        'يبدو إن الاتصال مقطوع. تأكد من النت وحاول مرة ثانية.',
        onRetry: () => _loadUpcoming(_upTab),
      ),
      _Load.error => _notice(
        'triangle-alert',
        'ما قدرناش نجيبوا القادم',
        'صار خطأ من المصدر. حاول مرة ثانية بعد شوية.',
        onRetry: () => _loadUpcoming(_upTab),
      ),
    };
  }

  /// One upcoming work: cover, English title, release date, countdown,
  /// and the reminder bell (a local persisted mark — see the file doc).
  Widget _upcomingRow(Media work) {
    final id = work.id;
    final reminded = id != null && Prefs.reminderOn(id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 11),
      child: AnivioPressable(
        onTap: widget.onOpenDetails == null
            ? null
            : () => widget.onOpenDetails!(DetailsArgs.fromMedia(work)),
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: _surface,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: _surfaceBorder),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  width: 52,
                  height: 72,
                  child: _cover(work.cover),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      work.name,
                      textDirection: TextDirection.ltr,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: AnivioColour.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _releaseLine(work),
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AnivioColour.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (id != null)
                AnivioPressable(
                  key: ValueKey('reminder-$id'),
                  onTap: () => setState(() => Prefs.toggleReminder(id)),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: reminded ? AnivioColour.accent : _surface,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: reminded ? AnivioColour.accent : _surfaceBorder,
                      ),
                    ),
                    child: Center(
                      child: AnivioIcon(
                        reminded ? 'bell' : 'bell-off',
                        size: 19,
                        color: reminded ? anivioTone(0xFFFFFFFF) : _rowInk,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// "12 Jan 2027 · بعد 23 يوم" — or an honest "date not announced" when
  /// the source gave no full date.
  String _releaseLine(Media work) {
    final d = work.startDate;
    if (d == null) return 'تاريخ الإصدار مش معلن بالكامل';
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final date = '${d.day} ${months[d.month - 1]} ${d.year}';
    final today = DateTime(_now.year, _now.month, _now.day);
    final days = DateTime(d.year, d.month, d.day).difference(today).inDays;
    final countdown = switch (days) {
      < 0 => 'صدر',
      0 => 'اليوم',
      1 => 'غدًا',
      2 => 'بعد يومين',
      _ => 'بعد $days يوم',
    };
    return '$date · $countdown';
  }
}
