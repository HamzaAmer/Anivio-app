// Season, built to the approved standalone Season preview spec: opens on
// the current season, a season/year selector, a 2:3 poster grid with
// English titles and ratings, popularity/score sort, a genre filter, and
// an Upcoming section (anime / manga / manhwa) with release dates, day
// countdowns and reminder bells. Loading, empty, error and offline states
// each render in the design system with a retry where one makes sense.
//
// Data is AniList through [SeasonSource] (injected; tests pass a fake).
// Reminder bells schedule a real local notification for 09:00 on the
// release date (season_reminder.dart); the bell only marks when the
// schedule succeeded — no date or no permission, no promise.
//
// Tokens: app/lib/design/anivio_tokens.dart. Icons: anivio_icons.dart.
// Flat fallback surfaces (#141418 / #26262e), no gradients, no shadows,
// simple fades only.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/api/api_client.dart' show ApiClient, ApiException;
import '../data/app_state.dart' show genreNames, tabRetapTick;
import '../data/models.dart';
import '../data/prefs.dart';
import '../data/season_reminder.dart';
import '../data/sources/anilist_source.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';
import '../design/sakura_refresh.dart';
import 'nav_args.dart';
import 'real_data_widgets.dart'
    show PosterImage, genreAr, showPosterStatusSheet;

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _rowInk => anivioTone(0xFFE8E5EA);

/// Genre filter chips: الكل + AniList's fetched GenreCollection
/// (cached; built-in list only until the first fetch lands). The
/// mapped list is cached against the source list identity — the
/// strip rebuilt it (and re-translated every genre) on each build.
List<String>? _genresSource;
List<(String, String?)> _genresCache = const [];

List<(String, String?)> get _genres {
  final source = genreNames.value;
  if (!identical(_genresSource, source)) {
    _genresSource = source;
    _genresCache = [('الكل', null), for (final g in source) (genreAr(g), g)];
  }
  return _genresCache;
}

/// Upcoming tabs: label, AniList type, countryOfOrigin (manhwa = KR manga).
const List<(String, String, String?)> _upcomingTabs = [
  ('أنمي', 'ANIME', null),
  ('مانغا', 'MANGA', 'JP'),
  ('مانهوا', 'MANGA', 'KR'),
];

enum _Load { loading, ready, empty, error, offline }

class ReferenceSeasonScreen extends StatefulWidget {
  const ReferenceSeasonScreen({
    super.key,
    this.source,
    this.now,
    this.onOpenDetails,
    this.reminderScheduler,
    this.reminderCanceller,
  });

  /// Season/upcoming data. Null builds the real AniList source; the shell
  /// passes the shared one, tests pass a fake.
  final SeasonSource? source;

  /// Clock for "current season" and countdowns. Tests pin it.
  final DateTime Function()? now;

  /// Poster / upcoming-row tap: opens details for that work.
  final OpenDetails? onOpenDetails;

  /// Test seams for the scheduled local notification. Null uses
  /// [SeasonReminder] (real OS schedule + permission).
  final Future<bool> Function(Media work, DateTime when)? reminderScheduler;
  final Future<void> Function(int mediaId)? reminderCanceller;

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
  String? _toast;
  Timer? _toastTimer;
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
  /// (works, ended, partial): partial = some season of «الكل»
  /// failed, so the grid is incomplete and must say so — and
  /// never declare the end while a season is missing.
  Future<(List<Media>, bool, bool)> _fetchSeasonPage(int page) async {
    if (!_allSeasons) {
      final works = await _source.season(
        season: _season,
        year: _year,
        sort: _sort,
        genre: _genre,
        page: page,
      );
      return (works, works.length < 30, false);
    }
    // One season failing/slow must not blank the whole «الكل» grid:
    // partial results populate, skeleton never sticks — but the
    // failure is reported, not hidden behind an empty list.
    var failures = 0;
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
            .catchError((_) {
              failures++;
              return <Media>[];
            }),
    ]);
    if (failures == SeasonKind.values.length) {
      throw StateError('season all failed');
    }
    if (lists.every((l) => l.isEmpty) && page == 1 && failures == 0) {
      return (const <Media>[], true, false);
    }
    final out = <Media>[];
    final seen = <int?>{};
    for (var i = 0; i < 30; i++) {
      for (final list in lists) {
        if (i < list.length && seen.add(list[i].id)) out.add(list[i]);
      }
    }
    return (
      out,
      failures == 0 && lists.every((l) => l.length < 30),
      failures > 0,
    );
  }

  /// Endless season grid + upcoming rows: pages append on scroll,
  /// deduped, ending only when AniList runs out.
  final ScrollController _scroll = ScrollController();
  int _seasonPage = 1;
  bool _seasonMoreBusy = false;
  bool _seasonMoreFailed = false;
  bool _seasonEnded = false;

  /// «الكل» with a season missing: the grid says so, with retry.
  bool _seasonPartial = false;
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
    tabRetapTick.addListener(_onTabRetap);
    genreNames.addListener(_rebuild);
    _loadSeason();
    _loadUpcoming(0);
  }

  void _onTabRetap() {
    if (tabRetapTick.value.tab != 1 || !_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    tabRetapTick.removeListener(_onTabRetap);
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
      final (works, ended, partial) = await _fetchSeasonPage(_seasonPage + 1);
      if (!mounted || gen != _gen) return;
      setState(() {
        _seasonPage++;
        _seasonEnded = ended;
        _seasonPartial = _seasonPartial || partial;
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
      final (works, ended, partial) = await _fetchSeasonPage(1);
      if (!mounted || gen != _gen) return;
      setState(() {
        _works = works;
        _seasonPage = 1;
        _seasonEnded = ended;
        _seasonPartial = partial;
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

  /// Sane year bounds: AniList seasons start in the 1960s, and
  /// two years ahead is as far as announced seasons go.
  int get _minYear => 1960;
  int get _maxYear => _now.year + 2;

  void _pickYear(int delta) {
    final next = (_year + delta).clamp(_minYear, _maxYear);
    if (next == _year) return;
    setState(() => _year = next);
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
        child: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: SakuraRefresh(
                onRefresh: () async {
                  await Future.wait([_loadSeason(), _loadUpcoming(_upTab)]);
                  return true;
                },
                // Slivers: the season grid and the upcoming rows both
                // grow page by page, and as eager Wrap/Column children
                // every accumulated poster/row rebuilt on each append
                // (and on every reminder toggle). Same padding
                // (18/10/18/122), same controller, same refresh.
                child: CustomScrollView(
                  controller: _scroll,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.only(
                        top: 10,
                        left: 18,
                        right: 18,
                      ),
                      sliver: SliverList.list(
                        children: [
                          _head(),
                          _seasonSelector(),
                          _sortRow(),
                          _genreRow(),
                        ],
                      ),
                    ),
                    _pad(_seasonBodySlivers()),
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      sliver: SliverList.list(
                        children: [_upcomingHead(), _upcomingTabsRow()],
                      ),
                    ),
                    _pad(_upcomingBodySlivers()),
                    const SliverToBoxAdapter(child: SizedBox(height: 122)),
                  ],
                ),
              ),
            ),
            if (_toast != null)
              Positioned(
                left: 20,
                right: 20,
                bottom: 110,
                child: IgnorePointer(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFFFF),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        _toast!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF111111),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Horizontal page padding around a body sliver group.
  Widget _pad(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    sliver: sliver,
  );

  /// The bodies' 200ms state fade, as a sliver: the old
  /// AnimatedSwitcher cross-faded whole eager bodies; a lazy
  /// sliver group cannot be cross-faded against its replacement,
  /// so the incoming state fades in over the same 200ms instead.
  /// Keyed by state, so appends within one state never re-fade.
  Widget _fadeSliver(Key key, List<Widget> slivers) {
    return TweenAnimationBuilder<double>(
      key: key,
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 200),
      builder: (_, value, child) =>
          SliverOpacity(opacity: value, sliver: child!),
      child: SliverMainAxisGroup(slivers: slivers),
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
        _stepButton(
          'chevron-right',
          _year <= _minYear ? null : () => _pickYear(-1),
          'السنة السابقة',
        ),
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
        _stepButton(
          'chevron-left',
          _year >= _maxYear ? null : () => _pickYear(1),
          'السنة التالية',
        ),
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

  Widget _stepButton(String icon, VoidCallback? onTap, String label) {
    return AnivioPressable(
      onTap: onTap,
      semanticLabel: label,
      expandHitTarget: true,
      child: Opacity(
        opacity: onTap == null ? 0.35 : 1,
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
      semanticLabel: label,
      selected: on,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        constraints: const BoxConstraints(minHeight: 44),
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

  Widget _seasonBodySlivers() {
    return _fadeSliver(ValueKey(_state), switch (_state) {
      _Load.loading => [SliverToBoxAdapter(child: _gridLoading())],
      _Load.ready => [
        if (_seasonPartial)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: _notice(
                'triangle-alert',
                'جزء من السنة ما وصلش',
                'موسم أو أكثر فشل تحميله، فالقائمة ناقصة توا.',
                onRetry: _loadSeason,
              ),
            ),
          ),
        _posterGrid(_works),
        if (_seasonMoreFailed)
          SliverToBoxAdapter(
            child: Padding(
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
            ),
          )
        else if (_seasonMoreBusy)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 24),
              child: Center(
                child: SakuraLoading.inline(
                  size: 24,
                  label: 'جارٍ تحميل المزيد…',
                ),
              ),
            ),
          )
        else if (_seasonEnded && _works.isNotEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 24),
              child: Text(
                'وصلت لآخر أعمال الموسم',
                textAlign: TextAlign.center,
              ),
            ),
          )
        else if (_works.isNotEmpty)
          // Reachable pagination: the next season page loads from
          // here, without scrolling through «قادم قريباً» first.
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Center(
                child: AnivioPressable(
                  onTap: _loadMoreSeason,
                  semanticLabel: 'حمّل المزيد من أعمال الموسم',
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    decoration: BoxDecoration(
                      color: _surface,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: _surfaceBorder),
                    ),
                    child: Center(
                      widthFactor: 1,
                      child: Text(
                        'حمّل المزيد',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: AnivioColour.accent2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
      _Load.empty => [
        SliverToBoxAdapter(
          child: _notice(
            'search-x',
            'ما فيش أعمال هنا',
            'الموسم هذا بالتصفية هذي ما عنداش أعمال. جرّب تصنيف ثاني أو موسم ثاني.',
          ),
        ),
      ],
      _Load.offline => [
        SliverToBoxAdapter(
          child: _notice(
            'wifi-off',
            'ما فيش اتصال',
            'يبدو إن الاتصال مقطوع. تأكد من النت وحاول مرة ثانية.',
            onRetry: _loadSeason,
          ),
        ),
      ],
      _Load.error => [
        SliverToBoxAdapter(
          child: _notice(
            'triangle-alert',
            'ما قدرناش نجيبوا أعمال الموسم',
            'صار خطأ من المصدر. حاول مرة ثانية بعد شوية.',
            onRetry: _loadSeason,
          ),
        ),
      ],
    });
  }

  /// The season grid still loading: the sakura where the grid will be.
  Widget _gridLoading() =>
      const SakuraLoading(size: 76, minHeight: 420, label: 'جارٍ التحميل…');

  /// Three-column poster grid, 2:3 covers, English title, rating
  /// pill. Lazy builder: only the posters near the viewport build.
  /// The cell extent is the poster's own anatomy — 2:3 cover, the
  /// 8 gap, up to two title lines and the genre line, text parts
  /// scaled with the user's text size — so rows keep the Wrap's
  /// 13/13 rhythm without clipping a two-line title.
  Widget _posterGrid(List<Media> works) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        const gap = 13.0;
        final w = (constraints.crossAxisExtent - gap * 2) / 3;
        final textScale = MediaQuery.textScalerOf(context).scale(1);
        return SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: gap,
            mainAxisSpacing: gap,
            mainAxisExtent: w * 1.5 + 8 + 57 * textScale,
          ),
          itemCount: works.length,
          itemBuilder: (_, i) => _poster(works[i]),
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
              PosterImage(
                work.cover,
                decodeWidth: 140,
                overlay: work.meta.isEmpty
                    ? null
                    : Positioned(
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

  Widget _upcomingBodySlivers() {
    final state = _upState[_upTab] ?? _Load.loading;
    final works = _upWorks[_upTab] ?? const <Media>[];
    return _fadeSliver(ValueKey('up-$_upTab-$state'), switch (state) {
      _Load.loading => const [
        SliverToBoxAdapter(
          child: SakuraLoading(
            size: 64,
            minHeight: 190,
            label: 'جارٍ التحميل…',
          ),
        ),
      ],
      _Load.ready => [
        SliverList.builder(
          itemCount: works.length,
          itemBuilder: (_, i) => _upcomingRow(works[i]),
        ),
        if (_upMoreFailed.contains(_upTab))
          SliverToBoxAdapter(
            child: _notice(
              'triangle-alert',
              'ما قدرناش نجيبوا المزيد',
              'صار خطأ من المصدر. حاول مرة ثانية.',
              onRetry: () {
                setState(() => _upMoreFailed.remove(_upTab));
                _loadMoreUpcoming(_upTab);
              },
            ),
          )
        else if (_upMoreBusy)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 8),
              child: Center(
                child: SakuraLoading.inline(
                  size: 24,
                  label: 'جارٍ تحميل المزيد…',
                ),
              ),
            ),
          )
        else if (_upEnded.contains(_upTab) && works.isNotEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text(
                'وصلت لآخر القادم المعلن',
                textAlign: TextAlign.center,
              ),
            ),
          ),
      ],
      _Load.empty => [
        SliverToBoxAdapter(
          child: _notice(
            'calendar',
            'ما فيش قادم معلن',
            'ما فيش أعمال معلنة بتاريخ إصدار في القسم هذا توا.',
          ),
        ),
      ],
      _Load.offline => [
        SliverToBoxAdapter(
          child: _notice(
            'wifi-off',
            'ما فيش اتصال',
            'يبدو إن الاتصال مقطوع. تأكد من النت وحاول مرة ثانية.',
            onRetry: () => _loadUpcoming(_upTab),
          ),
        ),
      ],
      _Load.error => [
        SliverToBoxAdapter(
          child: _notice(
            'triangle-alert',
            'ما قدرناش نجيبوا القادم',
            'صار خطأ من المصدر. حاول مرة ثانية بعد شوية.',
            onRetry: () => _loadUpcoming(_upTab),
          ),
        ),
      ],
    });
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
              SizedBox(
                width: 52,
                child: PosterImage(work.cover, decodeWidth: 120, radius: 11),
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
                  onTap: () => _toggleReminder(work),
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

  void _showToast(String text) {
    setState(() => _toast = text);
    _toastTimer?.cancel();
    _toastTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted && _toast == text) setState(() => _toast = null);
    });
  }

  /// Bell tap: schedule/cancel the real local notification. The
  /// mark flips only when the schedule actually happened.
  Future<void> _toggleReminder(Media work) async {
    final id = work.id;
    if (id == null) return;
    if (Prefs.reminderOn(id)) {
      Prefs.toggleReminder(id);
      await (widget.reminderCanceller?.call(id) ??
          SeasonReminder.instance.cancel(id));
      if (mounted) setState(() {});
      _showToast('انلغى تذكير ${work.name}');
      return;
    }
    final when = seasonReminderTime(startDate: work.startDate, now: _now);
    if (when == null) {
      _showToast('تاريخ الإصدار مش معلن بالكامل — ما نقدرش نجدولوا تذكير');
      return;
    }
    final scheduled =
        await (widget.reminderScheduler?.call(work, when) ??
            SeasonReminder.instance.schedule(
              mediaId: id,
              title: work.name,
              when: when,
            ));
    if (!mounted) return;
    if (!scheduled) {
      _showToast(
        'الإشعارات مقفلة — فعّلها من إعدادات الجهاز عشان يوصلك التذكير',
      );
      return;
    }
    Prefs.toggleReminder(id);
    setState(() {});
    _showToast('بنذكّرك يوم صدور ${work.name}');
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
