// Sakura pull-to-refresh, approved preview
// (anivio-sakura-refresh-smooth-preview.html, approved 2026-12-17):
// pull down on the chapters/episodes list and a sakura flower grows
// and turns as the refresh mark — no dashed circle, no arrow — with
// petals falling while the fresh list loads, then a «تم التحديث»
// toast. One CustomPainter for the petals (≤26, transform-only) and
// one for the flower, so the fall stays smooth on device.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'anivio_tokens.dart';

/// Wraps a vertical scrollable. Pulling past the top (only while
/// [enabled]) arms the refresh; releasing past the threshold calls
/// [onRefresh], which must return true when fresh data landed.
class SakuraRefresh extends StatefulWidget {
  const SakuraRefresh({
    super.key,
    required this.child,
    required this.onRefresh,
    this.enabled = true,
    this.topInset = 0,
  });

  final Widget child;
  final Future<bool> Function() onRefresh;
  final bool enabled;

  /// Extra space above the flower (safe area / app bar height).
  final double topInset;

  @override
  State<SakuraRefresh> createState() => _SakuraRefreshState();
}

class _SakuraRefreshState extends State<SakuraRefresh>
    with TickerProviderStateMixin {
  static const _threshold = 72.0;

  double _pull = 0;
  bool _dragging = false;
  bool _refreshing = false;
  bool _toast = false;
  bool _toastOk = true;

  /// Drives the flower spin (200°/s, as approved) and petal fall.
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  /// Retract / toast timing after a pull ends.
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void dispose() {
    _spin.dispose();
    _settle.dispose();
    super.dispose();
  }

  double get _progress => (_pull / _threshold).clamp(0.0, 1.0);

  bool _onNotification(ScrollNotification n) {
    if (!widget.enabled || _refreshing) return false;
    if (n.metrics.axis != Axis.vertical) return false;
    // Release is the first notification without drag details after
    // a drag: by ScrollEnd the bounce has already eaten the pull.
    final dragDetails = switch (n) {
      ScrollUpdateNotification u => u.dragDetails,
      OverscrollNotification o => o.dragDetails,
      _ => null,
    };
    if (dragDetails != null) {
      _dragging = true;
    } else if (_dragging && n is! ScrollStartNotification) {
      _dragging = false;
      if (_pull >= _threshold) {
        _startRefresh();
        return false;
      } else if (_pull > 0) {
        _retract();
      }
    }
    if (n is OverscrollNotification && n.dragDetails != null) {
      // Clamping physics (Android): overscroll is negative when
      // pulling down past the top edge.
      if (n.overscroll < 0) {
        setState(() => _pull = (_pull - n.overscroll * 0.55).clamp(0, 140));
      } else if (_pull > 0) {
        setState(() => _pull = (_pull - n.overscroll).clamp(0, 140));
      }
    } else if (n is ScrollUpdateNotification) {
      // Bouncing physics (iOS): pixels go below the top extent.
      final over = n.metrics.minScrollExtent - n.metrics.pixels;
      if (n.dragDetails != null && (over > 0 || _pull > 0)) {
        setState(() => _pull = (over * 0.8).clamp(0, 140));
      }
    }
    return false;
  }

  Future<void> _startRefresh() async {
    setState(() {
      _refreshing = true;
      _pull = _threshold;
    });
    _spin.repeat();
    var ok = false;
    try {
      ok = await widget.onRefresh();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    _spin.stop();
    setState(() {
      _refreshing = false;
      _toast = true;
      _toastOk = ok;
    });
    _retract();
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    if (mounted) setState(() => _toast = false);
  }

  void _retract() {
    final from = _pull;
    _settle
      ..reset()
      ..forward();
    void tick() {
      if (!mounted) return;
      setState(
        () => _pull = from * (1 - Curves.easeOut.transform(_settle.value)),
      );
      if (_settle.isCompleted) _settle.removeListener(tick);
    }

    _settle.addListener(tick);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final showPetals = !reduceMotion && (_refreshing || _progress >= 0.85);
    return NotificationListener<ScrollNotification>(
      onNotification: _onNotification,
      child: Stack(
        children: [
          widget.child,
          if (showPetals)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _spin,
                  builder: (_, _) =>
                      CustomPaint(painter: _PetalsPainter(_spin.value)),
                ),
              ),
            ),
          if (_pull > 2 || _refreshing)
            Positioned(
              top: widget.topInset + 6 + _pull * 0.55,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedBuilder(
                      animation: _spin,
                      builder: (_, _) {
                        final turn = _refreshing
                            ? _spin.value
                            : _progress * 0.5;
                        final scale =
                            0.55 +
                            0.45 * Curves.easeOutBack.transform(_progress);
                        return Transform.rotate(
                          angle: turn * 2 * math.pi,
                          child: Transform.scale(
                            scale: scale,
                            child: const CustomPaint(
                              size: Size(76, 76),
                              painter: _SakuraPainter(),
                            ),
                          ),
                        );
                      },
                    ),
                    if (!_refreshing)
                      Text(
                        _progress >= 1 ? 'اترك للتحديث' : 'اسحب للتحديث',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s12,
                          fontWeight: FontWeight.w700,
                          color: AnivioColour.faint,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Positioned(
            bottom: 108,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: AnimatedOpacity(
                  opacity: _toast ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AnivioColour.panel,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: AnivioColour.accent.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      _toastOk
                          ? 'تم التحديث'
                          : 'تعذّر التحديث — جرّب مرة ثانية',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s13,
                        fontWeight: FontWeight.w800,
                        color: AnivioColour.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The flower itself: five gradient petals, the top one solid
/// crimson with a white dot so the spin reads despite the symmetry,
/// gold stamens, crimson heart. No ring, no arrow (approved).
class _SakuraPainter extends CustomPainter {
  const _SakuraPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    // Soft crimson glow behind the flower.
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            AnivioColour.accent.withValues(alpha: 0.32),
            AnivioColour.accent.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );

    Path petal() {
      // Preview petal, scaled from its 100×100 viewBox: notched tip.
      final s = size.width / 100;
      return Path()
        ..moveTo(50 * s, 50 * s)
        ..cubicTo(38 * s, 34 * s, 40 * s, 14 * s, 46 * s, 6 * s)
        ..lineTo(50 * s, 12 * s)
        ..lineTo(54 * s, 6 * s)
        ..cubicTo(60 * s, 14 * s, 62 * s, 34 * s, 50 * s, 50 * s)
        ..close();
    }

    final gradient = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0, -0.24),
        radius: 0.65,
        colors: [Color(0xFFFFE4E6), Color(0xFFFDA4AF), Color(0xFFE11D48)],
        stops: [0, 0.55, 1],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    for (var i = 0; i < 5; i++) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(i * 72 * math.pi / 180);
      canvas.translate(-c.dx, -c.dy);
      canvas.drawPath(
        petal(),
        i == 0 ? (Paint()..color = AnivioColour.accent) : gradient,
      );
      if (i == 0) {
        canvas.drawCircle(
          Offset(c.dx, size.height * 0.09),
          size.width * 0.04,
          Paint()..color = const Color(0xFFFFF1F2),
        );
      }
      canvas.restore();
    }

    final stamen = Paint()
      ..color = const Color(0xFFFBBF24)
      ..strokeWidth = size.width * 0.024
      ..strokeCap = StrokeCap.round;
    final s = size.width / 100;
    for (final (x, y) in [(50, 40), (59, 45), (41, 45), (56, 57), (44, 57)]) {
      canvas.drawLine(c, Offset(x * s, y * s), stamen);
    }
    canvas.drawCircle(
      c,
      size.width * 0.045,
      Paint()..color = AnivioColour.accent,
    );
  }

  @override
  bool shouldRepaint(_SakuraPainter old) => false;
}

/// Falling petals on one canvas: a fixed pool, each petal a
/// precomputed path placed by transform only — no shadows, no
/// per-frame path building.
class _PetalsPainter extends CustomPainter {
  const _PetalsPainter(this.t);
  final double t;

  static const _count = 26;
  static final Path _petal = Path()
    ..moveTo(0, -9)
    ..cubicTo(7, -6, 8, 3, 0, 10)
    ..cubicTo(-8, 3, -7, -6, 0, -9)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < _count; i++) {
      // Deterministic per-petal seeds (golden-ratio scatter).
      final seed = (i * 0.6180339887) % 1.0;
      final seed2 = (i * 0.7548776662) % 1.0;
      final fall = (t * 0.62 + seed) % 1.0;
      final x = seed2 * size.width + math.sin((fall * 4 + seed * 6.28)) * 26;
      final y = -24 + fall * (size.height * 0.72);
      final scale = 0.7 + seed * 0.9;
      final alpha =
          (fall < 0.08
                  ? fall / 0.08
                  : fall > 0.8
                  ? (1 - fall) / 0.2
                  : 1.0)
              .clamp(0.0, 1.0);
      paint.color = Color.lerp(
        const Color(0xFFFDA4AF),
        AnivioColour.accent,
        seed2,
      )!.withValues(alpha: 0.75 * alpha);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(seed * 6.28 + fall * 5.2);
      // Fake 3D flip: squash horizontally as the petal tumbles.
      canvas.scale(
        scale * (0.35 + 0.65 * math.cos(fall * 9 + seed * 6.28).abs()),
        scale,
      );
      canvas.drawPath(_petal, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PetalsPainter old) => old.t != t;
}
