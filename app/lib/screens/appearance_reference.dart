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
import 'package:material_ui/material_ui.dart' show Material, ThemeMode;

import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_motion.dart';
import '../data/app_state.dart' show themeModeN;
import '../data/nav_colour.dart';
import '../glass/app_glass.dart'
    show LiquidGlassSetting, liquidGlassN, liquidGlassStyleN;
import '../design/anivio_tokens.dart';
import '../design/anivio_design_system.dart';

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _rowRule => anivioTone(0xFF1E1E24);
Color get _rowInk => anivioTone(0xFFE8E5EA);
Color get _segTrackFill => anivioTone(0x57000000);
Color get _segLine => anivioTone(0x1FFFFFFF);
Color get _toggleOff => anivioTone(0x57787880);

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
const List<String> _glassStyles = ['خفيف', 'مشبع', 'انكسار']; // FakeGlass / Saturation+Rim / Shader

class ReferenceAppearanceScreen extends StatefulWidget {
  const ReferenceAppearanceScreen({super.key, this.onBack});

  /// The header's button goes back to the account screen; the screen reports it.
  final VoidCallback? onBack;

  @override
  State<ReferenceAppearanceScreen> createState() =>
      _ReferenceAppearanceScreenState();
}

class _ReferenceAppearanceScreenState extends State<ReferenceAppearanceScreen> {
  late bool _light = themeModeN.value == ThemeMode.light;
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
        color: AnivioColour.bg,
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

  /// .app-head: the back button, the title and the line under it.
  Widget _header() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Row(
        children: [
          AnivioPressable(
            onTap: widget.onBack,
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: _surface,
                shape: BoxShape.circle,
                border: Border.all(color: _surfaceBorder),
              ),
              child: Center(
                child: AnivioIcon(
                  'chevron-right',
                  size: 20,
                  color: AnivioColour.ink,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'المظهر',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'الوضع وزجاج Liquid Glass وكل ما يخص شكل التطبيق',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    height: 1.45,
                    color: AnivioColour.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// .menu: the flat card the three settings sit in.
  Widget _card({required List<Widget> children}) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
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
      padding: const EdgeInsets.all(16),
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

  /// .glass-note: the line that explains a setting.
  Widget _note(String text) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 9, 16, 16),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13,
          fontWeight: FontWeight.w400,
          height: 1.75,
          color: AnivioColour.muted,
        ),
      ),
    );
  }

  /// The track both segmented controls sit in.
  Widget _segTrack({required List<Widget> children, required double gap}) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 13, 16, 4),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _segTrackFill,
        borderRadius: BorderRadius.circular(AnivioShape.r_btn),
        border: Border.all(color: _segLine),
      ),
      child: Row(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(width: gap),
            Expanded(child: children[i]),
          ],
        ],
      ),
    );
  }

  /// One button inside a segmented control.
  Widget _segButton({
    required String label,
    String? icon,
    required bool on,
    required double minHeight,
    required double fontSize,
    VoidCallback? onTap,
  }) {
    return AnivioPressable(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: BoxConstraints(minHeight: minHeight),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          color: on ? AnivioColour.accent : anivioTone(0x00000000),
          borderRadius: BorderRadius.circular(AnivioShape.r_thumb),
          border: Border.all(
            color: on ? anivioTone(0x66FFFFFF) : anivioTone(0x00000000),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              AnivioIcon(
                icon,
                size: 18,
                color: on
                    ? (anivioLightMode
                          ? const Color(0xFFFFFFFF)
                          : AnivioColour.ink)
                    : AnivioColour.muted,
              ),
              const SizedBox(width: 8),
            ],
            Text(
              label,
              maxLines: 1,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: fontSize,
                fontWeight: FontWeight.w900,
                color: on ? anivioTone(0xFFFFFFFF) : AnivioColour.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The mode card: the label, the two-way segment and the note.
  Widget _themeCard() {
    return _card(
      children: [
        _row(icon: 'contrast', label: 'الوضع'),
        _segTrack(
          gap: 4,
          children: [
            _segButton(
              label: 'مظلم',
              icon: 'moon',
              on: !_light,
              minHeight: 44,
              fontSize: 14,
              onTap: () {
                setState(() => _light = false);
                themeModeN.value = ThemeMode.dark;
              },
            ),
            _segButton(
              label: 'فاتح',
              icon: 'sun',
              on: _light,
              minHeight: 44,
              fontSize: 14,
              onTap: () {
                setState(() => _light = true);
                themeModeN.value = ThemeMode.light;
              },
            ),
          ],
        ),
        _note(
          'الوضع المظلم هو هوية Anivio الأساسية. الوضع الفاتح يبدّل أسطح التطبيق '
          'كلها، والمشغّل وأغلفة الأعمال تبقى كما هي.',
        ),
      ],
    );
  }

  /// The Liquid Glass card: the toggle, the style segment and the note.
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
          child: _segTrack(
            gap: 4,
            children: [
              for (var i = 0; i < _glassStyles.length; i++)
                _segButton(
                  label: _glassStyles[i],
                  on: _glassStyle == i,
                  minHeight: 39,
                  fontSize: 13.5,
                  onTap: _glass
                      ? () {
                          setState(() => _glassStyle = i);
                          LiquidGlassSetting.save(style: i);
                        }
                      : null,
                ),
            ],
          ),
        ),
        _note(
          'مطفأ افتراضيًا — المظهر الأصلي داكن بأسطح صلبة وبدون أي زجاج أو توهج. '
          'شغّله إن حبّيت، والنمط يغيّر قوة الزجاج في التطبيق كله.',
        ),
      ],
    );
  }

  /// .toggle: 51x31 track with a 27px white knob.
  Widget _toggle(bool on) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      width: 51,
      height: 31,
      decoration: BoxDecoration(
        color: on ? AnivioColour.accent : _toggleOff,
        borderRadius: BorderRadius.circular(999),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        alignment: on
            ? AlignmentDirectional.centerStart
            : AlignmentDirectional.centerEnd,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Container(
            width: 27,
            height: 27,
            decoration: BoxDecoration(
              color: anivioTone(0xFFFFFFFF),
              shape: BoxShape.circle,
              border: Border.all(color: anivioKnobRim),
            ),
          ),
        ),
      ),
    );
  }

  /// The bottom-bar colour card: the value row, the four swatches and the note.
  Widget _navColourCard() {
    return _card(
      children: [
        _row(
          icon: 'panel-bottom',
          label: 'لون الشريط السفلي',
          value: _navColours[_nav].$2,
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(16, 13, 16, 4),
          child: Row(
            children: [
              for (var i = 0; i < _navColours.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                Expanded(child: _navSwatch(i)),
              ],
            ],
          ),
        ),
        _note(
          'الافتراضي أسود صلب معتم بلا شفافية. غيّره متى ما حبّيت — زجاجي، داكن، '
          'أسود صلب، أو قرمزي Anivio — ويتغيّر في كل الصفحات فورًا.',
        ),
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
