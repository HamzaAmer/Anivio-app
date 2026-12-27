// Sakura loading, the one loading mark for the whole app: the same
// flower as the approved pull-to-refresh (sakura_refresh.dart) turning
// at the approved 200°/s with petals falling around it. Every spinner,
// shim and skeleton block in the app is this widget now — block-sized
// for a loading screen/section, inline for a button or a footer line.
//
// Reduced motion (MediaQuery.disableAnimations): the flower stands
// still and no petals fall; the label still says what is loading.
// Determinate progress (download %, reading progress, countdowns)
// keeps its progress bar — this widget is for indeterminate waits.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'anivio_palette.dart' show anivioLightMode;
import 'anivio_tokens.dart';

/// Indeterminate loading: rotating sakura + falling petals, with an
/// optional [label] under the flower.
///
/// The default footprint leaves room around the flower for the petals.
/// In a stretch column the petals spread across the full width; give
/// [minHeight] to reserve the height the loaded content will take so
/// nothing jumps when it lands. [expand] fills a bounded parent (a
/// full-screen overlay) and centres the flower in it.
class SakuraLoading extends StatefulWidget {
  const SakuraLoading({
    super.key,
    this.size = 64,
    this.label,
    this.labelStyle,
    this.minHeight,
    this.expand = false,
    this.petals = true,
    this.petalCount = 18,
    this.semanticLabel,
  }) : inline = false;

  /// Button/footer size: the flower alone at [size], or flower +
  /// [label] side by side. No petals — they need room to fall.
  const SakuraLoading.inline({
    super.key,
    this.size = 20,
    this.label,
    this.labelStyle,
    this.semanticLabel,
  }) : minHeight = null,
       expand = false,
       petals = false,
       petalCount = 0,
       inline = true;

  /// Flower diameter.
  final double size;
  final String? label;
  final TextStyle? labelStyle;

  /// Reserve at least this much height (block contexts only).
  final double? minHeight;

  /// Fill the bounded parent instead of the default footprint.
  final bool expand;

  final bool petals;
  final int petalCount;

  /// Defaults to [label], else «جارٍ التحميل».
  final String? semanticLabel;

  final bool inline;

  @override
  State<SakuraLoading> createState() => _SakuraLoadingState();
}

class _SakuraLoadingState extends State<SakuraLoading>
    with SingleTickerProviderStateMixin {
  /// One turn per 1.8s (200°/s), the approved refresh spin; the petal
  /// fall rides the same clock.
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  bool _reduceMotion = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce != _reduceMotion) {
      _reduceMotion = reduce;
      if (reduce) {
        _c.stop();
        _c.value = 0;
      } else {
        _c.repeat();
      }
    } else if (!reduce && !_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _flower() {
    final flower = CustomPaint(
      size: Size.square(widget.size),
      painter: SakuraFlowerPainter(light: anivioLightMode),
    );
    if (_reduceMotion) return flower;
    return RotationTransition(turns: _c, child: flower);
  }

  TextStyle get _labelStyle =>
      widget.labelStyle ??
      TextStyle(
        fontFamily: AnivioType.arabicFace,
        fontSize: AnivioType.s13_5,
        fontWeight: FontWeight.w700,
        color: AnivioColour.muted,
      );

  @override
  Widget build(BuildContext context) {
    final label = widget.label;
    final Widget body;
    if (widget.inline) {
      body = label == null
          ? _flower()
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _flower(),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: _labelStyle,
                  ),
                ),
              ],
            );
    } else {
      final centre = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _flower(),
          if (label != null) ...[
            SizedBox(height: widget.size * 0.22),
            Text(label, textAlign: TextAlign.center, style: _labelStyle),
          ],
        ],
      );
      final showPetals = widget.petals && !_reduceMotion;
      final stack = Stack(
        alignment: Alignment.center,
        children: [
          if (showPetals)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _c,
                  builder: (_, _) => CustomPaint(
                    painter: SakuraPetalsPainter(
                      _c.value,
                      count: widget.petalCount,
                      fallExtent: 1.0,
                      light: anivioLightMode,
                    ),
                  ),
                ),
              ),
            ),
          centre,
        ],
      );
      if (widget.expand) {
        body = SizedBox.expand(child: stack);
      } else if (widget.minHeight != null) {
        body = SizedBox(
          height: widget.minHeight,
          width: double.infinity,
          child: stack,
        );
      } else {
        // Footprint with room for petals to fall around the flower.
        body = SizedBox(
          width: widget.petals ? widget.size * 2.6 : widget.size,
          height:
              (widget.petals ? widget.size * 1.8 : widget.size) +
              (label == null ? 0 : widget.size * 0.22 + 24),
          child: stack,
        );
      }
    }
    return Semantics(
      label: widget.semanticLabel ?? label ?? 'جارٍ التحميل',
      child: ExcludeSemantics(child: RepaintBoundary(child: body)),
    );
  }
}

/// The flower itself: five gradient petals, the top one solid
/// crimson with a white dot so the spin reads despite the symmetry,
/// gold stamens, crimson heart. No ring, no arrow (approved).
/// Shared by [SakuraLoading] and the pull-to-refresh mark.
class SakuraFlowerPainter extends CustomPainter {
  const SakuraFlowerPainter({this.light = false});

  /// Light appearance: deeper petal gradient + softer glow — the
  /// dark flower's near-white petal hearts vanish on the pale bg.
  final bool light;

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
            AnivioColour.accent.withValues(alpha: light ? 0.16 : 0.32),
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
      ..shader = RadialGradient(
        center: const Alignment(0, -0.24),
        radius: 0.65,
        colors: light
            ? const [Color(0xFFFDA4AF), Color(0xFFFB7185), Color(0xFFE11D48)]
            : const [Color(0xFFFFE4E6), Color(0xFFFDA4AF), Color(0xFFE11D48)],
        stops: const [0, 0.55, 1],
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
  bool shouldRepaint(SakuraFlowerPainter old) => old.light != light;
}

/// Falling petals on one canvas: a fixed pool, each petal a
/// precomputed path placed by transform only — no shadows, no
/// per-frame path building. [t] is the 0..1 fall clock; petals fall
/// [fallExtent] of the canvas height (the refresh mark stops at
/// 0.72 of the screen, a loading block uses its whole height).
class SakuraPetalsPainter extends CustomPainter {
  const SakuraPetalsPainter(
    this.t, {
    this.count = 26,
    this.fallExtent = 0.72,
    this.light = false,
  });
  final double t;
  final int count;
  final double fallExtent;
  final bool light;

  static final Path _petal = Path()
    ..moveTo(0, -9)
    ..cubicTo(7, -6, 8, 3, 0, 10)
    ..cubicTo(-8, 3, -7, -6, 0, -9)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < count; i++) {
      // Deterministic per-petal seeds (golden-ratio scatter).
      final seed = (i * 0.6180339887) % 1.0;
      final seed2 = (i * 0.7548776662) % 1.0;
      final fall = (t * 0.62 + seed) % 1.0;
      final x = seed2 * size.width + math.sin((fall * 4 + seed * 6.28)) * 26;
      final y = -24 + fall * (size.height * fallExtent);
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
      )!.withValues(alpha: (light ? 0.5 : 0.75) * alpha);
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
  bool shouldRepaint(SakuraPetalsPainter old) =>
      old.t != t ||
      old.count != count ||
      old.fallExtent != fallExtent ||
      old.light != light;
}
