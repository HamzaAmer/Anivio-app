// Living environment from the approved animation previews
// (anivio-profile-animation-preview + anivio-app-animation-preview,
// Hamza «نعتمد» 2026-12-23): breathing crimson/rose/violet glows +
// sparse falling sakura petals behind every screen. One ticker
// repaints one CustomPaint in a RepaintBoundary — zero rebuilds or
// layout per frame (60/120fps). Pauses offscreen (TickerMode) and
// in background; reduced motion = static glow, no petals.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../glass/native_glass.dart' show nativeViewsHiddenN;
import 'anivio_palette.dart';

/// Living environment: breathing crimson/rose/violet glows + sparse
/// falling sakura petals (preview .glow/.petal). One ticker repaints
/// one CustomPaint in a RepaintBoundary — zero rebuilds/layout per
/// frame. Pauses offscreen (TickerMode) and in background; reduced
/// motion = static glow, no petals.
class AnivioAmbient extends StatefulWidget {
  const AnivioAmbient({super.key, this.petalCount = 9});
  final int petalCount;
  @override
  State<AnivioAmbient> createState() => AnivioAmbientState();
}

class AnivioAmbientState extends State<AnivioAmbient>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 60),
  );
  bool _foreground = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    nativeViewsHiddenN.addListener(_onGate);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  void _sync() {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final visible = TickerMode.valuesOf(context).enabled;
    // Living-background repaint over hybrid native views while
    // scrolling duplicated details content; freeze petals while
    // the native gate is held, resume at rest.
    if (!reduce && visible && _foreground && nativeViewsHiddenN.value == 0) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  void _onGate() {
    if (mounted) _sync();
  }

  @override
  void dispose() {
    nativeViewsHiddenN.removeListener(_onGate);
    WidgetsBinding.instance.removeObserver(this);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return RepaintBoundary(
      child: CustomPaint(
        painter: _AmbientPainter(
          _c,
          light: anivioLightMode,
          petals: !reduce,
          petalCount: widget.petalCount,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter(
    this.clock, {
    required this.light,
    required this.petals,
    required this.petalCount,
  }) : super(repaint: clock);
  final Animation<double> clock;
  final bool light;
  final bool petals;
  final int petalCount;

  // Deterministic petal field in preview ranges (13 petals, size
  // 7–15, sway ±18–52, opacity .28–.58, fall 13–22s, random phase).
  static final _petals = () {
    final rnd = math.Random(20261223);
    return [
      for (var i = 0; i < 13; i++)
        (
          size: 7 + rnd.nextDouble() * 8,
          x: rnd.nextDouble() * 0.96,
          sway: (18 + rnd.nextDouble() * 34) * (rnd.nextBool() ? 1 : -1),
          opacity: 0.28 + rnd.nextDouble() * 0.3,
          dur: 13 + rnd.nextDouble() * 9,
          phase: rnd.nextDouble(),
        ),
    ];
  }();

  double _breathe(double seconds, double period, {bool reverse = false}) {
    // ease-in-out alternate between 0 and 1 over [period] seconds.
    var p = (seconds / period) % 2;
    if (p > 1) p = 2 - p;
    if (reverse) p = 1 - p;
    return Curves.easeInOut.transform(p);
  }

  void _glow(
    Canvas canvas,
    Offset center,
    double radius,
    Color colour,
    double alpha,
  ) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..shader = RadialGradient(
          colors: [
            colour.withValues(alpha: alpha),
            colour.withValues(alpha: 0),
          ],
          stops: const [0, 0.65],
        ).createShader(rect),
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = clock.value * 60; // seconds
    // RTL: inline-start = right.
    // glowA 460, top -240, start -120, crimson .30 dark / .07 light
    // (the dark wash read as a pink stain on the pale background),
    // breatheA 16s.
    final a = _breathe(t, 16);
    _glow(
      canvas,
      Offset(size.width + 120 - 230 + 46 * a, -240 + 230 + 34 * a),
      230 * (1 + 0.14 * a),
      const Color(0xFFE11D48),
      (light ? 0.07 : 0.30) * (0.75 + 0.25 * a),
    );
    // glowB 380, top 34%, end -190, rose .16 dark / .05 light, breatheB 21s.
    final b = _breathe(t, 21);
    _glow(
      canvas,
      Offset(-190 + 190 - 38 * b, size.height * 0.34 + 190 - 30 * b),
      190 * (1.1 - 0.14 * b),
      const Color(0xFFFB7185),
      (light ? 0.05 : 0.16) * (1 - 0.35 * b),
    );
    // glowC 340, bottom -190, start -110, violet .12 dark / .04 light,
    // breatheA 25s rev.
    final c = _breathe(t, 25, reverse: true);
    _glow(
      canvas,
      Offset(size.width + 110 - 170 + 46 * c, size.height + 190 - 170 + 34 * c),
      170 * (1 + 0.14 * c),
      const Color(0xFFA78BFA),
      (light ? 0.04 : 0.12) * (0.75 + 0.25 * c),
    );
    if (!petals) return;
    for (final p in _petals.take(petalCount)) {
      final prog = (t / p.dur + p.phase) % 1;
      final fade = prog < 0.08
          ? prog / 0.08
          : prog > 0.92
          ? (1 - prog) / 0.08
          : 1.0;
      final swayX = prog < 0.5
          ? p.sway * (prog * 2)
          : p.sway * (1 - (prog - 0.5) * 2 * 1.6);
      final pos = Offset(
        p.x * size.width + swayX,
        -24 + prog * (size.height + 48),
      );
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(prog * 2 * math.pi);
      final rect = Rect.fromCenter(
        center: Offset.zero,
        width: p.size,
        height: p.size * 0.82,
      );
      // Petal: border-radius 90% 4px — approximated with a rotated
      // teardrop oval, rose gradient flattened to its mid tone.
      canvas.drawOval(
        rect,
        Paint()
          ..color = const Color(0xFFFB8FA5).withValues(
            // Petals stay a whisper on light, not pink confetti.
            alpha: p.opacity * fade * (light ? 0.5 : 1),
          ),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_AmbientPainter o) =>
      o.light != light || o.petals != petals || o.petalCount != petalCount;
}
