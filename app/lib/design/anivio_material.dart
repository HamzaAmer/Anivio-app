// The reference's material system, measured from the reference itself.
//
// Every value below was read as a computed style out of the reference page in
// Chrome after its own script had run (backdrop-filter, background-image,
// border-color and box-shadow), so it is the resolved cascade rather than a
// guess from the stylesheet. Values that the token file already carries are
// referenced from AnivioGlass; the two per-surface saturate/brightness pairs the
// tokens do not carry (.chip at 1.65/1.05, .badge at 1.8) are marked below.
//
// CSS backdrop-filter is `blur(Npx) saturate(X) brightness(Y)`. Flutter has no
// colour-matrix image filter, so the blur runs in a BackdropFilter and the
// saturation and brightness are applied to it with a ColorFilterLayer wrapped
// around that BackdropFilter. The layer wraps the blurred backdrop and the
// glass gradient together, where CSS filters only the backdrop; the difference
// is that the gradient is also pulled by the matrix.
//
// CSS inset box-shadows have no Flutter equivalent, so AnivioInsetPainter draws
// each one as a 1px stroke on the shape's own rounded rect, offset and blurred
// as the reference states, clipped to the surface so the stroke hugs the corner
// instead of cutting across it.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../glass/app_glass.dart' show liquidGlassN, liquidGlassStyleN;
import '../glass/native_glass.dart';
import 'anivio_tokens.dart';
import 'anivio_palette.dart';

/// One gradient layer, at the angle CSS states.
LinearGradient anivioCssGradient(
  double degrees,
  List<Color> colors, [
  List<double>? stops,
]) {
  final r = degrees * math.pi / 180;
  final dx = math.sin(r);
  final dy = -math.cos(r);
  return LinearGradient(
    begin: Alignment(-dx, -dy),
    end: Alignment(dx, dy),
    colors: colors,
    stops: stops,
  );
}

/// CSS `saturate(X) brightness(Y)` as one colour matrix. Brightness is a scalar
/// multiply, so it commutes with the saturation rows and can be folded in.
List<double> anivioSaturateBrightness(double saturate, double brightness) {
  const lr = 0.213, lg = 0.715, lb = 0.072;
  final s = saturate, b = brightness;
  final r0 = lr * (1 - s), g0 = lg * (1 - s), b0 = lb * (1 - s);
  return <double>[
    (r0 + s) * b, g0 * b, b0 * b, 0, 0, //
    r0 * b, (g0 + s) * b, b0 * b, 0, 0, //
    r0 * b, g0 * b, (b0 + s) * b, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

/// One surface's material, exactly as the reference resolves it.
class AnivioSurfaceSpec {
  const AnivioSurfaceSpec({
    required this.gradients,
    required this.border,
    required this.blur,
    required this.saturate,
    required this.brightness,
    required this.insets,
    required this.outer,
    this.flatFill,
    this.flatBorder,
    this.flatOuter,
    this.flatInsets,
  });

  /// In CSS order: the first entry paints on top.
  final List<Gradient> gradients;
  final Color border;
  final double blur;
  final double saturate;
  final double brightness;
  final List<AnivioInsetShadow> insets;
  final List<BoxShadow> outer;

  /// The same surface with the reference's glass off: one flat fill, a flat
  /// border and its own shadow. Every value here was read from the reference in
  /// that state. Null means the plain panel look.
  final Color? flatFill;
  final Color? flatBorder;
  final List<BoxShadow>? flatOuter;
  final List<AnivioInsetShadow>? flatInsets;
}

/// The reference's materials, by the surfaces that use them.
abstract final class AnivioMaterial {
  /// `--glass` family: `.app-head`, `.icon-btn`, `.searchbar`, `.chip` at rest,
  /// `.continue-card`, `.sec-ic`, `.login-card`, `.field`, `.guest`, `.hero .meta`.
  static AnivioSurfaceSpec get panel => AnivioSurfaceSpec(
    gradients: [AnivioGlass.glass_soft],
    border: anivioTone(0x33FFFFFF),
    blur: 12,
    saturate: 1.48,
    brightness: 1.07,
    insets: AnivioGlass.insetShadow,
    outer: [],
  );

  /// `.chip.on` and `.ai-mini-btn` share the crimson glass; the chip runs at
  /// saturate(1.65) brightness(1.05), a value the tokens do not carry.
  static AnivioSurfaceSpec get chipOn => AnivioSurfaceSpec(
    gradients: [AnivioGlass.glass_crimson],
    border: anivioTone(0x66FFFFFF),
    blur: 10,
    saturate: 1.65,
    brightness: 1.05,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0xA8FFFFFF)),
      AnivioInsetShadow(dx: 0, dy: -1, blur: 0, color: anivioTone(0x8C4C0519)),
      AnivioInsetShadow(dx: 1, dy: 0, blur: 0, color: anivioTone(0x38FFFFFF)),
    ],
    outer: const [],

    flatFill: anivioTone(0xFFE11D48),
    flatBorder: anivioTone(0x00000000),
    flatOuter: [],
  );

  /// `.badge`: saturate(1.8) with no brightness pass.
  static AnivioSurfaceSpec get badge => AnivioSurfaceSpec(
    gradients: [AnivioGlass.glass_crimson],
    border: anivioTone(0x66FFFFFF),
    blur: 12,
    saturate: 1.8,
    brightness: 1.0,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0x99FFFFFF)),
    ],
    outer: const [],

    flatFill: anivioTone(0xFFE11D48),
    flatBorder: anivioTone(0x00000000),
    flatOuter: [],
  );

  /// `.ai-mini-btn`: flat crimson with a white hairline. The reference gives
  /// this button a crimson gradient, a deep inner crimson glow at the bottom
  /// and an outer crimson glow; all three read as a colour gradient under the
  /// sparkles and were removed on request. What is left is the reference's own
  /// fill (--accent) and its .45 white border.
  static AnivioSurfaceSpec get aiMini => AnivioSurfaceSpec(
    gradients: [],
    border: anivioTone(0x73FFFFFF),
    blur: 0,
    saturate: 1,
    brightness: 1,
    insets: [],
    outer: [],
    flatFill: anivioTone(0xFFE11D48),
    flatBorder: anivioTone(0x73FFFFFF),
    flatOuter: [],
    flatInsets: [],
  );

  /// `.poster .rate`: its own 122deg white-to-dark wash over the cover.
  static AnivioSurfaceSpec get rate => AnivioSurfaceSpec(
    gradients: [
      anivioCssGradient(
        122,
        [
          anivioTone(0x29FFFFFF),
          anivioTone(0x4D0A0A0E),
          anivioTone(0x0FFFFFFF),
        ],
        const [0.0, 0.58, 1.0],
      ),
    ],
    border: anivioTone(0x4DFFFFFF),
    blur: 10,
    saturate: 1.6,
    brightness: 1.08,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0x85FFFFFF)),
      AnivioInsetShadow(dx: 0, dy: -1, blur: 0, color: anivioTone(0x47000000)),
    ],
    outer: const [],

    flatFill: anivioTone(0xD1000000),
    flatBorder: anivioTone(0x4DFFFFFF),
    flatOuter: [],
  );

  /// A clear frame: `.hero` and `.poster .ph`. No backdrop filter, no gradient,
  /// just the border, the two inner strokes and the drop shadow.
  static AnivioSurfaceSpec get frame => AnivioSurfaceSpec(
    gradients: [],
    border: anivioTone(0x3DFFFFFF),
    blur: 0,
    saturate: 1,
    brightness: 1,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0x57FFFFFF)),
      AnivioInsetShadow(dx: 0, dy: -1, blur: 0, color: anivioTone(0x4D000000)),
    ],
    outer: [],

    flatFill: anivioTone(0x00000000),
    flatBorder: anivioTone(0x3DFFFFFF),
    flatOuter: [],
  );

  /// `.cont-manga`: the crimson wash over the glass material.
  static AnivioSurfaceSpec get contManga => AnivioSurfaceSpec(
    gradients: [
      anivioCssGradient(135, [anivioTone(0x33E11D48), anivioTone(0x0FE11D48)]),
      AnivioGlass.glass_soft,
    ],
    border: anivioTone(0x61FB7185),
    blur: 12,
    saturate: 1.48,
    brightness: 1.07,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0x70FFFFFF)),
      AnivioInsetShadow(dx: 0, dy: -1, blur: 0, color: anivioTone(0x4D000000)),
      AnivioInsetShadow(dx: 1, dy: 0, blur: 0, color: anivioTone(0x1FFFFFFF)),
    ],
    outer: const [],

    flatFill: anivioTone(0xFF1E1218),
    flatBorder: anivioTone(0x6BE11D48),
    flatOuter: [],
  );

  /// `.g-btn`: the white provider button. blur(16px) only, no saturation pass.
  static AnivioSurfaceSpec get google => AnivioSurfaceSpec(
    gradients: [
      anivioCssGradient(135, const [Color(0xFAFFFFFF), Color(0xDBFFFFFF)]),
    ],
    border: anivioTone(0xB3FFFFFF),
    blur: 16,
    saturate: 1,
    brightness: 1,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0xFFFFFFFF)),
    ],
    outer: const [],

    flatFill: anivioTone(0xFFFFFFFF),
    flatBorder: anivioTone(0xB3FFFFFF),
    flatOuter: [],
    flatInsets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0xFFFFFFFF)),
    ],
  );

  /// `.hero .meta`: the shared panel with its own 122deg wash.
  static AnivioSurfaceSpec get heroMeta => AnivioSurfaceSpec(
    gradients: [
      anivioCssGradient(
        122,
        [
          anivioTone(0x24FFFFFF),
          anivioTone(0x6B0A0A0E),
          anivioTone(0x0DFFFFFF),
        ],
        const [0.0, 0.58, 1.0],
      ),
    ],
    border: anivioTone(0x33FFFFFF),
    blur: 12,
    saturate: 1.48,
    brightness: 1.07,
    insets: AnivioGlass.insetShadow,
    outer: [],

    flatFill: anivioTone(0xEB0A0A0E),
    flatBorder: anivioTone(0xFF26262E),
    flatOuter: [],
  );

  /// `.sec-head button`: the panel material with a 122deg white sheen over it.
  static AnivioSurfaceSpec get secHead => AnivioSurfaceSpec(
    gradients: [
      anivioCssGradient(
        122,
        [anivioTone(0x1AFFFFFF), anivioTone(0x00000000)],
        const [0.0, 0.6],
      ),
      AnivioGlass.glass_soft,
    ],
    border: anivioTone(0x33FFFFFF),
    blur: 12,
    saturate: 1.48,
    brightness: 1.07,
    insets: AnivioGlass.insetShadow,
    outer: [],

    flatFill: anivioTone(0xFF1D1D23),
    flatBorder: anivioTone(0xFF2E2E37),
    flatOuter: [],
  );

  /// `.big-play`: a 78 circle. The reference's winning rule is the crimson glass
  /// one; in its default state it is the flat accent with a .5 white border.
  static AnivioSurfaceSpec get bigPlay => AnivioSurfaceSpec(
    gradients: [AnivioGlass.glass_crimson],
    border: anivioTone(0x80FFFFFF),
    blur: 16,
    saturate: 1.9,
    brightness: 1.0,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0xADFFFFFF)),
      AnivioInsetShadow(
        dx: 0,
        dy: -12,
        blur: 22,
        color: anivioTone(0x6B881337),
      ),
    ],
    outer: const [],
    flatFill: anivioTone(0xF0E11D48),
    flatBorder: anivioTone(0x80FFFFFF),
    flatOuter: [],
    flatInsets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0xADFFFFFF)),
    ],
  );

  /// `.d-hero-top .icon-btn`: the small round buttons over a cover. Measured in
  /// the reference's default state: rgba(10,10,14,.82), a .34 white border and
  /// a 0 10 24 shadow, with no backdrop filter.
  static AnivioSurfaceSpec get heroButton => AnivioSurfaceSpec(
    gradients: [AnivioGlass.glass_soft],
    border: anivioTone(0x57FFFFFF),
    blur: 12,
    saturate: 1.7,
    brightness: 1.0,
    insets: [
      AnivioInsetShadow(dx: 0, dy: 1, blur: 0, color: anivioTone(0x8CFFFFFF)),
    ],
    outer: const [],
    flatFill: anivioTone(0xD10A0A0E),
    flatBorder: anivioTone(0x57FFFFFF),
    flatOuter: [],
  );
}

/// The reference ships its phone with `glass-off` by default: the same surfaces
/// are flat #141418 with a #26262e border and a 0 8 22 rgba(0,0,0,.3) shadow,
/// with no backdrop filter at all. That flat state is Anivio's approved
/// default and stays while Liquid Glass is off in Appearance; turning it
/// on renders these surfaces as the glass materials below, in the chosen
/// style (داكن/متوازن/حيوي). This constant only forces the flat state for
/// reference renders.
const bool anivioFlatMaterial = false;

/// A surface built from a [AnivioSurfaceSpec]: outer shadow, clipped fill, the
/// blurred and colour-filtered backdrop, the gradient stack, the inner strokes
/// and then the content.
class AnivioSurface extends StatelessWidget {
  const AnivioSurface({
    super.key,
    required this.spec,
    required this.radius,
    this.child,
    this.padding,
  });

  final AnivioSurfaceSpec spec;
  final BorderRadius radius;
  final Widget? child;
  final EdgeInsets? padding;

  /// Poster surfaces (hero button/meta, rating pill) keep their dark
  /// flat fill in both appearances and both glass states: they sit over
  /// artwork, which stays dark, and their white foregrounds depend on it.
  bool get _posterDark {
    final f = spec.flatFill;
    return f != null && f.a < 1 && f.computeLuminance() < 0.05;
  }

  @override
  Widget build(BuildContext context) {
    ensureNativeGlassSupport();
    return AnimatedBuilder(
      animation: Listenable.merge([
        liquidGlassN,
        liquidGlassStyleN,
        nativeGlassSupportedN,
      ]),
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    // Flat is the approved default: glass off, a forced reference
    // render, a spec with no glass gradient (frame, AI button), or a
    // poster surface. Everything else frosts when Liquid Glass is on.
    if (anivioFlatMaterial ||
        !liquidGlassN.value ||
        spec.gradients.isEmpty ||
        _posterDark) {
      final fill = spec.flatFill ?? anivioTone(0xFF141418);
      final border = spec.flatBorder ?? anivioTone(0xFF26262E);
      final outer = spec.flatOuter ?? const [];
      final insets = spec.flatInsets ?? const <AnivioInsetShadow>[];
      return DecoratedBox(
        decoration: BoxDecoration(borderRadius: radius, boxShadow: outer),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            fit: StackFit.passthrough,
            children: [
              if (fill.a > 0)
                Positioned.fill(
                  child: DecoratedBox(decoration: BoxDecoration(color: fill)),
                ),
              Padding(
                padding: padding ?? EdgeInsets.zero,
                child: child ?? const SizedBox.shrink(),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      border: Border.all(color: border, width: 1),
                    ),
                  ),
                ),
              ),
              if (insets.isNotEmpty)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: AnivioInsetPainter(
                        radius: radius,
                        shadows: insets,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    // The Appearance style scales the material: داكن gentler blur under
    // a darkening tint, متوازن the reference values untouched, حيوي a
    // deeper blur under a crimson tint. The tint is what makes the
    // style visible even over a flat background, where blur alone
    // would show nothing.
    final style = liquidGlassStyleN.value.clamp(0, 2);
    final blurScale = const [
      0.0,
      1.0,
      0.5,
    ][style]; // fake / saturation / shader
    final styleTint = switch (style) {
      0 => anivioLightMode ? const Color(0x1A15151B) : const Color(0x38000000),
      2 => const Color(0x1FE11D48),
      _ => const Color(0x00000000),
    };
    final native = nativeGlassActive;
    final layers = <Widget>[
      if (!native && spec.blur > 0)
        Positioned.fill(
          child: ColorFiltered(
            colorFilter: ColorFilter.matrix(
              anivioSaturateBrightness(
                style == 1 ? spec.saturate * 1.5 : spec.saturate,
                spec.brightness,
              ),
            ),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(
                sigmaX: spec.blur * blurScale,
                sigmaY: spec.blur * blurScale,
                tileMode: TileMode.clamp,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      if (!native)
        for (final g in spec.gradients.reversed)
          Positioned.fill(
            child: DecoratedBox(decoration: BoxDecoration(gradient: g)),
          ),
      if (!native && styleTint.a > 0)
        Positioned.fill(child: ColoredBox(color: styleTint)),
      Padding(
        padding: padding ?? EdgeInsets.zero,
        child: child ?? const SizedBox.shrink(),
      ),
      // The border and the inner strokes sit above the content, as CSS paints
      // inset shadows over the element's background and the frame over its
      // contents; on a panel the padding keeps them off the text.
      Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: spec.border, width: 1),
            ),
          ),
        ),
      ),
      if (spec.insets.isNotEmpty)
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: AnivioInsetPainter(radius: radius, shadows: spec.insets),
            ),
          ),
        ),
    ];

    final stack = Stack(fit: StackFit.passthrough, children: layers);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radius, boxShadow: spec.outer),
      child: ClipRRect(
        borderRadius: radius,
        // iOS 26+ with Liquid Glass on: Apple's own material behind the
        // content instead of the drawn frost (layers above still paint
        // content, border and insets; the blur/gradient layers are
        // skipped when native glass is active).
        child: NativeGlassBackground(
          radius: radius.topLeft.x,
          fallback: stack,
          child: stack,
        ),
      ),
    );
  }
}

/// CSS inset box-shadows: one 1px stroke per shadow, on the shape's own rounded
/// rect shifted by the shadow's offset, clipped to the shape so the stroke turns
/// with the corner. A blur becomes a mask filter, which is how the reference's
/// one blurred inner shadow (the AI button's -8/16) falls off.
class AnivioInsetPainter extends CustomPainter {
  const AnivioInsetPainter({required this.radius, required this.shadows});

  final BorderRadius radius;
  final List<AnivioInsetShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = radius.toRRect(Offset.zero & size);
    canvas.save();
    canvas.clipRRect(rrect);
    for (final s in shadows) {
      final paint = Paint()
        ..color = s.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..isAntiAlias = true;
      if (s.blur > 0) {
        paint.maskFilter = MaskFilter.blur(BlurStyle.normal, s.blur / 2);
      }
      // The half-pixel deflate keeps the stroke inside the clip so the outermost
      // row of pixels is the shadow, not a clipped half-stroke.
      canvas.drawRRect(rrect.shift(Offset(s.dx, s.dy)).deflate(0.5), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(AnivioInsetPainter old) =>
      old.radius != radius || old.shadows != shadows;
}
