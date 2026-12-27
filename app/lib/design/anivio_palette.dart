// The light appearance, applied to the reference screens.
//
// Why a palette switch instead of Theme.of(context) everywhere: the
// screens were rebuilt from the approved preview with its colours as
// constants (AnivioColour.*, per-screen _surface/_ink/… and inline
// literals). Threading a BuildContext palette through ~30 screens
// would mean rewriting every const style in the app. Instead the
// colour tokens themselves resolve through [anivioTone]: in dark
// mode it returns the exact approved value, in light mode the
// approved light counterpart. The MaterialApp rebuilds the whole
// tree when the theme mode changes, so every screen re-reads its
// colours in the new mode. Player, reader, posters and the capsule
// bar do not go through here — they stay as approved in both modes
// (the bar's own rule lives in glass_tab_bar.dart).
//
// Light values mirror assets/design_tokens.json -> color.light;
// test/design_tokens_test.dart fails on drift.
import 'dart:ui' show Color;

/// True while the app is in its light appearance. Set by the app
/// shell from the resolved theme mode before children build; the
/// default is dark, the approved identity.
bool anivioLightMode = false;

/// Approved light tokens (design_tokens.json -> color.light).
abstract final class AnivioLight {
  static const background = Color(0xFFF6F3EE);
  static const surface = Color(0xFFFFFFFF);
  static const surfaceRaised = Color(0xFFEFE9EC);
  static const card = Color(0xFFFFFFFF);
  static const sheet = Color(0xFFFFFFFF);
  static const ink = Color(0xFF15151B);
  static const muted = Color(0xFF5D545F);
  static const faint = Color(0xFF948C96);
  static const line = Color(0xFFE3D8DE);
  static const grab = Color(0xFFC9BFC6);
  static const selectedFill = Color(0xFFFDECEF);
}

/// Explicit light counterparts for the dark neutrals the screens
/// actually use, keyed by RGB. Surfaces become white/raised, text
/// becomes ink/muted, lines become the light line — the preview's
/// light design, not a mechanical inversion. Saturated brand
/// colours (crimson, gold, ok-green, avatar/genre hues) are absent
/// on purpose: they stay themselves in both modes.
const Map<int, int> _lightRgb = {
  0x050505: 0xF6F3EE, // bg
  0x0C0C0F: 0xEFE9EC, // checkbox at rest
  0x101013: 0xFFFFFF, // panel
  0x121218: 0xFFFFFF, // sheet
  0x141418: 0xFFFFFF, // card / field
  0x15151A: 0xFFFFFF, // sheet fill
  0x17171C: 0xEFE9EC, // panel2
  0x18181E: 0xFFFFFF, // sheet (alpha kept)
  0x1D1D23: 0xEFE9EC, // pill / toast
  0x1E1E24: 0xECE4E9, // row divider
  0x232329: 0xE3D8DE, // line
  0x26262E: 0xE3D8DE, // border
  0x2A2A31: 0xCFC3CB, // progress track (must read on white/bg)
  0x2E2E37: 0xD8CCD3, // pill border
  0x3A3A44: 0xCFC3CB, // control border
  0x3C3C45: 0xC9BFC6, // grab handle
  0x6F6B75: 0x948C96, // faint
  0x8F8B96: 0x6E6872, // nav faint text
  0xA7A3AB: 0x5D545F, // muted
  0xCBD5E1: 0x5D545F, // pale slate text -> muted
  0xCFCCD2: 0x4A464E, // secondary ink
  0xD8D4DA: 0x5D545F, // read-notification ink -> muted
  0xD9D4DC: 0x3A363E, // strong secondary ink
  0xDDD9DE: 0x3A363E, // unselected option / legend ink
  0xE4E4E7: 0xEFE9EC, // pale app-icon tile -> surfaceRaised
  0xE3DFE5: 0x2E2A30, // post body
  0xE6CDD4: 0x6E2438, // live body (pink-tinted ink)
  0xE8E5EA: 0x23232B, // row ink
  0xF3D9DF: 0x7F1D2D, // note ink
  0xF5F3F4: 0x15151B, // ink
  0xFB7185: 0xE11D48, // accent2 text -> accent on light
  0xF9A8C9: 0xE11D48, // pink highlight text -> accent on light
  0x2A1219: 0xFDECEF, // selected row (crimson wash)
  0x1E1218: 0xFDF0F2, // live fill (crimson wash)
  0x3A1420: 0xF6DCE2, // danger-off fill
  0x8A5A68: 0x9C3A54, // danger-off ink
  // Status hues used as text/icons: the dark-mode amber and green
  // wash out on white, so light mode takes their deep counterparts.
  // As fills (avatar/genre hues) the deep versions carry white text
  // better too.
  0xFBBF24: 0xB45309, // warn amber text -> deep amber
  0x34D399: 0x047857, // ok green text -> deep green
  0x4ADE80: 0x047857, // classification green -> deep green
  0xF87171: 0xB91C1C, // classification red -> deep red
};

/// Foreground that is pure white in the approved dark appearance
/// (byte-identical there) and ink in light mode.
///
/// For the places that hardcoded white on a *neutral* surface — a
/// header icon button, a toast pill, a selected row whose fill
/// becomes a pale crimson wash in light mode. [anivioTone] cannot
/// express this: opaque white must stay white for text on crimson,
/// posters and the Google button, so the neutral-surface cases name
/// themselves through here instead.
Color get anivioWhiteInDark =>
    anivioLightMode ? AnivioLight.ink : const Color(0xFFFFFFFF);

/// Rim for a white toggle knob: invisible in dark mode (the approved
/// knob has no border there), a hairline of ink in light mode so the
/// knob does not blend into the pale off-track.
Color get anivioKnobRim => anivioLightMode
    ? AnivioLight.ink.withValues(alpha: 0.16)
    : const Color(0x00000000);

/// Resolve one approved dark colour for the current appearance.
/// Dark mode returns it untouched, byte for byte.
Color anivioTone(int argb) {
  if (!anivioLightMode) return Color(argb);
  final a = (argb >> 24) & 0xFF;
  if (a == 0) return Color(argb);
  final rgb = argb & 0xFFFFFF;
  final r = (rgb >> 16) & 0xFF;
  final g = (rgb >> 8) & 0xFF;
  final b = rgb & 0xFF;

  // Translucent white is a border/fill/highlight on dark surfaces:
  // on light it becomes translucent ink, softer than the original
  // alpha so hairlines stay hairlines — but never below ~14% ink:
  // the weakest dark hairlines/tracks (8–12% white) scaled by 0.6
  // landed at 5–7% ink and vanished on the light background.
  // Near-opaque white (the Google button, text on crimson/posters)
  // stays white.
  if (rgb == 0xFFFFFF) {
    if (a >= 0xF0) return Color(argb);
    final scaled = (a / 255) * 0.6;
    // The floor covers border/track-strength whites (>= ~7%); the
    // faintest gradient fade stops below that keep fading out
    // instead of ending on a visible ink edge.
    return AnivioLight.ink.withValues(
      alpha: a >= 0x12 && scaled < 0.14 ? 0.14 : scaled,
    );
  }
  // Translucent black: strong alpha is a scrim or poster shade and
  // stays; weak alpha is a track/fill and softens on light.
  if (rgb == 0x000000) {
    if (a >= 0x80) return Color(argb);
    return Color.fromARGB((a * 0.45).round(), 0, 0, 0);
  }
  // Near-black translucent shades sit over posters/banners, which
  // stay as approved in both modes.
  if (a < 0xFF && r <= 0x0E && g <= 0x0E && b <= 0x0E) {
    return Color(argb);
  }

  final mapped = _lightRgb[rgb];
  if (mapped != null) return Color((a << 24) | mapped);

  // Fallback for neutrals not in the table: invert lightness,
  // keep hue. Saturated colours keep themselves; very light
  // neutrals (app-icon tiles, white surfaces) stay light.
  final maxC = [r, g, b].reduce((x, y) => x > y ? x : y) / 255;
  final minC = [r, g, b].reduce((x, y) => x < y ? x : y) / 255;
  final lightness = (maxC + minC) / 2;
  final delta = maxC - minC;
  final saturation = delta == 0
      ? 0.0
      : delta / (1 - (2 * lightness - 1).abs()).clamp(0.001, 1.0);
  if (saturation > 0.35) return Color(argb);
  if (lightness > 0.85) return Color(argb);
  int inv(int v) => (255 - v).clamp(0, 255);
  // Pull the inverted neutral slightly toward the warm light
  // background so it does not read blue-grey on it.
  final ir = inv(r), ig = inv(g), ib = inv(b);
  final warm = ((ir + 0xF6) ~/ 2, (ig + 0xF3) ~/ 2, (ib + 0xEE) ~/ 2);
  final useWarm = lightness < 0.25;
  return Color.fromARGB(
    a,
    useWarm ? warm.$1 : ir,
    useWarm ? warm.$2 : ig,
    useWarm ? warm.$3 : ib,
  );
}
