// Anivio Dart Design System — layer 2 of the approved 3-layer structure
// (2026-12-14): design_tokens.json (values only, assets/design_tokens.json)
// -> this file (ThemeData + ThemeExtension + reusable components)
// -> Flutter UI screens consuming it. JSON never builds UI.
//
// The constants below mirror assets/design_tokens.json verbatim.
// test/design_tokens_test.dart loads that asset and fails if any value
// here drifts from it, so the JSON stays the single source of values
// without a runtime async theme load or a code generator.
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import '../glass/app_glass.dart' show liquidGlassN;
import '../glass/native_glass.dart';
import 'anivio_icons.dart';

/// Color tokens (design_tokens.json -> color).
abstract final class AnivioColors {
  static const background = Color(0xFF050505);
  static const surface = Color(0xFF101013);
  static const surfaceRaised = Color(0xFF17171C);
  static const cardSolid = Color(0xFF141418);
  static const border = Color(0xFF26262E);
  static const line = Color(0xFF232329);
  static const ink = Color(0xFFF5F3F4);
  static const muted = Color(0xFFA7A3AB);
  static const faint = Color(0xFF6F6B75);
  static const accent = Color(0xFFE11D48);
  static const accentSoft = Color(0xFFFB7185);
  static const accentTranslucent = Color(0x24E11D48);
  static const burgundy = Color(0xFF7F1D2D);
  static const pinkHighlight = Color(0xFFF9A8C9);
  static const gold = Color(0xFFF5C518);
  static const ok = Color(0xFF34D399);

  // Light appearance (design_tokens.json -> color.light).
  static const lightBackground = Color(0xFFF6F3EE);
  static const lightSurface = Color(0xFFFFFFFF);
  static const lightSurfaceRaised = Color(0xFFEFE9EC);
  static const lightInk = Color(0xFF15151B);
  static const lightMuted = Color(0xFF5D545F);
  static const lightFaint = Color(0xFF948C96);
  static const lightLine = Color(0xFFE3D8DE);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightSheet = Color(0xFFFFFFFF);
  static const lightGrab = Color(0xFFC9BFC6);
  static const lightSelectedFill = Color(0xFFFDECEF);
}

/// Spacing tokens (design_tokens.json -> spacing).
abstract final class AnivioSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// Radius tokens (design_tokens.json -> radius).
abstract final class AnivioRadius {
  static const image = 12.0;
  static const button = 16.0;
  static const row = 18.0;
  static const card = 22.0;
  static const capsule = 26.0;
  static const sheet = 28.0;
}

/// Floating capsule bar tokens (design_tokens.json -> capsule).
abstract final class AnivioCapsule {
  static const bottomInset = 14.0;
  static const inlineInset = 16.0;
  static const radius = AnivioRadius.capsule;
  static const lensWidth = 64.0;

  /// Small fixed spacing under lists so the last row clears the
  /// floating bar (14 inset + 70 bar + 24 breathing room). Mia
  /// floats with no reserved spacing (user-approved 2026-12-15).
  static const listBottomSpacing = 108.0;
}

/// Apple switch tokens (design_tokens.json -> switch): 51x31 track,
/// 27 knob, 20 slide, 0.3s spring.
abstract final class AnivioSwitchMetrics {
  static const trackWidth = 51.0;
  static const trackHeight = 31.0;
  static const knob = 27.0;
  static const slide = 20.0;
  static const duration = Duration(milliseconds: 450);
  static const curve = Cubic(0.22, 1, 0.36, 1);
}

/// Font tokens (design_tokens.json -> font).
abstract final class AnivioFonts {
  static const arabic = 'ThmanyahSans';
  static const latin = 'Inter';
}

/// Size tokens (design_tokens.json -> size).
abstract final class AnivioSizes {
  static const buttonHeight = 52.0;
  static const miaFloating = 56.0;
  static const miaHero = 160.0;
  static const posterAspect = 0.6667;
}

/// Mia login tokens (design_tokens.json -> miaLogin), from the approved
/// anivio-mia-login-preview: 212 medallion (176 while typing), artwork
/// and cover/uncover video in one identical 110% box, 4.4s breathing.
abstract final class AnivioMiaLogin {
  static const medallion = 212.0;
  static const medallionTyping = 176.0;
  static const artScale = 1.10;
  static const breathMs = 4400;
  static const clipMs = 1833;
  static const fieldHeight = 56.0;
  static const buttonHeight = 56.0;
  static const titleSize = 29.0;
  static const subtitleSize = 15.0;
}

/// App-opening tokens (design_tokens.json -> opening), from the approved
/// anivio-app-opening-preview: the 218-wide raw logo at 20.5% height
/// eclipses open from its heart (54%/38%) while sakura petals in three
/// depth planes spiral in and release; welcome, no buttons, home at
/// 2.99s after a 750ms hold on the finished mark and welcome
/// (user 2026-12-15: let the opening craft show), capsule and Mia last. Geometry is at the preview's 392 width
/// and scales from it.
abstract final class AnivioOpening {
  static const referenceWidth = 392.0;
  static const logoWidth = 218.0;
  static const logoTopFraction = 0.205;

  /// Raw logo height/width (2082/2048): never distorted.
  static const logoAspect = 2082 / 2048;
  static const orbInset = 58.0;
  static const heartX = 0.54;
  static const heartY = 0.38;
  static const revealFrom = -24.0;
  static const revealTo = 92.0;
  static const revealSoftEdge = 24.0;
  static const backPetals = 26;
  static const frontPetals = 14;
  static const motes = 18;
  static const ringSize = 224.0;
  static const welcomeBottom = 104.0;
  static const greetSize = 16.0;
  static const titleSize = 46.0;
  static const subSize = 15.5;
  static const exitStartMs = 2910;
  static const homeEnterMs = 2990;
  static const exitMs = 500;
  static const totalMs = 3410;
  static const reducedHoldMs = 950;
  static const reducedFadeMs = 350;
  static const petalDeep = Color(0xFFBE123C);
  static const petalPale = Color(0xFFFECDD3);
  static const petalPaleFrom = Color(0xFFFDA4AF);
  static const petalPaleTo = Color(0xFFFFF1F2);
  static const heartCore = Color(0xFFFFF1F2);
}

/// Motion tokens (design_tokens.json -> motion). Simple animation only:
/// subtle fades; no enlargement, pulse, repeat, or centre flash.
abstract final class AnivioMotionTokens {
  static const fade = Duration(milliseconds: 220);
  static const stateTransition = Duration(milliseconds: 700);
  static const breathing = Duration(milliseconds: 3200);
}

/// Theme extension carrying the tokens Material does not model, so a
/// screen can read `Theme.of(context).anivio` instead of literals.
@immutable
class AnivioThemeTokens extends ThemeExtension<AnivioThemeTokens> {
  const AnivioThemeTokens({
    this.background = AnivioColors.background,
    this.surface = AnivioColors.surface,
    this.surfaceRaised = AnivioColors.surfaceRaised,
    this.ink = AnivioColors.ink,
    this.muted = AnivioColors.muted,
    this.faint = AnivioColors.faint,
    this.card = AnivioColors.cardSolid,
    this.sheet = AnivioColors.surface,
    this.accent = AnivioColors.accent,
    this.accentSoft = AnivioColors.accentSoft,
    this.border = AnivioColors.border,
    this.cardRadius = AnivioRadius.card,
    this.rowRadius = AnivioRadius.row,
    this.buttonRadius = AnivioRadius.button,
    this.sheetRadius = AnivioRadius.sheet,
    this.capsuleRadius = AnivioRadius.capsule,
  });

  final Color background;
  final Color surface;
  final Color surfaceRaised;
  final Color ink;
  final Color muted;
  final Color faint;
  final Color card;
  final Color sheet;
  final Color accent;
  final Color accentSoft;
  final Color border;
  final double cardRadius;
  final double rowRadius;
  final double buttonRadius;
  final double sheetRadius;
  final double capsuleRadius;

  static const dark = AnivioThemeTokens();
  static const light = AnivioThemeTokens(
    background: AnivioColors.lightBackground,
    surface: AnivioColors.lightSurface,
    surfaceRaised: AnivioColors.lightSurfaceRaised,
    ink: AnivioColors.lightInk,
    muted: AnivioColors.lightMuted,
    faint: AnivioColors.lightFaint,
    card: AnivioColors.lightCard,
    sheet: AnivioColors.lightSheet,
    border: AnivioColors.lightLine,
  );

  @override
  AnivioThemeTokens copyWith({
    Color? background,
    Color? surface,
    Color? surfaceRaised,
    Color? ink,
    Color? muted,
    Color? faint,
    Color? card,
    Color? sheet,
    Color? accent,
    Color? accentSoft,
    Color? border,
    double? cardRadius,
    double? rowRadius,
    double? buttonRadius,
    double? sheetRadius,
    double? capsuleRadius,
  }) => AnivioThemeTokens(
    background: background ?? this.background,
    surface: surface ?? this.surface,
    surfaceRaised: surfaceRaised ?? this.surfaceRaised,
    ink: ink ?? this.ink,
    muted: muted ?? this.muted,
    faint: faint ?? this.faint,
    card: card ?? this.card,
    sheet: sheet ?? this.sheet,
    accent: accent ?? this.accent,
    accentSoft: accentSoft ?? this.accentSoft,
    border: border ?? this.border,
    cardRadius: cardRadius ?? this.cardRadius,
    rowRadius: rowRadius ?? this.rowRadius,
    buttonRadius: buttonRadius ?? this.buttonRadius,
    sheetRadius: sheetRadius ?? this.sheetRadius,
    capsuleRadius: capsuleRadius ?? this.capsuleRadius,
  );

  @override
  AnivioThemeTokens lerp(AnivioThemeTokens? other, double t) {
    if (other == null) return this;
    double d(double a, double b) => a + (b - a) * t;
    return AnivioThemeTokens(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceRaised: Color.lerp(surfaceRaised, other.surfaceRaised, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      faint: Color.lerp(faint, other.faint, t)!,
      card: Color.lerp(card, other.card, t)!,
      sheet: Color.lerp(sheet, other.sheet, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      border: Color.lerp(border, other.border, t)!,
      cardRadius: d(cardRadius, other.cardRadius),
      rowRadius: d(rowRadius, other.rowRadius),
      buttonRadius: d(buttonRadius, other.buttonRadius),
      sheetRadius: d(sheetRadius, other.sheetRadius),
      capsuleRadius: d(capsuleRadius, other.capsuleRadius),
    );
  }
}

extension AnivioThemeX on ThemeData {
  AnivioThemeTokens get anivio =>
      extension<AnivioThemeTokens>() ?? AnivioThemeTokens.dark;
}

/// The app themes, built only from the tokens above. [font] is the
/// locale's face (ThmanyahSans for Arabic, Inter for English); the other
/// face stays in the fallback chain so mixed titles render correctly.
ThemeData anivioDarkTheme(String font) => _anivioTheme(
  font: font,
  brightness: Brightness.dark,
  tokens: AnivioThemeTokens.dark,
);

ThemeData anivioLightTheme(String font) => _anivioTheme(
  font: font,
  brightness: Brightness.light,
  tokens: AnivioThemeTokens.light,
);

ThemeData _anivioTheme({
  required String font,
  required Brightness brightness,
  required AnivioThemeTokens tokens,
}) {
  final scheme = ColorScheme(
    brightness: brightness,
    primary: tokens.accent,
    onPrimary: const Color(0xFFFFFFFF),
    secondary: tokens.accentSoft,
    onSecondary: const Color(0xFFFFFFFF),
    error: tokens.accent,
    onError: const Color(0xFFFFFFFF),
    surface: tokens.background,
    onSurface: tokens.ink,
  );
  return ThemeData(
    brightness: brightness,
    fontFamily: font,
    fontFamilyFallback: const [AnivioFonts.latin, AnivioFonts.arabic],
    scaffoldBackgroundColor: tokens.background,
    colorScheme: scheme,
    extensions: [tokens],
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: tokens.accent,
        foregroundColor: const Color(0xFFFFFFFF),
        minimumSize: const Size.fromHeight(AnivioSizes.buttonHeight),
        textStyle: const TextStyle(
          fontFamily: AnivioFonts.arabic,
          fontSize: 15,
          fontWeight: FontWeight.w900,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AnivioRadius.button),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: tokens.ink,
        side: BorderSide(color: tokens.border),
        minimumSize: const Size.fromHeight(AnivioSizes.buttonHeight),
        textStyle: const TextStyle(
          fontFamily: AnivioFonts.arabic,
          fontSize: 15,
          fontWeight: FontWeight.w900,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AnivioRadius.button),
        ),
      ),
    ),
    // No-cards: Material cards render flat on the background.
    cardTheme: const CardThemeData(
      color: Color(0x00000000),
      elevation: 0,
      shape: RoundedRectangleBorder(),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AnivioRadius.sheet),
        ),
      ),
    ),
  );
}

/// Reusable Anivio card (radius.card on surface with the token border).
class AnivioCard extends StatelessWidget {
  const AnivioCard({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).anivio;
    // No-cards: content on the background with a hairline below.
    return Container(
      padding: padding ?? const EdgeInsets.all(AnivioSpacing.lg),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: t.border)),
      ),
      child: child,
    );
  }
}

/// Primary (crimson) button. [icon] is an AnivioIcon/Lucide name.
class AnivioPrimaryButton extends StatelessWidget {
  const AnivioPrimaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final VoidCallback? onTap;
  final String? icon;

  @override
  Widget build(BuildContext context) => _AnivioButton(
    label: label,
    onTap: onTap,
    icon: icon,
    background: AnivioColors.accent,
    foreground: const Color(0xFFFFFFFF),
    border: null,
  );
}

/// Secondary (panel) button.
class AnivioSecondaryButton extends StatelessWidget {
  const AnivioSecondaryButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final VoidCallback? onTap;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).anivio;
    return _AnivioButton(
      label: label,
      onTap: onTap,
      icon: icon,
      background: t.surfaceRaised,
      foreground: t.ink,
      border: t.border,
    );
  }
}

class _AnivioButton extends StatelessWidget {
  const _AnivioButton({
    required this.label,
    required this.onTap,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.border,
  });

  final String label;
  final VoidCallback? onTap;
  final String? icon;
  final Color background;
  final Color foreground;
  final Color? border;

  @override
  Widget build(BuildContext context) {
    // Genuine Apple glass button when Liquid Glass is on.
    if (nativeGlassActive) {
      return SizedBox(
        height: AnivioSizes.buttonHeight,
        child: NativeGlassButton(
          title: label,
          symbol: icon == null ? null : AnivioSfSymbols.names[icon],
          prominent: background == AnivioColors.accent,
          fontSize: 15,
          radius: AnivioRadius.button,
          label: label,
          onTap: onTap,
        ),
      );
    }
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: NativeGlassBackground(
          radius: AnivioRadius.button,
          crimsonTint: background == AnivioColors.accent,
          interactive: true,
          fallback: Container(
            height: AnivioSizes.buttonHeight,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: AnivioSpacing.md),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(AnivioRadius.button),
              border: border == null ? null : Border.all(color: border!),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  AnivioIcon(
                    icon!,
                    size: 20,
                    color: foreground,
                    filled: icon == 'play',
                  ),
                  const SizedBox(width: AnivioSpacing.sm),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioFonts.arabic,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: foreground,
                    ),
                  ),
                ),
              ],
            ),
          ),
          child: Container(
            height: AnivioSizes.buttonHeight,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: AnivioSpacing.md),
            decoration: BoxDecoration(
              // Crimson glass keeps identity; neutral glass clear.
              color: background == AnivioColors.accent
                  ? background.withValues(alpha: 0.55)
                  : background.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(AnivioRadius.button),
              border: border == null ? null : Border.all(color: border!),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  AnivioIcon(
                    icon!,
                    size: 20,
                    color: foreground,
                    filled: icon == 'play',
                  ),
                  const SizedBox(width: AnivioSpacing.sm),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioFonts.arabic,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: foreground,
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
}

/// The exact Apple switch: 51x31 track, 27 knob, 20 slide, 0.3s spring.
class AnivioAppleSwitch extends StatelessWidget {
  const AnivioAppleSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  /// What this switch controls, for assistive tech.
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([nativeGlassSupportedN, liquidGlassN]),
    builder: (context, _) => _build(context),
  );

  Widget _build(BuildContext context) {
    // One switch everywhere: Apple's own only while Liquid Glass is
    // active (same 51x31, crimson tint); glass off / Android / older
    // iOS all draw the identical metrics below. Previously iOS always
    // mounted the native switch even with glass off, so sizes and
    // colours differed screen to screen (Hamza's video).
    if (!kIsWeb && Platform.isIOS && nativeGlassActive) {
      return NativeAppleSwitch(
        value: value,
        onChanged: onChanged,
        label: semanticLabel,
      );
    }
    final offTrack = Theme.of(context).brightness == Brightness.light
        ? AnivioColors.lightGrab
        : AnivioColors.surfaceRaised;
    return Semantics(
      toggled: value,
      enabled: onChanged != null,
      label: semanticLabel,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      child: GestureDetector(
        onTap: onChanged == null ? null : () => onChanged!(!value),
        behavior: HitTestBehavior.opaque,
        // 44px hit height around the 31px track, painted size kept.
        child: SizedBox(
          width: AnivioSwitchMetrics.trackWidth,
          height: 44,
          child: Center(
            child: ExcludeSemantics(
              child: AnimatedContainer(
                duration: AnivioSwitchMetrics.duration,
                curve: AnivioSwitchMetrics.curve,
                width: AnivioSwitchMetrics.trackWidth,
                height: AnivioSwitchMetrics.trackHeight,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: value ? AnivioColors.accent : offTrack,
                  borderRadius: BorderRadius.circular(
                    AnivioSwitchMetrics.trackHeight / 2,
                  ),
                ),
                child: AnimatedAlign(
                  duration: AnivioSwitchMetrics.duration,
                  curve: AnivioSwitchMetrics.curve,
                  alignment: value
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  child: NativeGlassBackground(
                    radius: AnivioSwitchMetrics.knob / 2,
                    interactive: true,
                    fallback: Container(
                      width: AnivioSwitchMetrics.knob,
                      height: AnivioSwitchMetrics.knob,
                      decoration: const BoxDecoration(
                        color: Color(0xFFFFFFFF),
                        shape: BoxShape.circle,
                      ),
                    ),
                    child: Container(
                      width: AnivioSwitchMetrics.knob,
                      height: AnivioSwitchMetrics.knob,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFFFF).withValues(alpha: 0.35),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Small accent badge (spoiler cap, quality tier, status).
class AnivioBadge extends StatelessWidget {
  const AnivioBadge({super.key, required this.label, this.icon});

  final String label;
  final String? icon;

  @override
  Widget build(BuildContext context) {
    final fg = Theme.of(context).brightness == Brightness.light
        ? AnivioColors.accent
        : AnivioColors.accentSoft;
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          AnivioIcon(icon!, size: 14, color: fg),
          const SizedBox(width: AnivioSpacing.xs),
        ],
        Text(
          label,
          style: TextStyle(
            fontFamily: AnivioFonts.arabic,
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: fg,
          ),
        ),
      ],
    );
    return NativeGlassBackground(
      radius: 999,
      crimsonTint: true,
      fallback: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AnivioSpacing.md,
          vertical: AnivioSpacing.xs + 2,
        ),
        decoration: BoxDecoration(
          color: AnivioColors.accentTranslucent,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AnivioColors.accent.withValues(alpha: 0.4)),
        ),
        child: content,
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AnivioSpacing.md,
          vertical: AnivioSpacing.xs + 2,
        ),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AnivioColors.accent.withValues(alpha: 0.4)),
        ),
        child: content,
      ),
    );
  }
}
