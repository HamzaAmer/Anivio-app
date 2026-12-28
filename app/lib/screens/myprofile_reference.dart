// My profile, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main), <section data-screen="myprofile">,
// rendered at 402x874. Tokens: app/lib/design/anivio_tokens.dart. Icons:
// app/lib/design/anivio_icons.dart.
//
// Animation: approved preview anivio-profile-animation-preview
// (Hamza «نعتمد» 2026-12-23) — slow breathing ambient glow + falling
// sakura petals behind everything, staggered fade-rise entrance
// (950ms, cubic-bezier(.22,1,.36,1)), orbit ring drawn segment by
// segment (1.9s, 220ms stagger), easeOutQuart count-ups, bars growing
// sequentially (950ms, 100ms stagger), 6-month curve drawing itself
// right-to-left (1.7s), type switch = 380ms calm crossfade + redraw.
// Frame-smooth by construction: one ambient ticker repainting a single
// CustomPaint inside a RepaintBoundary (no per-frame rebuild/layout),
// transforms/opacity for bars and entrances, paint-only chart progress,
// scroll listener only flips the detail-seen flag. Ambient pauses when
// the tab is hidden (TickerMode) or the app is backgrounded, and
// reduced motion (disableAnimations) renders everything settled with
// no petals.
//
// The charts draw the user's real dated history and library; with
// no recorded activity they render honest zeroes, never sample numbers.
//
// Scope: the myprofile section only. The AI button and the bottom navigation
// are shell chrome, so they are not built here; the section keeps its own
// bottom padding.
import 'dart:async';

import '../glass/native_glass.dart' show GlassCircleButton;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, LinearProgressIndicator;

import '../data/app_state.dart' show authGateway, lastEpisode, userTick;
import '../data/assistant_name.dart' show assistantName;
import '../data/auth_gateway.dart';
import '../data/history_store.dart';
import '../data/my_list.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../data/rewards.dart';
import '../design/anivio_motion.dart';
import 'real_data_widgets.dart';
import 'rewards_widgets.dart';

class ReferenceMyProfileScreen extends StatefulWidget {
  const ReferenceMyProfileScreen({
    super.key,
    this.onBack,
    this.onOpenAvatar,
    this.onEditProfile,
    this.onOpenStore,
    this.onOpenTitles,
    this.onOpenAssistantLook,
    this.auth,
  });

  /// Identity source. Null uses the real gateway; tests inject a fake.
  final AuthGateway? auth;

  /// The header's button goes back to the account screen; the screen reports it.
  final VoidCallback? onBack;

  /// The avatar card (camera badge, «اضغط الصورة لتغييرها») opens the
  /// avatar picker.
  final VoidCallback? onOpenAvatar;

  /// Header pencil: real profile editing (name/username) in account settings.
  final VoidCallback? onEditProfile;

  /// بتلات ساكورا menu rows. Store arg: null / 'companions' / 'mia'.
  final void Function(String? category)? onOpenStore;
  final VoidCallback? onOpenTitles;

  /// رفيقي row: شكل المساعد الشخصي. Null falls back to the
  /// achievements screen (onOpenTitles) until the shell wires it.
  final VoidCallback? onOpenAssistantLook;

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

  /// Detail diagrams draw the first time they scroll into view
  /// (preview IntersectionObserver threshold .12 / scroll fallback),
  /// then redraw on every type switch.
  bool _detailSeen = false;
  bool _panelSwap = false;
  int _detailGen = 0;
  Timer? _swapTimer;

  void _switchType(String m) {
    if (m == _type && !_panelSwap) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() {
        _type = m;
        _detailGen++;
      });
      return;
    }
    // Preview: panel fades/sinks 380ms, content swaps, diagrams redraw.
    setState(() => _panelSwap = true);
    _swapTimer?.cancel();
    _swapTimer = Timer(const Duration(milliseconds: 380), () {
      if (!mounted) return;
      setState(() {
        _type = m;
        _panelSwap = false;
        _detailGen++;
      });
    });
  }

  void _openType(String m) {
    _switchType(m);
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
    unawaited(RewardsRepository.instance.load());
  }

  @override
  void dispose() {
    _swapTimer?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    myList.removeListener(_rebuild);
    lastEpisode.removeListener(_rebuild);
    historyStore.removeListener(_rebuild);
    userTick.removeListener(_loadIdentity);
    super.dispose();
  }

  /// Scroll only flips the detail-seen flag once — no rebuild storm
  /// per scroll pixel (frame smoothness).
  void _onScroll() {
    if (_detailSeen) return;
    if (_scroll.hasClients && _scroll.offset > 40) {
      // Preview scroll fallback.
      setState(() => _detailSeen = true);
      return;
    }
    _checkDetailVisible();
  }

  void _checkDetailVisible() {
    if (_detailSeen || !mounted) return;
    final box = _detailKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    final height = MediaQuery.of(context).size.height;
    if (top < height * 0.88) setState(() => _detailSeen = true);
  }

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
    final ids = <int>{...lastEpisode.value.keys};
    for (final e in entries) {
      if (e.status == 'completed') completed++;
      if (!e.manga) ids.add(e.id);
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
      if (medium != 'anime') {
        for (final e in mine) {
          for (final n in historyStore.readOf(e.id)) {
            units.add('${e.id}:$n');
          }
        }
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
        color: const Color(0x00000000),
        child: SingleChildScrollView(
          controller: _scroll,
          // Preview .screen: padding 18px 18px 118px.
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 118),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Rise(delayMs: 50, child: _head()),
              _heroWithRewards(stats),
              _Rise(delayMs: 950, child: _headlineStats(stats)),
              _rewardsMenu(),
              _nearestTitleSection(),
              _Rise(delayMs: 1080, child: _typeTabs()),
              _detailPanel(stats),
              _separated(stats),
            ],
          ),
        ),
      ),
    );
  }

  /// Hero directly on the background (no card, owner rule
  /// 2026-12-23): an equipped profile background stays only as an
  /// ambient gradient wash fading into the background — no rounded
  /// bordered rectangle, and no default panel when none is equipped.
  /// The earned companion stands small at the hero's bottom-end
  /// corner, clear of the stats.
  Widget _heroWithRewards(_ProfileStats stats) {
    // companionOverride too: selecting a companion updates it
    // without re-emitting rewardsState.
    return ValueListenableBuilder<String?>(
      valueListenable: companionOverride,
      builder: (context, _, _) => ValueListenableBuilder<RewardsState?>(
        valueListenable: rewardsState,
        builder: (context, state, _) {
          final bg = rewardItemById(state?.equipped.background);
          final companion = state?.effectiveCompanion;
          // Wash alphas drop in light mode so the dark equipped
          // gradients tint the pale background instead of muddying it
          // under the dark ink.
          final washTop = anivioLightMode ? 0.20 : 0.55;
          final washMid = anivioLightMode ? 0.08 : 0.22;
          return Container(
            decoration: BoxDecoration(
              image: bg?.asset == null
                  ? null
                  : DecorationImage(
                      image: AssetImage(bg!.asset!),
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      colorFilter: ColorFilter.mode(
                        Color(0xFF050505)
                            .withValues(alpha: anivioLightMode ? 0.55 : 0.25),
                        BlendMode.darken,
                      ),
                    ),
              gradient: bg == null
                  ? null
                  : LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      stops: const [0, 0.55, 1],
                      colors: [
                        (bg.gradient?.first ?? const Color(0x00000000))
                            .withValues(
                              alpha: bg.gradient == null ? 0 : washTop,
                            ),
                        (bg.gradient?.last ?? const Color(0xFF050505))
                            .withValues(
                              alpha: bg.gradient == null ? 0.92 : washMid,
                            ),
                        const Color(0x00000000),
                      ],
                    ),
              border: Border(bottom: BorderSide(color: _line)),
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 12, 0, 18),
                  child: _hero(stats),
                ),
                if (companion?.asset != null)
                  PositionedDirectional(
                    end: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Image.asset(
                        companion!.asset!,
                        height: 88,
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// Preview profile menu: store / achievements & titles /
  /// companion / assistant motion. Titles row opens achievements
  /// (onOpenTitles); رفيقي opens شكل المساعد الشخصي when wired.
  Widget _rewardsMenu() {
    return ValueListenableBuilder<String>(
      valueListenable: assistantName,
      builder: (context, name, _) => ValueListenableBuilder<String?>(
        valueListenable: companionOverride,
        builder: (context, _, _) => ValueListenableBuilder<RewardsState?>(
          valueListenable: rewardsState,
          builder: (context, state, _) {
            if (state == null) return const SizedBox.shrink();
            final title = rewardTitleById(state.equipped.titleId);
            final companion = state.effectiveCompanion;
            final motion = rewardItemById(state.equipped.miaMotion);
            Widget row(String label, String value, VoidCallback? onTap) {
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          label,
                          style: _t(15, FontWeight.w700, _ink),
                        ),
                      ),
                      Text(value, style: _t(13.5, FontWeight.w500, _muted)),
                      const SizedBox(width: 4),
                      AnivioIcon('chevron-left', size: 16, color: _faint),
                    ],
                  ),
                ),
              );
            }

            return Container(
              margin: const EdgeInsets.only(top: 18),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: _line),
                  bottom: BorderSide(color: _line),
                ),
              ),
              child: Column(
                children: [
                  row(
                   ' متجر البتلات',
                   '${state.balance}',
                    () => widget.onOpenStore?.call(null),
                  ),
                  Container(height: 1, color: _line),
                  row(
                   ' الإنجازات والألقاب',
                    title?.name ?? '',
                    widget.onOpenTitles,
                  ),
                  Container(height: 1, color: _line),
                  row(
                   ' رفيقي',
                    companion?.name ?? name,
                    widget.onOpenAssistantLook ?? widget.onOpenTitles,
                  ),
                  Container(height: 1, color: _line),
                  row(
                   ' حركة $name',
                    motion?.name ?? 'التمايل الهادي',
                    () => widget.onOpenStore?.call('mia'),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// «أقرب لقب جاي» section (preview profile station), hairline
  /// below it instead of a card.
  Widget _nearestTitleSection() {
    return ValueListenableBuilder<RewardsState?>(
      valueListenable: rewardsState,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        final nearest = state.nearestTitle;
        return Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: _line)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('أقرب لقب جاي', style: _t(15, FontWeight.w900, _ink)),
              const SizedBox(height: 8),
              if (nearest == null)
                Text(
                 'فتحت كل الألقاب  باقي بس «ملك الموسم».',
                  style: _t(13.5, FontWeight.w500, _muted, h: 1.6),
                )
              else ...[
                Text(
                 '«${nearest.name}» — ${nearest.requirement} (واصل ${state.titleProgress(nearest)} من ${nearest.goal})',
                  style: _t(13.5, FontWeight.w500, _muted, h: 1.6),
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: state.titleProgress(nearest) / nearest.goal,
                    minHeight: 6,
                    backgroundColor: rewardPanel2,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      titleTierColour(nearest.tier),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      },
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
  Widget _heroChip(
    String label, {
    String? icon,
    Color iconColour = const Color(0xFFF97316),
  }) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
    decoration: BoxDecoration(
      color: rewardPanel2,
      borderRadius: BorderRadius.circular(999),
      border: Border.all(color: rewardLine),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          AnivioIcon(icon, size: 15, color: iconColour),
          const SizedBox(width: 6),
        ],
        Text(label, style: _t(12.5, FontWeight.w700, _ink)),
      ],
    ),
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
        GlassCircleButton(
          onTap: onTap,
          symbol: AnivioSfSymbols.names[icon] ?? icon,
          label: label,
          size: 42,
          fallback: AnivioPressable(
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            semanticLabel: label,
            child: SizedBox(
              width: 42,
              height: 42,
              child: Center(child: AnivioIcon(icon, size: 19, color: _ink)),
            ),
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
          iconBtn(
           'pencil',
            widget.onEditProfile ?? widget.onOpenAvatar,
           'تعديل الملف',
          ),
        ],
      ),
    );
  }

  /// Preview .hero: orbit 186, ring stroke 13, avatar inset 27,
  /// sakura badge, camera 36, name 29, meta+streak, total, legend.
  Widget _hero(_ProfileStats stats) {
    final total = stats.types.values.fold(0, (a, t) => a + t.works);
    final ring = <(String, double, Color)>[
      for (final m in const ['anime', 'manga', 'manhwa'])
        (
          _typeLabel(m),
          total == 0 ? 0.0 : stats.types[m]!.works * 100 / total,
          _typeColour(m),
        ),
    ];
    final streak = historyStore.streakDays();
    return Column(
      children: [
        const SizedBox(height: 4),
        _Rise(
          delayMs: 180,
          child: AnivioPressable(
            onTap: widget.onOpenAvatar,
            behavior: HitTestBehavior.opaque,
            semanticLabel: 'اضغط الصورة لتغييرها',
            child: SizedBox(
              width: 186,
              height: 186,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _OrbitDraw(segments: ring, track: _trackC),
                  ),
                  Positioned(
                    left: 27,
                    right: 27,
                    top: 27,
                    bottom: 27,
                    child: ValueListenableBuilder<RewardsState?>(
                      valueListenable: rewardsState,
                      builder: (context, state, _) => Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: anivioTone(0xFF17171C),
                          border: Border.all(
                            color: state?.equipped.frameColour ?? _line,
                            width: state?.equipped.frameColour == null ? 1 : 3,
                          ),
                        ),
                        child: const ClipOval(child: CurrentAvatar()),
                      ),
                    ),
                  ),
                  ValueListenableBuilder<RewardsState?>(
                    valueListenable: rewardsState,
                    builder: (context, state, _) {
                      final f = rewardItemById(state?.equipped.frame);
                      if (f?.asset == null) return const SizedBox.shrink();
                      return Positioned(
                        left: 13,
                        right: 13,
                        top: 13,
                        bottom: 13,
                        child: IgnorePointer(
                          child: Image.asset(f!.asset!, fit: BoxFit.contain),
                        ),
                      );
                    },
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
                        border: Border.all(
                          color: const Color(0x00000000),
                          width: 3,
                        ),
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
        ),
        const SizedBox(height: 14),
        _Rise(
          delayMs: 380,
          child: ValueListenableBuilder<RewardsState?>(
            valueListenable: rewardsState,
            builder: (context, state, _) => Text(
              _auth.signedIn ? (_name ?? 'حسابك') : 'ملفك على هذا الجهاز',
              textAlign: TextAlign.center,
              style: _t(
                29,
                FontWeight.w900,
                state?.equipped.nameColour ?? _ink,
                h: 1.25,
              ),
            ),
          ),
        ),
        // Preview chips: title + streak + petals.
        ValueListenableBuilder<RewardsState?>(
          valueListenable: rewardsState,
          builder: (context, state, _) {
            if (state == null) return const SizedBox.shrink();
            final title = rewardTitleById(state.equipped.titleId);
            return Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (title != null) TitleBadge(title),
                  _heroChip(
                   '${state.streakDays} أيام',
                    icon: 'flame',
                    iconColour: state.streakLit
                        ? const Color(0xFFF97316)
                        : AnivioColour.faint,
                  ),
                  _heroChip(' ${state.balance}'),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 10),
        _Rise(
          delayMs: 500,
          child: Row(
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
              if (_auth.signedIn && _memberSinceYear != null)
                Text(
                 '$_memberSinceYear',
                  style: _n(13.5, FontWeight.w500, _muted),
                ),
              Text(' · ', style: _t(13.5, FontWeight.w500, _muted)),
              ValueListenableBuilder<RewardsState?>(
                valueListenable: rewardsState,
                builder: (context, state, _) => AnivioIcon(
                 'flame',
                  size: 15,
                  color: (state?.streakLit ?? streak > 0)
                      ? const Color(0xFFF97316)
                      : AnivioColour.faint,
                ),
              ),
              const SizedBox(width: 6),
              Text('$streak', style: _n(13.5, FontWeight.w900, _ink)),
              const SizedBox(width: 6),
              Text('يوم متتالي', style: _t(13.5, FontWeight.w500, _muted)),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _Rise(
          delayMs: 700,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _CountUp(
                value: total.toDouble(),
                durationMs: 1500,
                delayMs: 650,
                style: _n(21, FontWeight.w900, _ink),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                 'عمل في مكتبتي، موزّعة حول صورتك',
                  style: _t(14, FontWeight.w700, _muted),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _Rise(
          delayMs: 820,
          child: Row(
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) Container(width: 1, height: 58, color: _line),
                Expanded(
                  child: AnivioPressable(
                    onTap: () =>
                        _openType(const ['anime', 'manga', 'manhwa'][i]),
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
                         '${ring[i].$2.round()}%',
                          style: _n(11.5, FontWeight.w700, _faint),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Preview .headlineStats: hairlines top/bottom, 26px numbers.
  Widget _headlineStats(_ProfileStats stats) {
    final items = stats.stats;
    // Preview count-ups: hours 1700ms@900, chapters 1500@1000,
    // completed 1300@1100, easeOutQuart.
    final counters = <Widget>[
      _CountUp(
        value: stats.hoursEstimate,
        durationMs: 1700,
        delayMs: 900,
        decimals: stats.hoursEstimate == stats.hoursEstimate.roundToDouble()
            ? 0
            : 1,
        prefix: '≈',
        style: _n(26, FontWeight.w900, _ink, h: 1.15),
      ),
      _CountUp(
        value: historyStore.chaptersRead.toDouble(),
        durationMs: 1500,
        delayMs: 1000,
        style: _n(26, FontWeight.w900, _ink, h: 1.15),
      ),
      _CountUp(
        value: double.parse(items[2].$1),
        durationMs: 1300,
        delayMs: 1100,
        style: _n(26, FontWeight.w900, _ink, h: 1.15),
      ),
    ];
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
                  counters[i],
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
                onTap: () => _switchType(m),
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
                          AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 400),
                            style: _t(
                              16,
                              FontWeight.w900,
                              _type == m ? _ink : _muted,
                            ),
                            child: Text(_typeLabel(m)),
                          ),
                        ],
                      ),
                    ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: -0.5,
                      child: FractionallySizedBox(
                        widthFactor: 0.68,
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(end: _type == m ? 1.0 : 0.0),
                          duration: const Duration(milliseconds: 550),
                          curve: _ease,
                          builder: (context, t, child) => Opacity(
                            opacity: t,
                            child: Transform.scale(
                              scaleX: 0.3 + 0.7 * t,
                              child: child,
                            ),
                          ),
                          child: Container(
                            height: 3.5,
                            decoration: BoxDecoration(
                              color: _typeColour(m),
                              borderRadius: BorderRadius.circular(99),
                            ),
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
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkDetailVisible());
    final active = _detailSeen && !_panelSwap;
    return AnimatedOpacity(
      opacity: _panelSwap ? 0 : 1,
      duration: const Duration(milliseconds: 380),
      curve: Curves.ease,
      child: AnimatedSlide(
        offset: _panelSwap ? const Offset(0, 0.02) : Offset.zero,
        duration: const Duration(milliseconds: 380),
        curve: _ease,
        child: Padding(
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
                  _CountUp(
                    key: ValueKey('big-$_detailGen-$_type'),
                    value: active ? t.units.toDouble() : 0,
                    durationMs: 1600,
                    style: _n(44, FontWeight.w900, _ink, h: 1),
                  ),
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
                              child: TweenAnimationBuilder<double>(
                                key: ValueKey('ring-$_detailGen-$_type'),
                                tween: Tween(
                                  begin: 0,
                                  end: active ? share / 100 : 0.0,
                                ),
                                duration: const Duration(milliseconds: 1500),
                                curve: _ease,
                                builder: (context, v, _) => CustomPaint(
                                  painter: _RingPainter(
                                    share: v,
                                    colour: _typeColour(_type),
                                    track: _trackC,
                                  ),
                                ),
                              ),
                            ),
                            _CountUp(
                              key: ValueKey('pct-$_detailGen-$_type'),
                              value: active ? share.toDouble() : 0,
                              durationMs: 1400,
                              suffix: '%',
                              style: _n(16, FontWeight.w900, _ink),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                       'من مكتبتي',
                        style: _t(10.5, FontWeight.w700, _muted),
                      ),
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
                child: TweenAnimationBuilder<double>(
                  key: ValueKey('curve-$_detailGen-$_type'),
                  tween: Tween(begin: 0, end: active ? 1.0 : 0.0),
                  duration: const Duration(milliseconds: 1700),
                  curve: const Cubic(0.4, 0, 0.2, 1),
                  builder: (context, v, _) => CustomPaint(
                    painter: _CurvePainter(
                      values: t.months,
                      colour: _typeColour(_type),
                      grid: _trackC,
                      bg: AnivioColour.bg,
                      progress: v,
                    ),
                    size: Size.infinite,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  for (final m in stats.months)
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
        ),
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
    final active = _detailSeen && !_panelSwap;
    final light = _type == 'anime'
        ? const Color(0xFFFB7185)
        : _type == 'manga'
        ? const Color(0xFFFDA4AF)
        : const Color(0xFFC4B5FD);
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
                          TweenAnimationBuilder<double>(
                            key: ValueKey('barv-$_detailGen-$_type-$i'),
                            tween: Tween(begin: 0, end: active ? 1.0 : 0.0),
                            duration: Duration(milliseconds: 500 + i * 100),
                            curve: Curves.ease,
                            builder: (context, v, child) =>
                                Opacity(opacity: v, child: child),
                            child: Text(
                             '${t.week[i]}',
                              style: _n(10.5, FontWeight.w900, _muted),
                            ),
                          ),
                          const SizedBox(height: 4),
                          TweenAnimationBuilder<double>(
                            key: ValueKey('bar-$_detailGen-$_type-$i'),
                            tween: Tween(begin: 0, end: active ? 1.0 : 0.0),
                            duration: Duration(milliseconds: 950 + i * 100),
                            curve: _ease,
                            builder: (context, v, child) => Transform.scale(
                              scaleY: v.clamp(0.001, 1),
                              alignment: Alignment.bottomCenter,
                              child: child,
                            ),
                            child: Container(
                              width: 30,
                              height: maxV == 0
                                  ? 3
                                  : (t.week[i] / maxV * 78).clamp(3, 78),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [_typeColour(_type), light],
                                ),
                                borderRadius: const BorderRadius.only(
                                  topLeft: Radius.circular(8),
                                  topRight: Radius.circular(8),
                                  bottomLeft: Radius.circular(3),
                                  bottomRight: Radius.circular(3),
                                ),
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
           'اضغط أي نوع يفتح إحصائياته فوق',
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

  /// One 0..1 draw progress per segment (preview stagger).
  final List<double> progress;
  final List<(String, double, Color)> segments;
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
    for (var i = 0; i < segments.length; i++) {
      final s = segments[i];
      // Preview gap: 9px of arc between segments.
      final full = s.$2 / 100 * 2 * math.pi;
      final sweep = math.max(0.0, full - 9 / r) * progress[i];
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
      start += full;
    }
  }

  @override
  bool shouldRepaint(_OrbitPainter o) => true;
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
    required this.bg,
    required this.progress,
  });
  final List<double> values;
  final Color colour;
  final Color grid;
  final Color bg;

  /// 0..1 self-draw progress, oldest (right) to newest (left).
  final double progress;
  @override
  void paint(Canvas canvas, Size size) {
    for (final f in const [29 / 118, 59 / 118, 89 / 118]) {
      canvas.drawLine(
        Offset(0, size.height * f),
        Offset(size.width, size.height * f),
        Paint()..color = grid,
      );
    }
    if (values.length < 2) return;
    final maxV = values.fold(0.0, math.max) * 1.12;
    const pad = 14.0;
    final pts = <Offset>[
      for (var i = 0; i < values.length; i++)
        Offset(
          size.width - pad - (size.width - 2 * pad) * i / (values.length - 1),
          size.height -
              10 -
              (maxV == 0 ? 0 : values[i] / maxV) * (size.height - 34),
        ),
    ];
    // Catmull-Rom smoothing, preview smoothPath (/6 control points).
    final line = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final p0 = pts[math.max(0, i - 1)];
      final p1 = pts[i];
      final p2 = pts[i + 1];
      final p3 = pts[math.min(pts.length - 1, i + 2)];
      line.cubicTo(
        p1.dx + (p2.dx - p0.dx) / 6,
        p1.dy + (p2.dy - p0.dy) / 6,
        p2.dx - (p3.dx - p1.dx) / 6,
        p2.dy - (p3.dy - p1.dy) / 6,
        p2.dx,
        p2.dy,
      );
    }
    // Area melts in under the line: opacity .16, 1.1s after .45s —
    // mapped onto draw progress so it tracks the same clock.
    final areaT = ((progress * 1700 - 450) / 1100).clamp(0.0, 1.0);
    if (areaT > 0) {
      final area = Path.from(line)
        ..lineTo(pts.last.dx, size.height)
        ..lineTo(pts.first.dx, size.height)
        ..close();
      canvas.drawPath(
        area,
        Paint()..color = colour.withValues(alpha: .16 * areaT),
      );
    }
    // Self-draw via path metrics (paint-only, no layout).
    final metric = line.computeMetrics().first;
    final drawn = metric.extractPath(0, metric.length * progress);
    canvas.drawPath(
      drawn,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = colour,
    );
    // Points pop in sequence: 250ms + i*230ms, .45s fade.
    for (var i = 0; i < pts.length; i++) {
      final t = ((progress * 1700 - 250 - i * 230) / 450).clamp(0.0, 1.0);
      if (t <= 0) continue;
      final r = i == pts.length - 1 ? 5.0 : 3.4;
      canvas.drawCircle(
        pts[i],
        r,
        Paint()..color = colour.withValues(alpha: t),
      );
      canvas.drawCircle(
        pts[i],
        r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = bg.withValues(alpha: t),
      );
    }
  }

  @override
  bool shouldRepaint(_CurvePainter o) =>
      o.values != values || o.colour != colour || o.progress != progress;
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
    required this.hoursEstimate,
    required this.types,
  });

  final List<(String, String)> stats;
  final List<(String, int, int, bool)> week;
  final List<(String, double)> months;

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

/// Preview easing cubic-bezier(.22,1,.36,1).
const _ease = Cubic(0.22, 1, 0.36, 1);

/// Staggered entrance: fade + 16px rise, 950ms, no enlargement/pulse.
/// Transform/opacity only — compositor work, no layout per frame.
class _Rise extends StatelessWidget {
  const _Rise({required this.delayMs, required this.child});
  final int delayMs;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 950 + delayMs),
      curve: Interval(delayMs / (950 + delayMs), 1, curve: _ease),
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// easeOutQuart count-up (preview countUp): fast start, long gentle
/// landing. Rebuilds only its own Text.
class _CountUp extends StatelessWidget {
  const _CountUp({
    super.key,
    required this.value,
    required this.durationMs,
    this.delayMs = 0,
    this.decimals = 0,
    this.prefix = '',
    this.suffix = '',
    required this.style,
  });
  final double value;
  final int durationMs;
  final int delayMs;
  final int decimals;
  final String prefix;
  final String suffix;
  final TextStyle style;
  String _fmt(double v) =>
     '$prefix${decimals > 0 ? v.toStringAsFixed(decimals) : v.round()}$suffix';
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context) || value == 0) {
      return Text(_fmt(value), style: style);
    }
    final total = durationMs + delayMs;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      curve: Interval(
        delayMs / total,
        1,
        curve: const Cubic(0.165, 0.84, 0.44, 1), // easeOutQuart
      ),
      builder: (context, t, _) => Text(_fmt(value * t), style: style),
    );
  }
}

/// Orbit ring drawn segment by segment: 1.9s each, 250ms + i*220ms.
class _OrbitDraw extends StatelessWidget {
  const _OrbitDraw({required this.segments, required this.track});
  final List<(String, double, Color)> segments;
  final Color track;
  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return CustomPaint(
        painter: _OrbitPainter(
          progress: const [1, 1, 1],
          segments: segments,
          track: track,
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 250 + 2 * 220 + 1900),
      builder: (context, t, _) {
        final ms = t * (250 + 2 * 220 + 1900);
        return CustomPaint(
          painter: _OrbitPainter(
            progress: [
              for (var i = 0; i < 3; i++)
                _ease.transform(((ms - 250 - i * 220) / 1900).clamp(0, 1)),
            ],
            segments: segments,
            track: track,
          ),
        );
      },
    );
  }
}
