// My profile, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main), <section data-screen="myprofile">,
// rendered at 402x874. Tokens: app/lib/design/anivio_tokens.dart. Icons:
// app/lib/design/anivio_icons.dart.
//
// The reference's phone carries `glass-off`, so every surface is the flat
// fallback: #141418 with a #26262e border, and the hours card #1e1218 with a
// crimson border. The three standing rules hold: no colour gradients (the bar
// fills, the area under the line and the hours card are flat), no dark shadow
// behind any surface, no crimson glow behind a button. The reference's line
// chart carries a crimson drop-shadow on its stroke; that is a halo, so it is
// gone.
//
// The charts draw the user's real dated history and library genres; with
// no recorded activity they render honest zeroes, never sample numbers.
//
// Scope: the myprofile section only. The AI button and the bottom navigation
// are shell chrome, so they are not built here; the section keeps its own
// bottom padding.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/app_state.dart' show authGateway, lastEpisode, userTick;
import '../data/auth_gateway.dart';
import '../data/history_store.dart';
import '../data/my_list.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_design_system.dart';
import 'real_data_widgets.dart';

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _statInk => AnivioColour.ink;
Color get _track => anivioTone(0x217F7F8C);
Color get _barFill => anivioTone(0xFF9F1239);
Color get _gridLine => anivioTone(0x3D7F7F8C);
Color get _areaFill => anivioTone(0x29E11D48);
Color get _totalFill => anivioTone(0x21E11D48);
Color get _totalBorder => anivioTone(0x61FB7185);

/// Flat colours for the genre donut, in rank order.
List<Color> get _segmentColours => [
  AnivioColors.accent,
  AnivioColors.accentSoft,
  anivioTone(0xFFF59E0B),
  anivioTone(0xFF38BDF8),
  anivioTone(0xFFA78BFA),
];

class ReferenceMyProfileScreen extends StatefulWidget {
  const ReferenceMyProfileScreen({
    super.key,
    this.onBack,
    this.onOpenAvatar,
    this.auth,
  });

  /// Identity source. Null uses the real gateway; tests inject a fake.
  final AuthGateway? auth;

  /// The header's button goes back to the account screen; the screen reports it.
  final VoidCallback? onBack;

  /// The avatar card (camera badge, «اضغط الصورة لتغييرها») opens the
  /// avatar picker.
  final VoidCallback? onOpenAvatar;

  @override
  State<ReferenceMyProfileScreen> createState() =>
      _ReferenceMyProfileScreenState();
}

class _ReferenceMyProfileScreenState extends State<ReferenceMyProfileScreen> {
  final ScrollController _scroll = ScrollController();

  AuthGateway get _auth => widget.auth ?? authGateway;
  String? _name;
  int? _memberSinceYear;
  String _type = 'anime';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    myList.addListener(_rebuild);
    lastEpisode.addListener(_rebuild);
    historyStore.addListener(_rebuild);
    userTick.addListener(_loadIdentity);
    _loadIdentity();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    myList.removeListener(_rebuild);
    lastEpisode.removeListener(_rebuild);
    historyStore.removeListener(_rebuild);
    userTick.removeListener(_loadIdentity);
    super.dispose();
  }

  /// Every scroll re-checks which charts have entered the viewport.
  void _onScroll() => setState(() {});

  void _rebuild() {
    _statsCache = null;
    if (mounted) setState(() {});
  }

  Future<void> _loadIdentity() async {
    if (!_auth.signedIn) {
      if (mounted) {
        setState(() {
          _name = null;
          _memberSinceYear = null;
        });
      }
      return;
    }
    final cached = _auth.cachedDisplayName;
    if (cached != null && cached != _name && mounted) {
      setState(() => _name = cached);
    }
    try {
      final user = await _auth.currentUser();
      if (!mounted) return;
      setState(() {
        if (user?.displayName != null) _name = user!.displayName;
        _memberSinceYear = user?.createdAt?.year;
      });
      if (user?.displayName != null) return;
    } catch (_) {}
    try {
      final username = await _auth.username();
      if (mounted && _name == null) setState(() => _name = username);
    } catch (_) {}
  }

  // --- Real counters from the watched sets and library. ---
  //
  // Computed once and cached: every getter used to rescan the
  // library/history on each access (episodes-watched alone ran
  // three times per build), and scrolling rebuilds this screen on
  // every pixel for the chart reveals — so each scroll frame paid
  // several full scans. The cache is dropped only when the data
  // notifies (library / history / resume pointer), the day rolls
  // over (week/month windows), or the appearance flips (segment
  // colours). Values and formulas are exactly as before.

  _ProfileStats? _statsCache;
  String? _statsCacheKey;

  _ProfileStats get _profileStats {
    final now = DateTime.now();
    final key = '${now.year}-${now.month}-${now.day}-$anivioLightMode';
    final cached = _statsCache;
    if (cached != null && _statsCacheKey == key) return cached;
    final computed = _computeStats(now);
    _statsCache = computed;
    _statsCacheKey = key;
    return computed;
  }

  _ProfileStats _computeStats(DateTime now) {
    // One snapshot of the library (entries allocates a fresh list
    // per access) and one pass over it for every library-derived
    // counter; one pass over history events for the watched ids.
    final entries = myList.entries;
    var completed = 0;
    var inProgress = 0;
    final genreCounts = <String, int>{};
    final ids = <int>{...lastEpisode.value.keys};
    for (final e in entries) {
      if (e.status == 'completed') completed++;
      if (e.status == 'watching' || e.status == 'reading') inProgress++;
      if (!e.manga) ids.add(e.id);
      for (final g in e.genres) {
        genreCounts[genreAr(g)] = (genreCounts[genreAr(g)] ?? 0) + 1;
      }
    }
    for (final e in historyStore.events) {
      if (!e.manga) ids.add(e.mediaId);
    }
    // Distinct episodes known watched: exactly the watched sets
    // (completed/eye-marked/imported). The resume pointer never
    // counts, so a half-watched episode adds nothing here.
    var episodesWatched = 0;
    for (final id in ids) {
      episodesWatched += historyStore.seenEpisodeCount(id);
    }
    final hoursEstimate = episodesWatched * 24 / 60;

    // Last seven days, oldest first; today is the last bar.
    final dayValues = historyStore.episodesPerDay();
    final dayMax = dayValues.fold(0, (a, b) => b > a ? b : a);
    const weekdays = [
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد',
    ];
    final week = <(String, int, int, bool)>[
      for (var i = 0; i < dayValues.length; i++)
        (
          i == dayValues.length - 1
              ? 'اليوم'
              : weekdays[now
                        .subtract(Duration(days: dayValues.length - 1 - i))
                        .weekday -
                    1],
          dayValues[i],
          dayMax == 0 ? 0 : (dayValues[i] * 100 / dayMax).round(),
          i == dayValues.length - 1,
        ),
    ];

    // Last six months, oldest first: (Arabic month, estimated hours).
    const monthNames = [
      'يناير',
      'فبراير',
      'مارس',
      'أبريل',
      'مايو',
      'يونيو',
      'يوليو',
      'أغسطس',
      'سبتمبر',
      'أكتوبر',
      'نوفمبر',
      'ديسمبر',
    ];
    final monthEpisodes = historyStore.episodesPerMonth();
    final months = <(String, double)>[
      for (var i = 0; i < monthEpisodes.length; i++)
        (
          monthNames[DateTime(
                now.year,
                now.month - (monthEpisodes.length - 1 - i),
              ).month -
              1],
          monthEpisodes[i] * 24 / 60,
        ),
    ];

    // "Since tracking began" note for the dated graphs, when tracking
    // started inside the shown window — the months before it are
    // unknown, not zero viewing. Null once tracking covers 6 months.
    String? trackingNote;
    final since = historyStore.trackingSince;
    if (since != null) {
      final windowStart = DateTime(now.year, now.month - 5);
      if (since.isAfter(windowStart)) {
        trackingNote =
            'منذ بدء التتبع في أنيفيو (${since.day}/${since.month}/${since.year}) — ما قبلها غير مسجّل، مو صفر مشاهدة.';
      }
    }

    // Genre distribution across the library, top five by tag count,
    // each as a percent of all genre tags. Empty until entries carry
    // genres. Percent of ALL genre tags in the library, not
    // renormalized over the top five (that presented five genres as
    // the whole library).
    final segments = <(String, int, Color)>[];
    if (genreCounts.isNotEmpty) {
      final ranked = genreCounts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      final top = ranked.take(5).toList();
      final total = genreCounts.values.fold(0, (a, b) => a + b);
      for (var i = 0; i < top.length; i++) {
        segments.add((
          top[i].key,
          (top[i].value * 100 / total).round(),
          _segmentColours[i],
        ));
      }
    }

    // Per-medium split (anime / manga / manhwa) from the real
    // library medium + dated events; unknown-medium manga events
    // count as manga, never guessed as manhwa.
    final mediumOf = {for (final e in entries) e.id: e.medium};
    String mediumFor(HistoryEvent e) =>
        e.manga ? (mediumOf[e.mediaId] ?? 'manga') : 'anime';
    final types = <String, _TypeStats>{};
    for (final medium in const ['anime', 'manga', 'manhwa']) {
      final mine = entries.where((e) => e.medium == medium).toList();
      final dayCounts = List<int>.filled(7, 0);
      final monthCounts = List<int>.filled(6, 0);
      final units = <String>{};
      final today = DateTime(now.year, now.month, now.day);
      for (final e in historyStore.events) {
        if (mediumFor(e) != medium) continue;
        units.add('${e.mediaId}:${e.number}');
        final d = DateTime(e.at.year, e.at.month, e.at.day);
        final ago = DateTime.utc(
          today.year,
          today.month,
          today.day,
        ).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
        if (ago >= 0 && ago < 7) dayCounts[6 - ago]++;
        final mAgo =
            (now.year * 12 + now.month) - (e.at.year * 12 + e.at.month);
        if (mAgo >= 0 && mAgo < 6) monthCounts[5 - mAgo]++;
      }
      types[medium] = _TypeStats(
        works: mine.length,
        completed: mine.where((e) => e.status == 'completed').length,
        inProgress: mine
            .where((e) => e.status == 'watching' || e.status == 'reading')
            .length,
        units: medium == 'anime' ? episodesWatched : units.length,
        week: dayCounts,
        months: [for (final c in monthCounts) c.toDouble()],
      );
    }

    return _ProfileStats(
      types: types,
      stats: [
        ('≈ ${_hoursLabel(hoursEstimate)}', 'ساعة مشاهدة (تقدير)'),
        ('${historyStore.chaptersRead}', 'فصل قرأته'),
        ('$completed', 'أعمال مكتملة'),
      ],
      week: week,
      months: months,
      monthValues: [for (final m in months) m.$2],
      trackingNote: trackingNote,
      segments: segments,
      nums: [
        ('${myList.count}', 'في المكتبة', 'library'),
        // Watching + reading both count here; the label says so.
        ('$inProgress', 'قيد المتابعة', 'clapperboard'),
        ('$completed', 'مكتمل', 'badge-check'),
        ('$episodesWatched', 'حلقات شوهدت', 'play'),
      ],
      hoursEstimate: hoursEstimate,
    );
  }

  String _hoursLabel(double hours) => hours == hours.roundToDouble()
      ? '${hours.round()}'
      : hours.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final stats = _profileStats;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 122),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _head(),
              _card(stats),
              _statRow(stats),
              _sectionTitle(),
              _typeTabs(),
              _typePanel(stats),
              _donutChart(stats),
            ],
          ),
        ),
      ),
    );
  }

  /// .app-head: the back button, the title and the line under it.
  Widget _head() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Row(
        children: [
          AnivioPressable(
            onTap: widget.onBack,
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: _surface,
                shape: BoxShape.circle,
                border: Border.all(color: _surfaceBorder),
              ),
              child: Center(
                child: AnivioIcon(
                  'chevron-right',
                  size: 21,
                  color: anivioWhiteInDark,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'الملف الشخصي',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: _statInk,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Avatar inside the library distribution ring (anime/manga/
  /// manhwa), name under it — no card surface (approved preview).
  Widget _card(_ProfileStats stats) {
    final total = stats.types.values.fold(0, (a, t) => a + t.works);
    final ring = <(String, int, Color)>[
      for (final m in const ['anime', 'manga', 'manhwa'])
        (
          _typeLabel(m),
          total == 0 ? 0 : (stats.types[m]!.works * 100 / total).round(),
          _typeColour(m),
        ),
    ];
    return Column(
      children: [
        AnivioPressable(
          onTap: widget.onOpenAvatar,
          behavior: HitTestBehavior.opaque,
          semanticLabel: 'اضغط الصورة لتغييرها',
          child: SizedBox(
            width: 168,
            height: 168,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: _Reveal(
                    curve: Curves.easeOutCubic,
                    builder: (t) => CustomPaint(
                      painter: _DonutPainter(progress: t, segments: ring),
                    ),
                  ),
                ),
                Container(
                  width: 118,
                  height: 118,
                  decoration: const BoxDecoration(shape: BoxShape.circle),
                  child: ClipOval(
                    child: AvatarImage(
                      index: historyStore.avatarIndex,
                      url: historyStore.avatarUrl,
                    ),
                  ),
                ),
                PositionedDirectional(
                  bottom: 14,
                  end: 14,
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      color: AnivioColour.accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: AnivioColour.bg, width: 2.5),
                    ),
                    child: Center(
                      child: AnivioIcon(
                        'camera',
                        size: 15,
                        color: anivioTone(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 16,
          children: [
            for (final r in ring)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: r.$3,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${r.$1} ${r.$2}%',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 14, bottom: 3),
          child: Text(
            _auth.signedIn ? (_name ?? 'حسابك') : 'ملفك على هذا الجهاز',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 24,
              fontWeight: FontWeight.w900,
              height: 1.35,
              color: _statInk,
            ),
          ),
        ),
        Text(
          _auth.signedIn
              ? (_memberSinceYear == null
                    ? (_auth.email ?? 'مسجّل الدخول')
                    : 'عضو منذ $_memberSinceYear')
              : 'سجّل دخولك عشان يتزامن تقدمك',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            height: 1.26,
            color: AnivioColour.muted,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            'اضغط الصورة لتغييرها',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: AnivioColour.accent2,
            ),
          ),
        ),
      ],
    );
  }

  static String _typeLabel(String m) =>
      m == 'anime' ? 'أنمي' : (m == 'manhwa' ? 'مانهوا' : 'مانغا');
  static Color _typeColour(String m) => m == 'anime'
      ? AnivioColour.accent
      : (m == 'manhwa' ? anivioTone(0xFFA78BFA) : anivioTone(0xFFF59E0B));

  /// Big numbers in one typographic row, hairline dividers, no cards.
  Widget _statRow(_ProfileStats profile) {
    final stats = profile.stats;
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 4),
      child: Row(
        children: [
          for (var i = 0; i < stats.length; i++) ...[
            if (i > 0) Container(width: 1, height: 44, color: _surfaceBorder),
            Expanded(
              child: Column(
                children: [
                  Text(
                    stats[i].$1,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                      color: _statInk,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    stats[i].$2,
                    textAlign: TextAlign.center,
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
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle() {
    return Padding(
      padding: const EdgeInsets.only(top: 28, bottom: 6),
      child: Text(
        'إحصاءات المشاهدة',
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 20,
          fontWeight: FontWeight.w900,
          height: 1.2,
          color: _statInk,
        ),
      ),
    );
  }

  /// Underline type tabs: anime / manga / manhwa, each its own diagrams.
  Widget _typeTabs() {
    return Row(
      children: [
        for (final m in const ['anime', 'manga', 'manhwa'])
          Expanded(
            child: AnivioPressable(
              onTap: () => setState(() => _type = m),
              semanticLabel: _typeLabel(m),
              selected: _type == m,
              behavior: HitTestBehavior.opaque,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  border: Border(
                    bottom: BorderSide(
                      color: _type == m ? _typeColour(m) : _surfaceBorder,
                      width: _type == m ? 3 : 1,
                    ),
                  ),
                ),
                child: Text(
                  _typeLabel(m),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: _type == m ? _statInk : AnivioColour.muted,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _typePanel(_ProfileStats stats) {
    final t = stats.types[_type]!;
    final unit = _type == 'anime' ? 'حلقة شاهدتها' : 'فصل قرأته';
    final pct = t.works == 0 ? 0 : (t.completed * 100 / t.works).round();
    Widget row(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AnivioColour.muted,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _statInk,
            ),
          ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 18),
          child: Row(
            children: [
              SizedBox(
                width: 92,
                height: 92,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: _DonutPainter(
                          progress: 1,
                          segments: [
                            (_typeLabel(_type), pct, _typeColour(_type)),
                          ],
                        ),
                      ),
                    ),
                    Text(
                      '$pct%',
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: _statInk,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(
                  children: [
                    row('أعمال ${_typeLabel(_type)}', '${t.works}'),
                    row(unit, '${t.units}'),
                    row('قيد المتابعة', '${t.inProgress}'),
                    row('مكتمل', '${t.completed}'),
                  ],
                ),
              ),
            ],
          ),
        ),
        _weekChart(stats, t),
        _monthsChart(stats, t),
      ],
    );
  }

  /// .pf-chart: the card every chart sits in.
  Widget _chartCard({required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(top: 22),
      padding: const EdgeInsets.only(top: 18),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: _surfaceBorder)),
      ),
      child: child,
    );
  }

  /// .pf-chart-head: the title with its icon, and the total pill.
  Widget _chartHead(String title, String icon, String? total) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          AnivioIcon(icon, size: 18, color: AnivioColour.accent2),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 16,
                fontWeight: FontWeight.w900,
                height: 1.2,
                color: _statInk,
              ),
            ),
          ),
          if (total != null) ...[
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
              decoration: BoxDecoration(
                color: _totalFill,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: _totalBorder),
              ),
              child: Text(
                total,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: AnivioColour.accent2,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// .pf-bars: seven day columns, today's bar in full crimson.
  Widget _weekChart(_ProfileStats profile, _TypeStats t) {
    final dayMax = t.week.fold(0, (a, b) => b > a ? b : a);
    final week = <(String, int, int, bool)>[
      for (var i = 0; i < 7; i++)
        (
          profile.week[i].$1,
          t.week[i],
          dayMax == 0 ? 0 : (t.week[i] * 100 / dayMax).round(),
          profile.week[i].$4,
        ),
    ];
    final total = week.fold(0, (a, d) => a + d.$2);
    return _chartCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _chartHead(
            '${_type == 'anime' ? 'حلقات' : 'فصول'} آخر 7 أيام',
            'clapperboard',
            '$total ${_type == 'anime' ? 'حلقة' : 'فصل'}',
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < week.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        '${week[i].$2}',
                        style: TextStyle(
                          fontFamily: AnivioType.latinFace,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w800,
                          color: week[i].$4
                              ? AnivioColour.accent2
                              : AnivioColour.muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        constraints: const BoxConstraints(maxWidth: 26),
                        height: 104,
                        decoration: BoxDecoration(
                          color: _track,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: _Reveal(
                          curve: const Interval(
                            0,
                            0.625,
                            curve: Curves.easeOutCubic,
                          ),
                          builder: (t) => Align(
                            alignment: Alignment.bottomCenter,
                            child: FractionallySizedBox(
                              heightFactor: (week[i].$3 / 100) * t.clamp(0, 1),
                              child: Container(
                                decoration: BoxDecoration(
                                  color: week[i].$4
                                      ? _typeColour(_type)
                                      : _barFill,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        week[i].$1,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: week[i].$4 ? _statInk : AnivioColour.faint,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  /// .pf-line: the six month points from the dated record.
  Widget _monthsChart(_ProfileStats profile, _TypeStats t) {
    final months = <(String, double)>[
      for (var i = 0; i < 6; i++)
        (
          profile.months[i].$1,
          _type == 'anime' ? t.months[i] * 24 / 60 : t.months[i],
        ),
    ];
    final total = months.fold(0.0, (a, m) => a + m.$2);
    return _chartCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _chartHead(
            _type == 'anime'
                ? 'ساعات المشاهدة — آخر 6 أشهر'
                : 'فصول آخر 6 أشهر',
            'trending-up',
            _type == 'anime'
                ? '≈ ${_hoursLabel(total)} ساعة'
                : '${total.round()} فصل',
          ),
          if (profile.trackingNote != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                profile.trackingNote!,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AnivioColour.faint,
                ),
              ),
            ),
          AspectRatio(
            aspectRatio: 320 / 148,
            child: _Reveal(
              curve: const Interval(0.1875, 1, curve: Curves.easeInOutCubic),
              builder: (t) => CustomPaint(
                painter: _LineChartPainter(
                  reveal: t,
                  values: [for (final m in months) m.$2],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                // RTL row: first label sits rightmost, over the newest
                // point; the painter draws oldest→newest left→right.
                for (final m in months.reversed)
                  Expanded(
                    child: Text(
                      m.$1,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: AnivioColour.faint,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// .pf-donut-row: the donut and its legend.
  Widget _donutChart(_ProfileStats profile) {
    final segments = profile.segments;
    return _chartCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _chartHead('توزيع مكتبتك حسب النوع', 'chart-pie', null),
          if (segments.isEmpty)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Text(
                'لسا ما عندك أعمال بأنواع معروفة في مكتبتك — أضف أعمالًا وبيظهر توزيع أنواعها هنا.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13.5,
                  height: 1.8,
                  fontWeight: FontWeight.w500,
                  color: AnivioColour.muted,
                ),
              ),
            )
          else
            Row(
              children: [
                SizedBox(
                  width: 148,
                  height: 148,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: _Reveal(
                          curve: const Interval(
                            0.125,
                            1,
                            curve: Curves.easeOutCubic,
                          ),
                          builder: (t) => CustomPaint(
                            painter: _DonutPainter(
                              progress: t,
                              segments: segments,
                            ),
                          ),
                        ),
                      ),
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${segments.first.$2}%',
                              style: TextStyle(
                                fontFamily: AnivioType.latinFace,
                                fontSize: 24,
                                fontWeight: FontWeight.w800,
                                height: 1,
                                color: _statInk,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              segments.first.$1,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AnivioColour.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    children: [
                      for (var i = 0; i < segments.length; i++) ...[
                        if (i > 0) const SizedBox(height: 7),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Container(
                                width: 11,
                                height: 11,
                                decoration: BoxDecoration(
                                  color: segments[i].$3,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  segments[i].$1,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontFamily: AnivioType.arabicFace,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: _statInk,
                                  ),
                                ),
                              ),
                              Text(
                                '${segments[i].$2}%',
                                style: TextStyle(
                                  fontFamily: AnivioType.latinFace,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: _statInk,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

/// Everything the profile charts/counters draw, computed in one
/// pass and cached until the underlying data notifies.
class _ProfileStats {
  const _ProfileStats({
    required this.stats,
    required this.week,
    required this.months,
    required this.monthValues,
    required this.trackingNote,
    required this.segments,
    required this.nums,
    required this.hoursEstimate,
    required this.types,
  });

  final List<(String, String)> stats;
  final List<(String, int, int, bool)> week;
  final List<(String, double)> months;

  /// Stable list identity so the line painter's shouldRepaint can
  /// skip repaints on scroll rebuilds.
  final List<double> monthValues;
  final String? trackingNote;
  final List<(String, int, Color)> segments;
  final List<(String, String, String)> nums;
  final double hoursEstimate;
  final Map<String, _TypeStats> types;
}

class _TypeStats {
  const _TypeStats({
    required this.works,
    required this.completed,
    required this.inProgress,
    required this.units,
    required this.week,
    required this.months,
  });
  final int works, completed, inProgress, units;
  final List<int> week;
  final List<double> months;
}

/// Runs a chart's entrance the first time it scrolls into view, the way the
/// reference does, instead of all three starting when the screen builds.
class _Reveal extends StatefulWidget {
  const _Reveal({required this.curve, required this.builder});

  final Curve curve;
  final Widget Function(double t) builder;

  @override
  State<_Reveal> createState() => _RevealState();
}

class _RevealState extends State<_Reveal> {
  final GlobalKey _key = GlobalKey();
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_on || !mounted) return;
      final box = _key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final top = box.localToGlobal(Offset.zero).dy;
      final height = MediaQuery.of(context).size.height;
      if (top < height - 24) setState(() => _on = true);
    });
    return KeyedSubtree(
      key: _key,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: _on ? 1.0 : 0.0),
        duration: const Duration(milliseconds: 1600),
        curve: widget.curve,
        builder: (context, t, _) => widget.builder(t),
      ),
    );
  }
}

/// The six month points, the dashed grid and the flat fill under the line.
class _LineChartPainter extends CustomPainter {
  const _LineChartPainter({required this.reveal, required this.values});

  /// 0 draws nothing, 1 draws the whole line.
  final double reveal;

  /// Estimated hours per month, oldest first.
  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 320;
    final sy = size.height / 148;
    Offset at(double x, double y) => Offset(x * sx, y * sy);

    final grid = Paint()
      ..color = _gridLine
      ..strokeWidth = 1;
    for (final y in const [51.0, 82.0, 114.0]) {
      var x = 26.0;
      while (x < 294) {
        final end = math.min(x + 3, 294.0);
        canvas.drawLine(at(x, y), at(end, y), grid);
        x += 8;
      }
    }

    final maxValue = values.fold(0.0, (a, b) => b > a ? b : a);
    final points = <(double, double, String)>[
      for (var i = 0; i < values.length; i++)
        (
          26 + i * (268 / (values.length - 1)),
          maxValue == 0 ? 130 : 130 - (values[i] / maxValue) * 96,
          values[i] == values[i].roundToDouble()
              ? '${values[i].round()}'
              : values[i].toStringAsFixed(1),
        ),
    ];
    final line = <Offset>[for (final p in points) at(p.$1, p.$2)];
    final area = Path()..moveTo(line.first.dx, line.first.dy);
    for (final p in line.skip(1)) {
      area.lineTo(p.dx, p.dy);
    }
    area.lineTo(at(294, 130).dx, at(294, 130).dy);
    area.lineTo(at(26, 130).dx, at(26, 130).dy);
    area.close();
    canvas.drawPath(
      area,
      Paint()..color = _areaFill.withValues(alpha: 0.16 * reveal),
    );

    final stroke = Path()..moveTo(line.first.dx, line.first.dy);
    for (final p in line.skip(1)) {
      stroke.lineTo(p.dx, p.dy);
    }
    final metrics = stroke.computeMetrics().toList();
    final shown = Path();
    if (metrics.isNotEmpty) {
      final m = metrics.first;
      shown.addPath(m.extractPath(0, m.length * reveal), Offset.zero);
    }
    canvas.drawPath(
      shown,
      Paint()
        ..color = AnivioColour.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * sx.clamp(0.6, 1.4)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );

    final dot = Paint()..color = AnivioColour.accent;
    for (var i = 0; i < line.length; i++) {
      if (reveal < (i + 0.5) / line.length) break;
      canvas.drawCircle(line[i], 4.5 * sx.clamp(0.6, 1.4), dot);
    }

    for (final m in points) {
      final tp = TextPainter(
        text: TextSpan(
          text: m.$3,
          style: TextStyle(
            fontFamily: AnivioType.latinFace,
            fontSize: 11.5 * sx.clamp(0.7, 1.6),
            fontWeight: FontWeight.w800,
            color: AnivioColour.muted,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final p = at(m.$1, m.$2 - 11);
      tp.paint(canvas, Offset(p.dx - tp.width / 2, p.dy - tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _LineChartPainter old) =>
      old.reveal != reveal || old.values != values;
}

/// The donut: five segments with a hair of gap between them.
class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.progress, required this.segments});

  /// 0 draws nothing, 1 draws every segment, each one staggered.
  final double progress;

  /// (genre, percent, colour) in rank order.
  final List<(String, int, Color)> segments;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = Offset(size.width / 2, size.height / 2);
    final radius = size.width * (62 / 160);
    final stroke = size.width * (24 / 160);
    final rect = Rect.fromCircle(center: centre, radius: radius);
    // Faint full track: genres outside the top five are the remainder.
    canvas.drawCircle(
      centre,
      radius,
      Paint()
        ..color = anivioTone(0xFF26262E)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    var start = -math.pi / 2;
    const gap = 0.035;
    for (var i = 0; i < segments.length; i++) {
      final s = segments[i];
      final segT = Interval(
        i * 0.09,
        0.55 + i * 0.09,
        curve: Curves.easeOutCubic,
      ).transform(progress);
      final sweep = (2 * math.pi * s.$2 / 100 - gap) * segT;
      canvas.drawArc(
        rect,
        start + gap / 2,
        sweep,
        false,
        Paint()
          ..color = s.$3
          ..style = PaintingStyle.stroke
          ..strokeWidth = stroke
          ..strokeCap = StrokeCap.butt,
      );
      start += 2 * math.pi * s.$2 / 100;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.progress != progress || old.segments != segments;
}
