import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The bottom bar's colour, chosen in Appearance.
///
/// The bar itself is approved and shared: its height, its tabs, its icons and
/// its lens do not change here. Only the surface behind them does, which is
/// what the appearance screen offers. Colours are flat fills standing in for
/// the reference's gradients, sampled from its own render.
enum NavColour { glass, dark, black, crimson }

/// The one value every bar reads. The approved default is solid black with
/// the glass off; `glass` is only ever a choice the user made in Appearance.
final ValueNotifier<NavColour> navColourN =
    ValueNotifier<NavColour>(NavColour.black);

/// The four swatch colours the Appearance screen already shows, and the only
/// colours the bar takes from this setting. They are that screen's own values,
/// approved on Dec 13; nothing new is introduced here and the token file is
/// untouched. `glass` has no flat fill: the bar shows its frosted surface
/// when Liquid Glass is on, and solid black while it is off.
const Color navSwatchGlass = Color(0xFF5A5A5C);
const Color navSwatchDark = Color(0xFF232327);
const Color navSwatchBlack = Color(0xFF000000);
const Color navSwatchCrimson = Color(0xFF9F1239);

/// The surface behind the bar's tabs for a choice, or null for the bar's own.
Color? navBarFill(NavColour c) => switch (c) {
      NavColour.glass => null,
      NavColour.dark => navSwatchDark,
      NavColour.black => navSwatchBlack,
      NavColour.crimson => navSwatchCrimson,
    };

/// Remembers the choice on the device, next to the rest of the small settings.
class NavColourSetting {
  static const String key = 'nav_colour';

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getString(key);
      if (v == null) {
        navColourN.value = NavColour.black; // new-install default
        return;
      }
      navColourN.value = NavColour.values.firstWhere(
        (c) => c.name == v,
        orElse: () => NavColour.black,
      );
    } catch (_) {
      // No store on this platform: the bar keeps the look it already has.
    }
  }

  static Future<void> save(NavColour c) async {
    navColourN.value = c;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(key, c.name);
    } catch (_) {}
  }
}
