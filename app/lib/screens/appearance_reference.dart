// Appearance, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main), <section data-screen="appearance">,
// rendered at 402x874. Tokens: app/lib/design/anivio_tokens.dart. Icons:
// app/lib/design/anivio_icons.dart.
//
// The reference's phone carries `glass-off`, so the header and the three cards
// are the flat fallback: #141418 with a #26262e border at radius 22. The three
// standing rules hold: the reference's gradients are gone (the four bottom-bar
// swatches and the selected swatch tile each keep one flat colour sampled from
// its own rendered pixels), its dark outer shadows are gone, and the crimson
// glow behind a selected segment is gone, so a selected segment is a flat fill.
//
// The theme segment, the Liquid Glass toggle and the bottom-bar colour grid all
// work and persist: light/dark writes the app's themeModeN (Prefs remembers
// it), the glass toggle and style write LiquidGlassSetting (the bar reads
// them), and the bar colour writes NavColourSetting. Switching the glass off
// dims its segment to 36% and disables it, as the reference does. Picking the
// glassy bar colour also turns Liquid Glass on, so the choice is visible.
//
// Scope: the appearance section only. It has no bottom navigation in the
// reference, so none is built here; the section keeps its own bottom padding.
import 'package:flutter/widgets.dart';

import '../glass/native_glass.dart';
import '../glass/glass_segmented.dart' show GlassSegmented;

import '../design/anivio_design_system.dart' show AnivioAppleSwitch;

import 'package:material_ui/material_ui.dart' show Material, ThemeMode;

import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_motion.dart';
import '../data/app_state.dart' show themeModeN;
import '../data/nav_colour.dart';
import '../glass/app_glass.dart'
    show LiquidGlassSetting, liquidGlassN, liquidGlassStyleN;
import '../design/anivio_tokens.dart';

Color get _rowRule => anivioTone(0xFF1E1E24);
Color get _rowInk => anivioTone(0xFFE8E5EA);
Color get _segLine => anivioTone(0x1FFFFFFF);

/// Flat stand-ins for the reference's gradients, sampled from its own render.
const Color _swGlass = navSwatchGlass;
const Color _swDark = navSwatchDark;
const Color _swBlack = navSwatchBlack;
const Color _swCrimson = navSwatchCrimson;
const Color _swInner = Color(0xFFDC4C67);
Color get _navSelected => anivioTone(0xFF2A1219);

/// The four bottom-bar colours, in the reference's own order.
const List<(String, String, Color)> _navColours = [
  ('glass', 'زجاجي', _swGlass),
  ('dark', 'داكن', _swDark),
  ('black', 'أسود صلب', _swBlack),
  ('crimson', 'قرمزي', _swCrimson),
];

/// The three glass styles, in the reference's own order.
const List<String> _glassStyles = [
  'خفيف',
  'مشبع',
  'انكسار',
]; // FakeGlass / Saturation+Rim / Shader

class ReferenceAppearanceScreen extends StatefulWidget {
  const ReferenceAppearanceScreen({super.key, this.onBack});

  /// The header's button goes back to the account screen; the screen reports it.
  final VoidCallback? onBack;

  @override
  State<ReferenceAppearanceScreen> createState() =>
      _ReferenceAppearanceScreenState();
}

class _ReferenceAppearanceScreenState extends State<ReferenceAppearanceScreen> {
  late ThemeMode _mode = themeModeN.value;
  late bool _glass = liquidGlassN.value;
  late int _glassStyle = liquidGlassStyleN.value;

  /// The bar's colour is the app's, not this screen's: it is read here and
  /// written to the one shared setting the bar listens to.
  late int _nav = navColourN.value.index;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 122),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [_header(), _themeCard(), _glassCard(), _navColourCard()],
          ),
        ),
      ),
    );
  }

  /// .app-head: the back button and the title.
  Widget _header() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          GlassCircleButton(
            onTap: widget.onBack,
            symbol: 'chevron.right',
            label: 'رجوع',
            fallback: AnivioPressable(
              onTap: widget.onBack,
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: AnivioIcon(
                    'chevron-right',
                    size: 20,
                    color: AnivioColour.ink,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'المظهر',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 22,
                fontWeight: FontWeight.w900,
                height: 1.35,
                color: AnivioColour.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .menu: the three settings directly on the background.
  Widget _card({required List<Widget> children}) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// A `.menu > button` row: the icon, the label, and whatever trails it.
  Widget _row({
    required String icon,
    required String label,
    String? value,
    Widget? trailing,
    double minHeight = 58,
    bool rule = true,
    VoidCallback? onTap,
  }) {
    final row = Container(
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: rule ? Border(bottom: BorderSide(color: _rowRule)) : null,
      ),
      child: Row(
        children: [
          AnivioIcon(icon, size: 20, color: AnivioColour.accent2),
          const SizedBox(width: 13),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: _rowInk,
              ),
            ),
          ),
          if (value != null)
            Text(
              value,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AnivioColour.faint,
              ),
            ),
          ?trailing,
        ],
      ),
    );
    if (onTap == null) return row;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: row,
    );
  }

  /// The mode card: the label and the two-way segment.
  Widget _themeCard() {
    return _card(
      children: [
        _row(icon: 'contrast', label: 'الوضع'),
        Padding(
          padding: const EdgeInsets.only(top: 13, bottom: 4),
          child: GlassSegmented(
            labels: const ['مظلم', 'فاتح', 'تلقائي'],
            selected: switch (_mode) {
              ThemeMode.dark => 0,
              ThemeMode.light => 1,
              ThemeMode.system => 2,
            },
            height: 48,
            fontSize: 14,
            onPick: (i) {
              final mode = [
                ThemeMode.dark,
                ThemeMode.light,
                ThemeMode.system,
              ][i];
              setState(() => _mode = mode);
              themeModeN.value = mode;
            },
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  /// The Liquid Glass card: the toggle and the style segment.
  Widget _glassCard() {
    return _card(
      children: [
        // The whole row toggles, not just the switch, like the toggle rows
        // in Playback & Quality.
        _row(
          icon: 'layers',
          label: 'زجاج Liquid Glass',
          minHeight: 64,
          onTap: () {
            setState(() => _glass = !_glass);
            LiquidGlassSetting.save(on: _glass);
          },
          trailing: _toggle(_glass),
        ),
        // The reference dims the style segment to 36% while the glass is off.
        Opacity(
          opacity: _glass ? 1 : 0.36,
          child: Padding(
            padding: const EdgeInsets.only(top: 13, bottom: 4),
            child: GlassSegmented(
              labels: _glassStyles,
              selected: _glassStyle,
              height: 44,
              fontSize: 13.5,
              // Opacity alone does not dim a native platform view;
              // enabled makes UISegmentedControl dim itself.
              enabled: _glass,
              onPick: _glass
                  ? (i) {
                      setState(() => _glassStyle = i);
                      LiquidGlassSetting.save(style: i);
                    }
                  : (_) {},
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  /// .toggle: 51x31 track with a 27px white knob.
  Widget _toggle(bool on) => AnivioAppleSwitch(
    value: on,
    semanticLabel: 'زجاج Liquid Glass',
    onChanged: (v) {
      setState(() => _glass = v);
      LiquidGlassSetting.save(on: v);
    },
  );

  /// The bottom-bar colour card: the value row and the four swatches.
  Widget _navColourCard() {
    return _card(
      children: [
        _row(
          icon: 'panel-bottom',
          label: 'لون الشريط السفلي',
          value: _navColours[_nav].$2,
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(0, 13, 0, 4),
          child: Row(
            children: [
              for (var i = 0; i < _navColours.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: _navSwatch(i)),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  /// One swatch tile: the bar preview over its label.
  Widget _navSwatch(int i) {
    final on = _nav == i;
    final (_, label, fill) = _navColours[i];
    return AnivioPressable(
      onTap: () {
        setState(() => _nav = i);
        NavColourSetting.save(NavColour.values[i]);
        // The glassy colour only shows with Liquid Glass on.
        if (NavColour.values[i] == NavColour.glass && !_glass) {
          setState(() => _glass = true);
          LiquidGlassSetting.save(on: true);
        }
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 66),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
        decoration: BoxDecoration(
          color: on ? _navSelected : anivioTone(0x42000000),
          borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          border: Border.all(color: on ? anivioTone(0xA6FB7185) : _segLine),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 44,
              height: 18,
              decoration: BoxDecoration(
                color: fill,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: anivioTone(0x47FFFFFF)),
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: 5),
                  child: Container(
                    width: 16,
                    height: 10,
                    decoration: BoxDecoration(
                      color: _swInner,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                color: on ? anivioWhiteInDark : AnivioColour.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
