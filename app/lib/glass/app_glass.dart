import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:material_ui/material_ui.dart' show Theme;
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/app_theme.dart';

/// Liquid Glass is off by default (the approved appearance: solid surfaces,
/// no glass). The Appearance screen's toggle and style segment write these;
/// the tab bar and the design system's glass surfaces read both, so the
/// toggle and the style (داكن 0 / متوازن 1 / حيوي 2) visibly apply, and both
/// survive a restart through [LiquidGlassSetting].
final ValueNotifier<bool> liquidGlassN = ValueNotifier<bool>(false);
final ValueNotifier<int> liquidGlassStyleN = ValueNotifier<int>(2);

class LiquidGlassSetting {
  static const String _onKey = 'liquid_glass';
  static const String _styleKey = 'liquid_glass_style';

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      liquidGlassN.value = p.getBool(_onKey) ?? false;
      liquidGlassStyleN.value = (p.getInt(_styleKey) ?? 2).clamp(0, 2);
    } catch (_) {
      // No store on this platform: glass stays off, the approved default.
    }
  }

  static Future<void> save({bool? on, int? style}) async {
    if (on != null) liquidGlassN.value = on;
    if (style != null) liquidGlassStyleN.value = style.clamp(0, 2);
    try {
      final p = await SharedPreferences.getInstance();
      if (on != null) await p.setBool(_onKey, on);
      if (style != null) await p.setInt(_styleKey, liquidGlassStyleN.value);
    } catch (_) {}
  }
}

/// What one glass style looks like on one surface.
///
/// [fill] is the frosted tint painted over the backdrop blur, [rim] its
/// hairline, [blur] the backdrop sigma, [tint] the LiquidGlass shape's own
/// material tint, and [sheen] the white top-light gradient strength that
/// keeps the glass readable even over a same-coloured background (a black
/// capsule on the black app). Style 0 (داكن) is darker and more opaque
/// with a gentler blur, style 1 (متوازن) is the original frosted surface,
/// style 2 (حيوي) is lighter, more transparent, crimson-tinted and blurred
/// harder.
class LiquidGlassSpec {
  const LiquidGlassSpec({
    required this.fill,
    required this.rim,
    required this.blur,
    required this.tint,
    required this.sheen,
  });

  final Color fill;
  final Color rim;
  final double blur;
  final Color tint;
  final double sheen;
}

const Color _crimson = Color(0xFFE11D48);

/// Resolve [style] for a surface. [base] is the solid colour the user
/// picked for the surface (the capsule's black/dark/crimson), or null for
/// the glassy choice itself: with glass on, a solid base becomes a
/// frosted tint of that same colour instead of staying flat, so the
/// toggle is visible whatever colour is chosen.
LiquidGlassSpec liquidGlassSpec({
  required int style,
  required Brightness brightness,
  Color? base,
}) {
  final s = style.clamp(0, 2);
  final dark = brightness == Brightness.dark;
  final blur = const [
    0.0,
    24.0,
    10.0,
  ][s]; // 1 fake: no blur, 3 saturation, 4 shader
  final sheen = const [0.10, 0.14, 0.08][s];
  if (base != null) {
    // Frosted tint of the chosen fill: near-opaque when داكن, clearly
    // translucent when حيوي, pulled toward crimson in the lively style.
    final rgb = s == 2 ? Color.lerp(base, _crimson, 0.35)! : base;
    return LiquidGlassSpec(
      fill: rgb.withValues(alpha: const [0.92, 0.72, 0.45][s]),
      rim: s == 2
          ? const Color(0x99FB7185)
          : Color.fromRGBO(255, 255, 255, const [0.22, 0.55, 0.35][s]),
      blur: blur,
      tint: switch (s) {
        0 => const Color(0x4D000000),
        2 => const Color(0x4DE11D48),
        _ => const Color(0x00000000),
      },
      sheen: sheen,
    );
  }
  if (dark) {
    return switch (s) {
      0 => LiquidGlassSpec(
        fill: const Color(0xF20A0A0E),
        rim: const Color(0x24FFFFFF),
        blur: blur,
        tint: const Color(0x66000000),
        sheen: sheen,
      ),
      2 => LiquidGlassSpec(
        fill: const Color(0x8C5A1426),
        rim: const Color(0x99FB7185),
        blur: blur,
        tint: const Color(0x4DE11D48),
        sheen: sheen,
      ),
      _ => LiquidGlassSpec(
        fill: const Color(0xB3101014),
        rim: const Color(0x33FFFFFF),
        blur: blur,
        tint: const Color(0x00000000),
        sheen: sheen,
      ),
    };
  }
  return switch (s) {
    0 => LiquidGlassSpec(
      fill: const Color(0xF2E3DCE2),
      rim: const Color(0x2E15151B),
      blur: blur,
      tint: const Color(0x2E5D545F),
      sheen: sheen,
    ),
    2 => LiquidGlassSpec(
      fill: const Color(0x73F9C6D2),
      rim: const Color(0x73E11D48),
      blur: blur,
      tint: const Color(0x40E11D48),
      sheen: sheen,
    ),
    _ => LiquidGlassSpec(
      fill: const Color(0xB3FFFFFF),
      rim: const Color(0x22000000),
      blur: blur,
      tint: const Color(0x00000000),
      sheen: sheen,
    ),
  };
}

/// The one shared glass layer for the app (switches, tab bar, AI button).
///
/// Every glass surface lives under a single [AppGlassLayer] so the backdrop is
/// sampled once. Full refraction needs Impeller and Flutter GPU; elsewhere the
/// package falls back to FakeGlass automatically.
///
/// Brightness comes from the app theme, never the platform: the app is dark
/// by default even on a light-mode phone, and the glass must match the app.
/// The layer's frost and tint follow the chosen style, so the refraction
/// itself changes with داكن/متوازن/حيوي, not just the tint under it.
class AppGlassLayer extends StatelessWidget {
  const AppGlassLayer({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final b = Theme.of(context).brightness;
    return ValueListenableBuilder<int>(
      valueListenable: liquidGlassStyleN,
      builder: (context, style, _) {
        final s = style.clamp(0, 2);
        return LiquidGlassLayer(
          settings: LiquidGlassSettings.ios27Regular(
            brightness: b,
            // داكن: heavily tinted, gentle frost. حيوي: barely tinted,
            // deep frost. متوازن sits between, near the package default.
            tintAmount: const [1.0, 0.6, 0.1][s],
            frost: const [0.0, 8.0, 18.0][s],
          ),
          child: child,
        );
      },
    );
  }
}

/// Glass appearance presets for Anivio.
class AppGlass {
  /// Neutral glass: bars, cards. [style] and [base] resolve through
  /// [liquidGlassSpec] so the shape's tint matches its frosted base.
  static LiquidGlassAppearance neutral(
    Brightness b, {
    int style = 1,
    Color? base,
  }) => LiquidGlassAppearance.ios27Regular(
    brightness: b,
    tint: liquidGlassSpec(style: style, brightness: b, base: base).tint,
  );

  /// Crimson-tinted glass: the selected tab orb, active switch knobs.
  static LiquidGlassAppearance crimson(Brightness b) => b == Brightness.dark
      ? const LiquidGlassAppearance.ios27RegularDark(tint: Color(0x33E11D48))
      : const LiquidGlassAppearance.ios27RegularLight(tint: Color(0x33E11D48));

  static const crimsonGlow = AppColors.crimson;
}

/// Backdrop blur plus a tint, clipped to a rounded rect. Sits under the glass.
///
/// [style] is the Appearance glass style and [base] the solid colour under
/// the glass, if the user picked one; both resolve through
/// [liquidGlassSpec]. The defaults are the original balanced frosted
/// surface.
class FrostedBase extends StatelessWidget {
  const FrostedBase({
    super.key,
    required this.radius,
    required this.brightness,
    this.circle = false,
    this.style = 1,
    this.base,
  });
  final double radius;
  final Brightness brightness;
  final bool circle;
  final int style;
  final Color? base;

  @override
  Widget build(BuildContext context) {
    final spec = liquidGlassSpec(
      style: style,
      brightness: brightness,
      base: base,
    );
    final shape = circle ? BoxShape.circle : BoxShape.rectangle;
    final r = circle ? null : BorderRadius.circular(radius);
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: spec.fill,
        shape: shape,
        borderRadius: r,
        border: Border.all(color: spec.rim, width: 1),
      ),
      // Top-light sheen: the glass edge catches light even where the
      // backdrop behind it is the same colour as the fill.
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: shape,
          borderRadius: r,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.fromRGBO(255, 255, 255, spec.sheen),
              const Color(0x00FFFFFF),
            ],
            stops: const [0.0, 0.55],
          ),
        ),
      ),
    );
    // Mode 1 (FakeGlass): gradient only, zero backdrop cost.
    // Mode 3: blur + saturation boost so poster colours glow through,
    // with the strong rim from the spec. Mode 4: light blur under the
    // shader refraction shape.
    final Widget blur;
    if (style.clamp(0, 2) == 0) {
      blur = box;
    } else if (style.clamp(0, 2) == 1) {
      const sat = 1.6;
      const lumR = 0.2126, lumG = 0.7152, lumB = 0.0722;
      blur = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          lumR + (1 - lumR) * sat,
          lumG - lumG * sat,
          lumB - lumB * sat,
          0,
          0,
          lumR - lumR * sat,
          lumG + (1 - lumG) * sat,
          lumB - lumB * sat,
          0,
          0,
          lumR - lumR * sat,
          lumG - lumG * sat,
          lumB + (1 - lumB) * sat,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ]),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: spec.blur, sigmaY: spec.blur),
          child: box,
        ),
      );
    } else {
      blur = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: spec.blur, sigmaY: spec.blur),
        child: box,
      );
    }
    return circle
        ? ClipOval(child: blur)
        : ClipRRect(borderRadius: r!, child: blur);
  }
}
