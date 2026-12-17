// "الدخول في اليوم التالي": a simulation of a returning user opening Anivio.
//
// Three stages, in the reference's order and with its timings:
//   1. stagePhone — the phone's home screen, where the Anivio icon sits.
//   2. stageSplash — the icon expands into the splash, the wordmark follows.
//   3. stageHome — the app's home screen, its sections rising in one after
//      another while the lower lists fill from skeletons.
//
// It is a preview, not a login path: it runs on a tap of the icon and starts
// again when the route is opened again.
//
// The reference's own bottom bar is not carried: his rule is that the bar is
// fixed and approved in DESIGN_BRIEF, and nothing comes from a preview's bar.
// Its colour gradients, glows and shadows are flat fills here, per his three
// standing rules.
import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_design_system.dart';
import '../design/anivio_logo.dart';

/// The reference's easing for every entry it plays.
const Cubic _ease = Cubic(0.32, 0.72, 0.24, 1);

class _Title {
  const _Title(
    this.en,
    this.image,
    this.rate,
    this.year,
    this.genre,
    this.types,
  );
  final String en;
  final String image;
  final String rate;
  final String year;
  final String genre;
  final List<String> types;
}

const _frieren = _Title(
  'Frieren',
  'assets/avatar/a16.png',
  '9.3',
  '2023',
  'خيال',
  ['anime', 'manga'],
);
const _solo = _Title(
  'Solo Leveling',
  'assets/reader/page1.jpg',
  '8.7',
  '2024',
  'أكشن',
  ['anime', 'manhwa'],
);
const _onepiece = _Title(
  'One Piece',
  'assets/avatar/a19.png',
  '9.0',
  '1999',
  'مغامرات',
  ['anime', 'manga'],
);
const _demon = _Title(
  'Demon Slayer',
  'assets/avatar/a20.png',
  '9.5',
  '2022',
  'أكشن',
  ['anime', 'manga', 'movie'],
);
const _aot = _Title(
  'Attack on Titan',
  'assets/reader/page2.jpg',
  '9.1',
  '2013',
  'دراما',
  ['anime', 'manga'],
);
const _chainsaw = _Title(
  'Chainsaw Man',
  'assets/discover/chainsaw.jpg',
  '8.6',
  '2022',
  'أكشن',
  ['anime', 'manga', 'movie'],
);
const _spy = _Title(
  'Spy x Family',
  'assets/discover/spy.jpg',
  '8.5',
  '2022',
  'كوميديا',
  ['anime', 'manga'],
);
const _jjk = _Title(
  'Jujutsu Kaisen',
  'assets/player/frame.jpg',
  '8.9',
  '2020',
  'أكشن',
  ['anime', 'manga', 'movie'],
);

// Raw transparent logo: anivioLogoBytes (design/anivio_logo.dart).

class _AppIcon {
  const _AppIcon(this.icon, this.label, this.fill, [this.ink]);
  final String icon;
  final String label;
  final Color fill;
  final Color? ink;
}

/// The phone's grid. The reference paints each tile with a gradient; they are
/// flat fills here, and Anivio's own tile is its icon.
List<_AppIcon?> get _apps => [
  _AppIcon('music', 'الموسيقى', AnivioColors.accent),
  _AppIcon('message-circle', 'الرسائل', anivioTone(0xFF16A34A)),
  _AppIcon('camera', 'الكاميرا', anivioTone(0xFF27272A)),
  _AppIcon('image', 'الصور', anivioTone(0xFFCBD5E1), AnivioColors.accent),
  _AppIcon('clock', 'الساعة', anivioTone(0xFF18181B)),
  _AppIcon('notebook-pen', 'الملاحظات', anivioTone(0xFFF59E0B), anivioTone(0xFF713F12)),
  _AppIcon('cloud-sun', 'الطقس', anivioTone(0xFF2563EB)),
  _AppIcon('map', 'الخرائط', anivioTone(0xFF22C55E)),
  _AppIcon('settings', 'الإعدادات', anivioTone(0xFF52525B)),
  _AppIcon('calendar-days', 'التقويم', anivioTone(0xFFE4E4E7), AnivioColors.accent),
  _AppIcon('mail', 'البريد', anivioTone(0xFF1D4ED8)),
  null, // Anivio itself
];

List<_AppIcon> get _dock => [
  _AppIcon('music', 'الموسيقى', AnivioColors.accent),
  _AppIcon('message-circle', 'الرسائل', anivioTone(0xFF16A34A)),
  _AppIcon('compass', 'المتصفح', anivioTone(0xFFDBEAFE), anivioTone(0xFF2563EB)),
  _AppIcon('phone', 'الهاتف', anivioTone(0xFF16A34A)),
];

class _Continue {
  const _Continue(
    this.title,
    this.where,
    this.left,
    this.at,
    this.pct,
    this.icon,
    this.msg,
  );
  final _Title title;
  final String where;
  final String left;
  final String at;
  final int pct;
  final String icon;
  final String msg;
}

const List<_Continue> _continue = [
  _Continue(
    _jjk,
    'الحلقة 12 · شاهدتها أمس',
    'باقي 9 دقائق',
    'توقفت عند 14:32 من 23:40',
    62,
    'play',
    'Jujutsu Kaisen — الحلقة 12، يرجعك لنفس الموضع عند 14:32',
  ),
  _Continue(
    _solo,
    'المانهوا · الفصل 148',
    'باقي 18 صفحة',
    'توقفت عند الصفحة 23 من 41',
    56,
    'book-open',
    'Solo Leveling — الفصل 148، يرجعك للصفحة 23',
  ),
  _Continue(
    _demon,
    'الحلقة 7 · شاهدتها أمس',
    'باقي 14 دقيقة',
    'توقفت عند 09:48 من 23:55',
    38,
    'play',
    'Demon Slayer — الحلقة 7، يرجعك لنفس الموضع عند 09:48',
  ),
];

class _Episode {
  const _Episode(this.title, this.ep, this.when, this.isNew);
  final _Title title;
  final String ep;
  final String when;
  final bool isNew;
}

const List<_Episode> _newEps = [
  _Episode(_onepiece, '1148', 'نزلت اليوم · قبل ساعتين', true),
  _Episode(_solo, '25', 'نزلت اليوم · قبل 4 ساعات', true),
  _Episode(_chainsaw, '12', 'نزلت اليوم · قبل 6 ساعات', true),
];

const List<_Episode> _latest = [
  _Episode(_jjk, '47', 'قبل 5 ساعات', false),
  _Episode(_frieren, '28', 'أمس', false),
  _Episode(_demon, '11', 'أمس', false),
];

const List<_Title> _suggest = [
  _demon,
  _aot,
  _chainsaw,
  _spy,
  _frieren,
  _onepiece,
];

const List<List<String>> _rank = [
  ['demon', '+2'],
  ['frieren', '+1'],
  ['jjk', 'جديد'],
  ['solo', '+3'],
];

_Title _byKey(String k) => switch (k) {
  'demon' => _demon,
  'frieren' => _frieren,
  'jjk' => _jjk,
  _ => _solo,
};

enum _Stage { phone, splash, home }

class ReferenceSecondDayScreen extends StatefulWidget {
  const ReferenceSecondDayScreen({super.key, this.onClose});
  final VoidCallback? onClose;

  @override
  State<ReferenceSecondDayScreen> createState() =>
      _ReferenceSecondDayScreenState();
}

class _ReferenceSecondDayScreenState extends State<ReferenceSecondDayScreen>
    with TickerProviderStateMixin {
  _Stage _stage = _Stage.phone;
  final GlobalKey _iconKey = GlobalKey();
  final List<Timer> _timers = [];

  late final AnimationController _morph = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 480),
  );
  late final AnimationController _word = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 350),
  );

  Rect? _from;
  Rect? _to;
  bool _entered = false;
  bool _filled = false;
  static const String _filter = 'all';

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _morph.dispose();
    _word.dispose();
    super.dispose();
  }

  void _later(int ms, VoidCallback fn) {
    _timers.add(
      Timer(Duration(milliseconds: ms), () {
        if (mounted) fn();
      }),
    );
  }

  /// The icon's rect, and the splash logo's rect, both in this screen's space.
  void _launch() {
    final box = context.findRenderObject() as RenderBox?;
    final iconBox = _iconKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || iconBox == null) {
      setState(() => _stage = _Stage.home);
      return;
    }
    final origin = iconBox.localToGlobal(Offset.zero, ancestor: box);
    _from = origin & iconBox.size;
    final w = box.size.width;
    final h = box.size.height;
    const target = 116.0;
    _to = Rect.fromLTWH(
      (w - target) / 2,
      (h - target - 18 - 33) / 2 - 14,
      target,
      target,
    );
    _morph.forward(from: 0);

    // The splash takes over exactly when the logo arrives, so it never jumps.
    _later(500, () {
      setState(() => _stage = _Stage.splash);
      _morph.reset();
      _word.forward(from: 0);
    });
    _later(980, () {
      setState(() {
        _stage = _Stage.home;
        _entered = true;
      });
    });
    _later(1600, () {
      setState(() => _filled = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            Positioned.fill(
              child: switch (_stage) {
                _Stage.phone => _phoneStage(),
                _Stage.splash => _splashStage(),
                _Stage.home => _homeStage(),
              },
            ),
            if (_morph.isAnimating) _morphLayer(),
          ],
        ),
      ),
    );
  }

  /// The icon growing from its place in the grid into the splash's logo.
  Widget _morphLayer() {
    final from = _from;
    final to = _to;
    if (from == null || to == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _morph,
      builder: (context, _) {
        final t = _ease.transform(_morph.value);
        final rect = Rect.lerp(from, to, t)!;
        return Positioned(
          left: rect.left,
          top: rect.top,
          width: rect.width,
          height: rect.height,
          child: IgnorePointer(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16 + (30 - 16) * t),
              child: Image.memory(anivioLogoBytes, fit: BoxFit.contain),
            ),
          ),
        );
      },
    );
  }

  // ── 1. the phone's home screen ────────────────────────────────────────────

  Widget _phoneStage() {
    return Container(
      color: AnivioColour.bg,
      padding: const EdgeInsets.fromLTRB(24, 26, 24, 18),
      child: Column(
        children: [
          const SizedBox(height: 14),
          Text(
            'مساء اليوم التالي',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s15,
              fontWeight: FontWeight.w700,
              color: anivioTone(0xD1F5F3F4),
            ),
          ),
          const SizedBox(height: 6),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Text(
              '7:42',
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: 64,
                fontWeight: FontWeight.w700,
                height: 1.08,
                color: AnivioColour.ink,
              ),
            ),
          ),
          const SizedBox(height: 30),
          Directionality(
            textDirection: TextDirection.ltr,
            child: GridView.count(
              crossAxisCount: 4,
              mainAxisSpacing: 22,
              crossAxisSpacing: 14,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 0.93,
              children: [
                for (final app in _apps)
                  app == null
                      ? GestureDetector(onTap: _launch, child: _anivioTile())
                      : _appTile(app),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < 2; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3.5),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: i == 0
                          ? anivioTone(0xFFFFFFFF)
                          : anivioTone(0x59FFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
          const Spacer(),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
              decoration: BoxDecoration(
                color: anivioTone(0x1AFFFFFF),
                border: Border.all(color: anivioTone(0x14FFFFFF)),
                borderRadius: BorderRadius.circular(AnivioRadius.sheet),
              ),
              child: Row(
                children: [
                  for (final app in _dock)
                    Expanded(
                      child: Center(
                        child: Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            color: app.fill,
                            borderRadius: BorderRadius.circular(AnivioRadius.button),
                            border: Border.all(color: anivioTone(0x1AFFFFFF)),
                          ),
                          child: Center(
                            child: AnivioIcon(
                              app.icon,
                              size: 28,
                              color: app.ink ?? anivioTone(0xFFFFFFFF),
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

  Widget _appTile(_AppIcon app) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            color: app.fill,
            borderRadius: BorderRadius.circular(AnivioRadius.button),
            border: Border.all(color: anivioTone(0x1AFFFFFF)),
          ),
          child: Center(
            child: AnivioIcon(
              app.icon,
              size: 28,
              color: app.ink ?? anivioTone(0xFFFFFFFF),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          app.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s11_5,
            fontWeight: FontWeight.w700,
            color: anivioTone(0xEBF5F3F4),
          ),
        ),
      ],
    );
  }

  Widget _anivioTile() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 60,
          height: 60,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: ClipRRect(
                  key: _iconKey,
                  borderRadius: BorderRadius.circular(AnivioRadius.button),
                  child: Image.memory(anivioLogoBytes, fit: BoxFit.contain),
                ),
              ),
              Positioned(
                top: -6,
                left: -7,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 21),
                  height: 21,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: AnivioColour.accent,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: anivioTone(0xFF0A0A0D),
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        '3',
                        style: TextStyle(
                          fontFamily: AnivioType.latinFace,
                          fontSize: AnivioType.s12,
                          fontWeight: FontWeight.w700,
                          color: anivioTone(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Anivio',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s11_5,
            fontWeight: FontWeight.w700,
            color: anivioTone(0xEBF5F3F4),
          ),
        ),
      ],
    );
  }

  // ── 2. the splash ─────────────────────────────────────────────────────────

  Widget _splashStage() {
    return GestureDetector(
      onTap: () {},
      child: Container(
        color: AnivioColour.bg,
        child: Center(
          child: Transform.translate(
            offset: const Offset(0, -14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(30),
                  child: SizedBox(
                    width: 116,
                    height: 116,
                    child: Image.memory(anivioLogoBytes, fit: BoxFit.contain),
                  ),
                ),
                const SizedBox(height: 18),
                AnimatedBuilder(
                  animation: _word,
                  builder: (context, child) {
                    final t = _ease.transform(_word.value);
                    return Opacity(
                      opacity: t.clamp(0.0, 1.0),
                      child: Transform.translate(
                        offset: Offset(0, 8 * (1 - t)),
                        child: child,
                      ),
                    );
                  },
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text.rich(
                      TextSpan(
                        style: TextStyle(
                          fontFamily: AnivioType.latinFace,
                          fontSize: 27,
                          fontWeight: FontWeight.w800,
                          color: AnivioColour.ink,
                        ),
                        children: [
                          const TextSpan(text: 'Ani'),
                          TextSpan(
                            text: 'vio',
                            style: TextStyle(color: AnivioColour.accent2),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── 3. the app's home screen ──────────────────────────────────────────────

  /// The home as it looks at that moment. Nothing in it is a control: the
  /// reference's buttons and its bar stay out of our build, so the preview is
  /// the layout only and the app's own controls are the ones that act.
  Widget _homeStage() {
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned.fill(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
              children: [
                _rise(1, _appHead()),
                _rise(2, _hero()),
                _rise(3, _chips()),
                _rise(
                  3,
                  _section(
                    icon: 'history',
                    title: 'أكمل المشاهدة',
                    action: 'الكل',
                    onAction: null,
                    child: Column(
                      children: [for (final c in _continue) _continueCard(c)],
                    ),
                  ),
                ),
                _rise(
                  4,
                  _section(
                    icon: 'sparkles',
                    title: 'جديد منذ آخر زيارة',
                    child: _filled
                        ? Column(
                            children: [for (final e in _newEps) _episodeRow(e)],
                          )
                        : _skeletons(3, 92),
                  ),
                ),
                _rise(
                  5,
                  _section(
                    icon: 'wand-sparkles',
                    title: 'لأنك شاهدت',
                    context: 'Jujutsu Kaisen',
                    action: 'المزيد',
                    onAction: null,
                    child: _filled
                        ? _posterGrid()
                        : _skeletons(6, 168, grid: true),
                  ),
                ),
                _section(
                  icon: 'clapperboard',
                  title: 'آخر الحلقات',
                  child: _filled
                      ? Column(
                          children: [for (final e in _latest) _episodeRow(e)],
                        )
                      : _skeletons(3, 92),
                ),
                _section(
                  icon: 'trending-up',
                  title: 'الأعلى هذا الأسبوع',
                  child: _filled
                      ? Column(
                          children: [
                            for (var i = 0; i < _rank.length; i++)
                              _rankRow(i, _byKey(_rank[i][0]), _rank[i][1]),
                          ],
                        )
                      : _skeletons(4, 92),
                ),
              ],
            ),
          ),
          PositionedDirectional(
            end: 18,
            bottom: 24,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: AnivioColour.accent,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: anivioTone(0xB3FB7185),
                      width: 1.5,
                    ),
                  ),
                  child: Center(
                    child: AnivioIcon(
                      'sparkles',
                      size: 25,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ),
                Positioned(
                  bottom: -8,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 2.5,
                      ),
                      decoration: BoxDecoration(
                        color: AnivioColour.accent,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(
                          'AI',
                          style: TextStyle(
                            fontFamily: AnivioType.latinFace,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: anivioTone(0xFFFFFFFF),
                          ),
                        ),
                      ),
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

  /// The reference's staggered entry: the section rises and fades in when the
  /// home arrives, each step 80ms after the one before.
  Widget _rise(int step, Widget child) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: _entered ? 1 : 0),
      duration: Duration(milliseconds: _entered ? 550 : 0),
      curve: Interval(math.min((step - 1) * 80 / 550.0, 1), 1, curve: _ease),
      builder: (context, t, child) => Opacity(
        opacity: t.clamp(0.0, 1.0),
        child: Transform.translate(
          offset: Offset(0, 16 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }

  Widget _appHead() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 4),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
              width: 46,
              height: 46,
              child: Image.memory(anivioLogoBytes, fit: BoxFit.contain),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'مساء الخير، حمزة',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 17.5,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                Text(
                  'شن بنشاهدوا الليلة؟',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s13,
                    color: AnivioColour.muted,
                  ),
                ),
              ],
            ),
          ),
          _headButton('search'),
          const SizedBox(width: 8),
          _headButton('bell', badge: '3'),
        ],
      ),
    );
  }

  Widget _headButton(String icon, {String? badge}) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: AnivioColour.panel2,
            shape: BoxShape.circle,
            border: Border.all(color: AnivioColour.line),
          ),
          child: Center(
            child: AnivioIcon(icon, size: 20, color: AnivioColour.ink),
          ),
        ),
        if (badge != null)
          Positioned(
            top: -4,
            left: -4,
            child: Container(
              constraints: const BoxConstraints(minWidth: 20),
              height: 20,
              padding: const EdgeInsets.symmetric(horizontal: 5),
              decoration: BoxDecoration(
                color: AnivioColour.accent,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AnivioColour.bg, width: 2),
              ),
              child: Center(
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    badge,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s11_5,
                      fontWeight: FontWeight.w700,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _hero() {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      height: 300,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: AnivioColour.line),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            _frieren.image,
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.56),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  anivioTone(0x0D050505),
                  anivioTone(0x8C050505),
                  anivioTone(0xF0050505),
                ],
                stops: [0.3, 0.62, 1],
              ),
            ),
          ),
          Positioned(
            top: 14,
            right: 14,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: anivioTone(0x9E050505),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: anivioTone(0x73FB7185)),
              ),
              child: Text(
                'حلقة جديدة أمس',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s12,
                  fontWeight: FontWeight.w900,
                  color: AnivioColour.accent2,
                ),
              ),
            ),
          ),
          Positioned(
            left: 18,
            right: 18,
            bottom: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    'Frieren',
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      height: 1.15,
                      color: AnivioColour.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Row(
                  children: [
                    const AnivioIcon(
                      'star',
                      size: 14,
                      color: AnivioColour.gold,
                      filled: true,
                    ),
                    const SizedBox(width: 4),
                    const _Num('9.3', size: AnivioType.s13_5),
                    const _Dot(),
                    Text('خيال', style: _meta),
                    const _Dot(),
                    const _Num('2023', size: AnivioType.s13_5),
                    const _Dot(),
                    Text('الحلقة', style: _meta),
                    const SizedBox(width: 4),
                    const _Num('28', size: AnivioType.s13_5),
                  ],
                ),
                const SizedBox(height: 15),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 26,
                        vertical: 13,
                      ),
                      decoration: BoxDecoration(
                        color: AnivioColour.accent,
                        borderRadius: BorderRadius.circular(AnivioRadius.button),
                      ),
                      child: Row(
                        children: [
                          AnivioIcon(
                            'play',
                            size: 20,
                            color: anivioTone(0xFFFFFFFF),
                            filled: true,
                          ),
                          const SizedBox(width: 9),
                          Text(
                            'شاهد الآن',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s16,
                              fontWeight: FontWeight.w900,
                              color: anivioTone(0xFFFFFFFF),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: anivioTone(0xD117171C),
                        borderRadius: BorderRadius.circular(AnivioRadius.button),
                        border: Border.all(color: anivioTone(0x2EFFFFFF)),
                      ),
                      child: Center(
                        child: AnivioIcon(
                          'plus',
                          size: 22,
                          color: anivioWhiteInDark,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static final TextStyle _meta = TextStyle(
    fontFamily: AnivioType.arabicFace,
    fontSize: AnivioType.s13_5,
    fontWeight: FontWeight.w700,
    color: anivioTone(0xD9F5F3F4),
  );

  Widget _chips() {
    const labels = ['الكل', 'أنمي', 'مانجا', 'مانهوا', 'أفلام'];
    const keys = ['all', 'anime', 'manga', 'manhwa', 'movie'];
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 2),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < labels.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: _filter == keys[i]
                    ? AnivioColour.accent
                    : AnivioColour.panel2,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: _filter == keys[i]
                      ? AnivioColour.accent
                      : AnivioColour.line,
                ),
              ),
              child: Text(
                labels[i],
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s13_5,
                  fontWeight: FontWeight.w800,
                  color: _filter == keys[i]
                      ? anivioTone(0xFFFFFFFF)
                      : AnivioColour.muted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _section({
    required String icon,
    required String title,
    String? context,
    String? action,
    VoidCallback? onAction,
    required Widget child,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 26, bottom: 14),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: const BoxDecoration(
                  color: AnivioColour.accent_soft,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: AnivioIcon(
                    icon,
                    size: 17,
                    color: AnivioColour.accent2,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s19,
                          fontWeight: FontWeight.w900,
                          color: AnivioColour.ink,
                        ),
                      ),
                    ),
                    if (context != null) ...[
                      const SizedBox(width: 8),
                      Flexible(
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            context,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AnivioType.latinFace,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                              color: AnivioColour.accent2,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Spacer(),
              if (action != null)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 6,
                  ),
                  child: Text(
                    action,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13_5,
                      fontWeight: FontWeight.w800,
                      color: AnivioColour.accent2,
                    ),
                  ),
                ),
            ],
          ),
        ),
        child,
      ],
    );
  }

  Widget _continueCard(_Continue c) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AnivioColour.panel,
        borderRadius: BorderRadius.circular(AnivioRadius.card),
        border: Border.all(color: AnivioColour.line),
      ),
      child: Stack(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(13, 13, 13, 17),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(13),
                  child: SizedBox(
                    width: 64,
                    height: 90,
                    child: Image.asset(c.title.image, fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: Text(
                          c.title.en,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AnivioType.latinFace,
                            fontSize: AnivioType.s16,
                            fontWeight: FontWeight.w900,
                            color: AnivioColour.ink,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        c.where,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s13,
                          color: AnivioColour.muted,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: c.left,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: AnivioType.s13_5,
                                fontWeight: FontWeight.w900,
                                color: AnivioColour.accent2,
                              ),
                            ),
                            TextSpan(
                              text: ' · ${c.at}',
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: AnivioType.s13_5,
                                fontWeight: FontWeight.w700,
                                color: AnivioColour.faint,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: AnivioColour.accent,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      AnivioIcon(
                        c.icon,
                        size: 16,
                        color: anivioTone(0xFFFFFFFF),
                        filled: c.icon == 'play',
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'استئناف',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s14,
                          fontWeight: FontWeight.w900,
                          color: anivioTone(0xFFFFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: 4,
              color: anivioTone(0xFF2A2A31),
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: c.pct / 100,
                child: Container(color: AnivioColour.accent),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _episodeRow(_Episode e) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: AnivioColour.panel,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: AnivioColour.line),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 50,
              height: 70,
              child: Image.asset(e.title.image, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    e.title.en,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s15,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    Text(
                      'الحلقة',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s12_5,
                        fontWeight: FontWeight.w800,
                        color: AnivioColour.ink,
                      ),
                    ),
                    const SizedBox(width: 4),
                    _Num(e.ep, size: AnivioType.s12_5, weight: FontWeight.w800),
                    if (e.isNew) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AnivioColour.accent,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'جديد',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s11,
                            fontWeight: FontWeight.w900,
                            color: anivioTone(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 6),
                    AnivioIcon(
                      'clock',
                      size: 13,
                      color: AnivioColour.faint,
                    ),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        e.when,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s12_5,
                          color: AnivioColour.muted,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(
              color: AnivioColour.accent,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: AnivioIcon(
                'play',
                size: 19,
                color: anivioTone(0xFFFFFFFF),
                filled: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _posterGrid() {
    final shown = _filter == 'all'
        ? _suggest
        : _suggest.where((t) => t.types.contains(_filter)).toList();
    return GridView.count(
      crossAxisCount: 3,
      mainAxisSpacing: 13,
      crossAxisSpacing: 13,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      childAspectRatio: 0.53,
      children: [for (final t in shown) _poster(t)],
    );
  }

  Widget _poster(_Title t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(t.image, fit: BoxFit.cover),
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: anivioTone(0xB8000000),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      children: [
                        const AnivioIcon(
                          'star',
                          size: 11,
                          color: AnivioColour.gold,
                          filled: true,
                        ),
                        const SizedBox(width: 4),
                        _Num(
                          t.rate,
                          size: AnivioType.s11_5,
                          weight: FontWeight.w800,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 9),
        Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            t.en,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: AnivioType.s14,
              fontWeight: FontWeight.w800,
              height: 1.35,
              color: AnivioColour.ink,
            ),
          ),
        ),
        Text(
          t.genre,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s12,
            color: AnivioColour.faint,
          ),
        ),
      ],
    );
  }

  Widget _rankRow(int i, _Title t, String trend) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AnivioColour.panel,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: AnivioColour.line),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Center(
              child: Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  '${i + 1}',
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 38,
                    fontWeight: FontWeight.w800,
                    height: 1,
                    foreground: Paint()
                      ..style = PaintingStyle.stroke
                      ..strokeWidth = 1.6
                      ..color = AnivioColour.accent2,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: SizedBox(
              width: 46,
              height: 64,
              child: Image.asset(t.image, fit: BoxFit.cover),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Directionality(
                  textDirection: TextDirection.ltr,
                  child: Text(
                    t.en,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s15,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.ink,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const AnivioIcon(
                      'star',
                      size: 13,
                      color: AnivioColour.gold,
                      filled: true,
                    ),
                    const SizedBox(width: 4),
                    _Num(
                      t.rate,
                      size: AnivioType.s12_5,
                      weight: FontWeight.w700,
                    ),
                    const _Dot(),
                    Text(
                      t.genre,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s12_5,
                        color: AnivioColour.muted,
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnivioIcon(
                      'trending-up',
                      size: 13,
                      color: anivioTone(0xFF4ADE80),
                    ),
                    const SizedBox(width: 3),
                    Text(
                      trend,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s12_5,
                        fontWeight: FontWeight.w800,
                        color: anivioTone(0xFF4ADE80),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The reference's skeletons keep the content's own dimensions, so nothing
  /// moves when the rows fill in. Its sweep is a gradient, so these are flat.
  Widget _skeletons(int count, double height, {bool grid = false}) {
    if (grid) {
      return GridView.count(
        crossAxisCount: 3,
        mainAxisSpacing: 13,
        crossAxisSpacing: 13,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        childAspectRatio: 0.53,
        children: [
          for (var i = 0; i < count; i++)
            Container(
              decoration: BoxDecoration(
                color: AnivioColour.panel,
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: AnivioColour.line),
              ),
            ),
        ],
      );
    }
    return Column(
      children: [
        for (var i = 0; i < count; i++)
          Container(
            height: height,
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: AnivioColour.panel,
              borderRadius: BorderRadius.circular(19),
              border: Border.all(color: AnivioColour.line),
            ),
          ),
      ],
    );
  }
}

/// A number in the reference is always Latin and always LTR, even inside the
/// Arabic line it sits in.
class _Num extends StatelessWidget {
  const _Num(this.value, {required this.size, this.weight = FontWeight.w700});
  final String value;
  final double size;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Text(
        value,
        style: TextStyle(
          fontFamily: AnivioType.latinFace,
          fontSize: size,
          fontWeight: weight,
          color: anivioTone(0xD9F5F3F4),
        ),
      ),
    );
  }
}

/// The reference's ` · ` between metadata items.
class _Dot extends StatelessWidget {
  const _Dot();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: 6),
      child: Text(
        '·',
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: AnivioType.s13_5,
          color: anivioTone(0x99F5F3F4),
        ),
      ),
    );
  }
}
