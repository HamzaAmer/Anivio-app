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
  final GlobalKey _detailKey = GlobalKey();

  void _openType(String m) {
    setState(() => _type = m);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _detailKey.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOutCubic,
          alignment: 0.05,
        );
      }
    });
  }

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
        ('≈${_hoursLabel(hoursEstimate)}', 'ساعة مشاهدة (تقدير)'),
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
          // Preview .screen: padding 18px 18px 118px.
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 118),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _head(),
              _hero(stats),
              _headlineStats(stats),
              _typeTabs(),
              _detailPanel(stats),
              _separated(stats),
            ],
          ),
        ),
      ),
    );
  }

  // Preview palette (dark values; anivioTone gives light counterparts).
  Color get _ink => anivioTone(0xFFF5F3F4);
  Color get _muted => anivioTone(0xFFA7A3AB);
  Color get _faint => anivioTone(0xFF6F6B75);
  Color get _line => anivioTone(0x14FFFFFF);
  Color get _trackC => anivioTone(0x12FFFFFF);
  static Color _typeColour(String m) => m == 'anime'
      ? const Color(0xFFE11D48)
      : (m == 'manhwa' ? const Color(0xFFA78BFA) : const Color(0xFFFB7185));
  static String _typeLabel(String m) =>
      m == 'anime' ? 'أنمي' : (m == 'manhwa' ? 'مانهوا' : 'مانغا');

  TextStyle _t(double size, FontWeight w, Color c, {double? h}) => TextStyle(
    fontFamily: AnivioType.arabicFace,
    fontSize: size,
    fontWeight: w,
    height: h,
    color: c,
  );
  TextStyle _n(double size, FontWeight w, Color c, {double? h}) => TextStyle(
    fontFamily: AnivioType.latinFace,
    fontSize: size,
    fontWeight: w,
    height: h,
    color: c,
  );

  /// Preview .topbar: plain 42px icon buttons, title 23/900 + sub.
  Widget _head() {
    Widget iconBtn(String icon, VoidCallback? onTap, String label) =>
        AnivioPressable(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          semanticLabel: label,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Center(child: AnivioIcon(icon, size: 19, color: _ink)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          iconBtn('chevron-right', widget.onBack, 'رجوع'),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الملف الشخصي',
                  style: _t(23, FontWeight.w900, _ink, h: 1.2),
                ),
                const SizedBox(height: 1),
                Text('إحصائياتك', style: _t(12.5, FontWeight.w500, _muted)),
              ],
            ),
          ),
          iconBtn('pencil', widget.onOpenAvatar, 'تعديل الملف'),
        ],
      ),
    );
  }

  /// Preview .hero: orbit 186, ring stroke 13, avatar inset 27,
  /// sakura badge, camera 36, name 29, meta+streak, total, legend.
  Widget _hero(_ProfileStats stats) {
    final total = stats.types.values.fold(0, (a, t) => a + t.works);
    int pct(String m) =>
        total == 0 ? 0 : (stats.types[m]!.works * 100 / total).round();
    final ring = <(String, int, Color)>[
      for (final m in const ['anime', 'manga', 'manhwa'])
        (_typeLabel(m), pct(m), _typeColour(m)),
    ];
    final streak = historyStore.streakDays();
    return Column(
      children: [
        const SizedBox(height: 4),
        AnivioPressable(
          onTap: widget.onOpenAvatar,
          behavior: HitTestBehavior.opaque,
          semanticLabel: 'اضغط الصورة لتغييرها',
          child: SizedBox(
            width: 186,
            height: 186,
            child: Stack(
              children: [
                Positioned.fill(
                  child: _Reveal(
                    curve: Curves.easeOutCubic,
                    builder: (t) => CustomPaint(
                      painter: _OrbitPainter(
                        progress: t,
                        segments: ring,
                        track: _trackC,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 27,
                  right: 27,
                  top: 27,
                  bottom: 27,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: anivioTone(0xFF17171C),
                      border: Border.all(color: _line),
                    ),
                    child: ClipOval(
                      child: AvatarImage(
                        index: historyStore.avatarIndex,
                        url: historyStore.avatarUrl,
                      ),
                    ),
                  ),
                ),
                PositionedDirectional(
                  top: 13,
                  start: 13,
                  child: SizedBox(
                    width: 27,
                    height: 27,
                    child: CustomPaint(painter: _SakuraPainter()),
                  ),
                ),
                Positioned(
                  left: 20,
                  bottom: 20,
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFFE11D48),
                      shape: BoxShape.circle,
                      border: Border.all(color: AnivioColour.bg, width: 3),
                    ),
                    child: Center(
                      child: AnivioIcon(
                        'camera',
                        size: 20,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _auth.signedIn ? (_name ?? 'حسابك') : 'ملفك على هذا الجهاز',
          textAlign: TextAlign.center,
          style: _t(29, FontWeight.w900, _ink, h: 1.25),
        ),
        const SizedBox(height: 3),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                _auth.signedIn
                    ? (_memberSinceYear == null
                          ? (_auth.email ?? 'مسجّل الدخول')
                          : 'عضو منذ ')
                    : 'سجّل دخولك عشان يتزامن تقدمك',
                style: _t(13.5, FontWeight.w500, _muted),
              ),
            ),
            if (_auth.signedIn && _memberSinceYear != null) ...[
              Text(
                '$_memberSinceYear',
                style: _n(13.5, FontWeight.w500, _muted),
              ),
              Text(' · ', style: _t(13.5, FontWeight.w500, _muted)),
              AnivioIcon('flame', size: 15, color: const Color(0xFFF97316)),
              const SizedBox(width: 6),
              Text('$streak', style: _n(13.5, FontWeight.w900, _ink)),
              const SizedBox(width: 6),
              Text('يوم متتالي', style: _t(13.5, FontWeight.w500, _muted)),
            ],
          ],
        ),
        AnivioPressable(
          onTap: widget.onOpenAvatar,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Text(
              'اضغط الصورة لتغييرها',
              style: _t(13, FontWeight.w700, anivioTone(0xFFFB7185)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('$total', style: _n(21, FontWeight.w900, _ink)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                'عمل في مكتبتي، موزّعة حول صورتك',
                style: _t(14, FontWeight.w700, _muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) Container(width: 1, height: 58, color: _line),
              Expanded(
                child: AnivioPressable(
                  onTap: () => _openType(const ['anime', 'manga', 'manhwa'][i]),
                  behavior: HitTestBehavior.opaque,
                  semanticLabel: ring[i].$1,
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            decoration: BoxDecoration(
                              color: ring[i].$3,
                              borderRadius: BorderRadius.circular(3.5),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            ring[i].$1,
                            style: _t(13.5, FontWeight.w700, _muted),
                          ),
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '${stats.types.values.elementAt(i).works}',
                        style: _n(23, FontWeight.w900, _ink, h: 1.2),
                      ),
                      Text(
                        '${ring[i].$2}%',
                        style: _n(11.5, FontWeight.w700, _faint),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Preview .headlineStats: hairlines top/bottom, 26px numbers.
  Widget _headlineStats(_ProfileStats stats) {
    final items = stats.stats;
    return Container(
      margin: const EdgeInsets.only(top: 18),
      padding: const EdgeInsets.only(top: 17, bottom: 15),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: _line),
          bottom: BorderSide(color: _line),
        ),
      ),
      child: Row(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) Container(width: 1, height: 52, color: _line),
            Expanded(
              child: Column(
                children: [
                  Text(
                    items[i].$1,
                    style: _n(26, FontWeight.w900, _ink, h: 1.15),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    items[i].$2,
                    textAlign: TextAlign.center,
                    style: _t(11.5, FontWeight.w700, _muted, h: 1.5),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Preview .typeTabs: dot + label, underline inset 16%, 3.5px.
  Widget _typeTabs() {
    return Container(
      margin: const EdgeInsets.only(top: 24),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Row(
        children: [
          for (final m in const ['anime', 'manga', 'manhwa'])
            Expanded(
              child: AnivioPressable(
                onTap: () => setState(() => _type = m),
                semanticLabel: _typeLabel(m),
                selected: _type == m,
                behavior: HitTestBehavior.opaque,
                child: Stack(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 11, 4, 13),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 9,
                            height: 9,
                            decoration: BoxDecoration(
                              color: _typeColour(m),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _typeLabel(m),
                            style: _t(
                              16,
                              FontWeight.w900,
                              _type == m ? _ink : _muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_type == m)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: -0.5,
                        child: FractionallySizedBox(
                          widthFactor: 0.68,
                          child: Container(
                            height: 3.5,
                            decoration: BoxDecoration(
                              color: _typeColour(m),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Preview #detailPanel diagrams exactly.
  Widget _detailPanel(_ProfileStats stats) {
    final t = stats.types[_type]!;
    final total = stats.types.values.fold(0, (a, x) => a + x.works);
    final share = total == 0 ? 0 : (t.works * 100 / total).round();
    final unit = _type == 'anime' ? 'حلقة' : 'فصل';
    final weekTotal = t.week.fold(0, (a, b) => a + b);
    final avg = t.works == 0 ? '0' : (t.units / t.works).toStringAsFixed(1);
    return Padding(
      key: _detailKey,
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'إحصائيات ${_type == 'anime'
                          ? 'الأنمي'
                          : _type == 'manga'
                          ? 'المانغا'
                          : 'المانهوا'}',
                      style: _t(19, FontWeight.w900, _ink),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _type == 'anime'
                          ? 'مشاهداتك بس، من غير ما تختلط بالقراءة'
                          : 'قراءتك بس، من غير ما تختلط بالمشاهدة',
                      style: _t(12.5, FontWeight.w500, _muted),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text(
                  '${t.works} عمل',
                  style: _t(13, FontWeight.w900, anivioTone(0xFFFB7185)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('${t.units}', style: _n(44, FontWeight.w900, _ink, h: 1)),
              const SizedBox(width: 16),
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text(
                  _type == 'anime' ? 'حلقة\nشاهدتها' : 'فصل\nقرأته',
                  style: _t(13.5, FontWeight.w700, _muted, h: 1.35),
                ),
              ),
              const Spacer(),
              Column(
                children: [
                  SizedBox(
                    width: 76,
                    height: 76,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _RingPainter(
                              share: share / 100,
                              colour: _typeColour(_type),
                              track: _trackC,
                            ),
                          ),
                        ),
                        Text('$share%', style: _n(16, FontWeight.w900, _ink)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('من مكتبتي', style: _t(10.5, FontWeight.w700, _muted)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 4),
          _chartTitle('نشاط آخر 7 أيام', '$unit / يوم'),
          _bars(stats, t),
          _chartTitle('آخر 6 شهور', '$unit / شهر'),
          SizedBox(
            height: 118,
            child: CustomPaint(
              painter: _CurvePainter(
                values: t.months,
                colour: _typeColour(_type),
                grid: _trackC,
              ),
              size: Size.infinite,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              for (final m in stats.months.reversed)
                Expanded(
                  child: Text(
                    m.$1,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: _t(11, FontWeight.w700, _muted),
                  ),
                ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 18),
            padding: const EdgeInsets.only(top: 15),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: _line)),
            ),
            child: Row(
              children: [
                _mini('${t.works}', 'عمل ${_typeLabel(_type)}'),
                Container(width: 1, height: 44, color: _line),
                _mini(avg, '$unit لكل عمل'),
                Container(width: 1, height: 44, color: _line),
                _mini('$weekTotal', '$unit هذا الأسبوع'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _mini(String v, String label) => Expanded(
    child: Column(
      children: [
        Text(v, style: _n(21, FontWeight.w900, _ink)),
        Text(
          label,
          textAlign: TextAlign.center,
          style: _t(11, FontWeight.w700, _muted),
        ),
      ],
    ),
  );

  Widget _chartTitle(String title, String unit) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 10),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(title, style: _t(14, FontWeight.w900, _ink)),
        Text(unit, style: _t(11.5, FontWeight.w700, _muted)),
      ],
    ),
  );

  /// Preview .bars: 104px, gridlines every 26, bar max 30 wide.
  Widget _bars(_ProfileStats stats, _TypeStats t) {
    final maxV = t.week.fold(0, (a, b) => b > a ? b : a);
    return Column(
      children: [
        Container(
          height: 104,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: _line)),
          ),
          child: Stack(
            children: [
              for (var i = 1; i <= 3; i++)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: i * 26.0,
                  child: Container(height: 1, color: _trackC),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < 7; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Text(
                            '${t.week[i]}',
                            style: _n(10.5, FontWeight.w900, _muted),
                          ),
                          const SizedBox(height: 4),
                          Container(
                            width: 30,
                            height: maxV == 0
                                ? 3
                                : (t.week[i] / maxV * 78).clamp(3, 78),
                            decoration: BoxDecoration(
                              color: i == 6
                                  ? _typeColour(_type)
                                  : _typeColour(_type).withValues(alpha: .45),
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(8),
                                topRight: Radius.circular(8),
                                bottomLeft: Radius.circular(3),
                                bottomRight: Radius.circular(3),
                              ),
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
        ),
        const SizedBox(height: 7),
        Row(
          children: [
            for (var i = 0; i < 7; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(
                child: Text(
                  stats.week[i].$1,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  style: _t(
                    11,
                    i == 6 ? FontWeight.w900 : FontWeight.w700,
                    i == 6 ? anivioTone(0xFFFB7185) : _muted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Separated summary rows; tapping a type opens its diagram panel.
  Widget _separated(_ProfileStats stats) {
    final total = stats.types.values.fold(0, (a, x) => a + x.works);
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'اضغط أي نوع يفتح دياغراماته فوق',
            style: _t(12.5, FontWeight.w500, _muted),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < 3; i++)
            _sepRow(stats, const ['anime', 'manga', 'manhwa'][i], total, i),
        ],
      ),
    );
  }

  Widget _sepRow(_ProfileStats stats, String m, int total, int i) {
    final t = stats.types[m]!;
    final share = total == 0 ? 0 : (t.works * 100 / total).round();
    return AnivioPressable(
      onTap: () => _openType(m),
      behavior: HitTestBehavior.opaque,
      semanticLabel: _typeLabel(m),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 2),
        decoration: BoxDecoration(
          border: i == 0 ? null : Border(top: BorderSide(color: _line)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 30,
              child: Center(
                child: AnivioIcon(
                  m == 'anime' ? 'play' : 'book-open',
                  size: 25,
                  color: _typeColour(m),
                ),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_typeLabel(m), style: _t(15.5, FontWeight.w900, _ink)),
                  Text(
                    '${t.works} عمل · $share% من المكتبة',
                    style: _t(12, FontWeight.w700, _muted),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 74,
              height: 34,
              child: CustomPaint(
                painter: _SparkPainter(
                  values: t.week.map((e) => e.toDouble()).toList(),
                  colour: _typeColour(m),
                ),
              ),
            ),
            const SizedBox(width: 13),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${t.units}',
                  style: _n(19, FontWeight.w900, _ink, h: 1.1),
                ),
                Text(
                  m == 'anime' ? 'حلقة شاهدتها' : 'فصل قرأته',
                  style: _t(10.5, FontWeight.w700, _muted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OrbitPainter extends CustomPainter {
  const _OrbitPainter({
    required this.progress,
    required this.segments,
    required this.track,
  });
  final double progress;
  final List<(String, int, Color)> segments;
  final Color track;
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 13;
    final rect = Rect.fromCircle(center: c, radius: r);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 13
      ..color = track;
    canvas.drawCircle(c, r, base);
    var start = -math.pi / 2;
    for (final s in segments) {
      final sweep = s.$2 / 100 * 2 * math.pi * progress;
      if (sweep > 0) {
        canvas.drawArc(
          rect,
          start,
          sweep,
          false,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 13
            ..strokeCap = StrokeCap.round
            ..color = s.$3,
        );
      }
      start += s.$2 / 100 * 2 * math.pi;
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter o) =>
      o.progress != progress || o.segments != segments;
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.share,
    required this.colour,
    required this.track,
  });
  final double share;
  final Color colour;
  final Color track;
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 4;
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..color = track,
    );
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi / 2,
      share * 2 * math.pi,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8
        ..strokeCap = StrokeCap.round
        ..color = colour,
    );
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.share != share || o.colour != colour;
}

class _CurvePainter extends CustomPainter {
  const _CurvePainter({
    required this.values,
    required this.colour,
    required this.grid,
  });
  final List<double> values;
  final Color colour;
  final Color grid;
  @override
  void paint(Canvas canvas, Size size) {
    for (final f in const [29 / 118, 59 / 118, 89 / 118]) {
      canvas.drawLine(
        Offset(0, size.height * f),
        Offset(size.width, size.height * f),
        Paint()..color = grid,
      );
    }
    if (values.isEmpty) return;
    final maxV = values.fold(0.0, math.max);
    final pts = <Offset>[
      for (var i = 0; i < values.length; i++)
        Offset(
          size.width * i / (values.length - 1),
          size.height -
              8 -
              (maxV == 0 ? 0 : values[i] / maxV) * (size.height - 24),
        ),
    ];
    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      line.lineTo(p.dx, p.dy);
    }
    final area = Path.from(line)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(area, Paint()..color = colour.withValues(alpha: .16));
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = colour,
    );
    for (final p in pts) {
      canvas.drawCircle(p, 4, Paint()..color = colour);
    }
  }

  @override
  bool shouldRepaint(_CurvePainter o) =>
      o.values != values || o.colour != colour;
}

class _SparkPainter extends CustomPainter {
  const _SparkPainter({required this.values, required this.colour});
  final List<double> values;
  final Color colour;
  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final maxV = values.fold(0.0, math.max);
    final path = Path();
    for (var i = 0; i < values.length; i++) {
      final x = 2 + (size.width - 4) * i / (values.length - 1);
      final y =
          size.height -
          3 -
          (maxV == 0 ? 0 : values[i] / maxV) * (size.height - 8);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = colour,
    );
  }

  @override
  bool shouldRepaint(_SparkPainter o) => o.values != values;
}

class _SakuraPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final paint = Paint()..color = const Color(0xFFFB7185);
    for (var i = 0; i < 5; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / 5;
      final p = c + Offset(math.cos(a), math.sin(a)) * size.width * .27;
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(a + math.pi / 2);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset.zero,
          width: size.width * .25,
          height: size.width * .34,
        ),
        paint,
      );
      canvas.restore();
    }
    canvas.drawCircle(
      c,
      size.width * .09,
      Paint()..color = const Color(0xFFFDE68A),
    );
  }

  @override
  bool shouldRepaint(_SakuraPainter o) => false;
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
