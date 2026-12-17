// App theme entry point. Values and construction live in the Dart
// Design System (lib/design/anivio_design_system.dart), which mirrors
// assets/design_tokens.json — the single source of values. This file
// only keeps the historical AppColors/AppTheme names working.
import 'package:material_ui/material_ui.dart';

import '../design/anivio_design_system.dart';

/// Brand colors from the Anivio logo: crimson sun, near-black, warm paper.
class AppColors {
  static const crimson = AnivioColors.accent;
  // Historical lighter crimson kept verbatim (design unchanged); the
  // approved soft accent token is AnivioColors.accentSoft (#FB7185).
  static const crimsonLight = Color(0xFFFB4B63);
  static const darkBg = AnivioColors.background;
  static const lightBg = AnivioColors.lightBackground;
  static const lightInk = AnivioColors.lightInk;
}

class AppTheme {
  static ThemeData dark(String font) => anivioDarkTheme(font);
  static ThemeData light(String font) => anivioLightTheme(font);
}
