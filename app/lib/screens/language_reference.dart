// The language settings screen, rebuilt from the design reference.
//
// Reference: docs/design/settings/language.html ("Anivio — اللغة"). One screen
// in two languages: the interface language menu, the preferred subtitle
// order and the manga content language, with the copy
// and the page direction swapping between Arabic and English.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own paths,
// kept file-local because this page's set is not the shared Lucide sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the panel
// border #26262e, the row rule #232329, the row text #e8e5ea, the selected
// row's rgba(225,29,72,.14), and the toast's #1d1d23 / #2e2e37.
//
// The three standing rules hold for the surfaces: flat fills, no dark outer
// shadow, no crimson glow of their own. The page's three radial gradients are
// the one exception, approved on the delete-account screen.
//
// The bottom bar is the brief's locked one, drawn as the screens before this
// draw it, with its labels in the language the screen is showing.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';
import '../data/prefs.dart' show Prefs;

// From the reference CSS.
Color get _line => anivioTone(0xFF26262E); // --line on this page
Color get _rowInk => anivioTone(0xFFE8E5EA);
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _selected => anivioTone(0x24E11D48); // rgba(225,29,72,.14)
Color get _toastFill => anivioTone(0xFF1D1D23);
Color get _toastLine => anivioTone(0xFF2E2E37);

const Color _white = Color(0xFFFFFFFF);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => AnivioColour.faint;

/// The reference's icon markup, exactly as its own ICONS table writes it.
abstract final class _Ic {
  static const chevronRight = '<path d="m9 18 6-6-6-6"/>';
  static const chevronLeft = '<path d="m15 18-6-6 6-6"/>';
  static const check = '<path d="M20 6 9 17l-5-5"/>';
  static const languages =
      '<path d="m5 8 6 6"/><path d="m4 14 6-6 2-3"/>'
      '<path d="M2 5h12"/><path d="M7 2h1"/><path d="m22 22-5-10-5 10"/>'
      '<path d="M14 18h6"/>';
  // The bar's five glyphs, from this page's own markup.
}

/// The reference's own copy, both languages, in its own order.
class _Copy {
  const _Copy({
    required this.dir,
    required this.title,
    required this.uiHead,
    required this.arName,
    required this.arSub,
    required this.enName,
    required this.enSub,
    required this.arLabel,
    required this.enLabel,
    required this.toastUi,
    required this.tabs,
  });

  final TextDirection dir;
  final String title;
  final String uiHead;
  final String arName;
  final String arSub;
  final String enName;
  final String enSub;
  final String arLabel;
  final String enLabel;
  final String toastUi;
  final List<String> tabs;

  String labelOf(String code) => code == 'ar' ? arLabel : enLabel;

  static const ar = _Copy(
    dir: TextDirection.rtl,
    title: 'اللغة',
    uiHead: 'لغة الواجهة',
    arName: 'العربية',
    arSub: 'واجهة عربية — من اليمين لليسار',
    enName: 'English',
    enSub: 'قريباً — الواجهة العربية حالياً',
    arLabel: 'العربية',
    enLabel: 'English',
    toastUi: 'لغة الواجهة: العربية',
    tabs: ['الرئيسية', 'الموسم', 'المجتمع', 'مكتبتي', 'المزيد'],
  );

  static const en = _Copy(
    dir: TextDirection.ltr,
    title: 'Language',
    uiHead: 'Interface language',
    arName: 'العربية',
    arSub: 'Arabic interface — right to left',
    enName: 'English',
    enSub: 'English interface — left to right',
    arLabel: 'Arabic',
    enLabel: 'English',
    toastUi: 'Interface language: English',
    tabs: ['Home', 'Season', 'Community', 'Library', 'More'],
  );
}

/// The language settings screen.
class ReferenceLanguageScreen extends StatefulWidget {
  const ReferenceLanguageScreen({super.key, this.onBack, this.onLocaleChanged});

  /// Called by the round back button; the shell pops the route.
  final VoidCallback? onBack;

  /// Applies the chosen interface language app-wide (main sets the
  /// locale and persists it). Null in isolated previews/tests, where
  /// the choice is still persisted through Prefs.
  final ValueChanged<String>? onLocaleChanged;

  @override
  State<ReferenceLanguageScreen> createState() =>
      _ReferenceLanguageScreenState();
}

class _ReferenceLanguageScreenState extends State<ReferenceLanguageScreen> {
  // Arabic is the only interface language that exists; English is
  // shown disabled («قريباً») until a real translation ships, and a
  // stored 'en' from the old option is reset to Arabic.
  String _ui = 'ar';

  @override
  void initState() {
    super.initState();
    if (Prefs.locale != 'ar') {
      Prefs.saveLocale('ar');
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => widget.onLocaleChanged?.call('ar'),
      );
    }
  }

  String? _toast;
  Timer? _toastTimer;

  _Copy get _t => _ui == 'ar' ? _Copy.ar : _Copy.en;

  @override
  void dispose() {
    _toastTimer?.cancel();
    super.dispose();
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(milliseconds: 2300), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _setUi(String code) {
    if (_ui == code) return;
    setState(() => _ui = code);
    Prefs.saveLocale(code);
    widget.onLocaleChanged?.call(code);
    _showToast(_t.toastUi);
  }

  @override
  Widget build(BuildContext context) {
    final t = _t;
    return Directionality(
      textDirection: t.dir,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            // The reference's three radial gradients, as on the screens before
            // this one.
            const Positioned.fill(child: _PageGlow()),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: SingleChildScrollView(
                  // .screen: padding 10px 18px 112px.
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 172),
                  child: _body(t),
                ),
              ),
            ),
            PositionedDirectional(
              start: 0,
              end: 0,
              bottom: 170,
              child: _toastPill(),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- builders --

  Widget _body(_Copy t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(t),
        _menu(
          t,
          headIcon: _Ic.languages,
          head: t.uiHead,
          val: t.labelOf(_ui),
          opts: [
            _opt(
              t,
              selected: _ui == 'ar',
              name: t.arName,
              sub: t.arSub,
              onTap: () => _setUi('ar'),
            ),
            Opacity(
              opacity: 0.45,
              child: _opt(
                t,
                selected: false,
                name: t.enName,
                sub: t.enSub,
                onTap: () {},
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// .app-head: this page's head is a panel of its own, with the round back
  /// button and the title beside it.
  Widget _appHead(_Copy t) {
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 8, 0, 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AnivioColour.panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: widget.onBack ?? () {},
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AnivioColour.panel2,
                shape: BoxShape.circle,
                border: Border.all(color: _line),
              ),
              child: _RefIcon(
                t.dir == TextDirection.rtl ? _Ic.chevronRight : _Ic.chevronLeft,
                size: 21,
                color: anivioWhiteInDark,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              t.title,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 22,
                fontWeight: FontWeight.w900,
                height: 1.35,
                color: _ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .menu: a caption row with its value, the rows, then the quiet note.
  Widget _menu(
    _Copy t, {
    required String headIcon,
    required String head,
    required String val,
    String? note,
    required List<Widget> opts,
    bool first = false,
  }) {
    return Container(
      margin: EdgeInsets.only(top: first ? 0 : 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AnivioColour.panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // .menu-head
          Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              children: [
                _RefIcon(headIcon, size: 20, color: _accent2),
                const SizedBox(width: 13),
                Expanded(
                  child: Text(
                    head,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      height: 18 / 15,
                      color: _rowInk,
                    ),
                  ),
                ),
                const SizedBox(width: 13),
                Text(
                  val,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    height: 16 / 13,
                    color: _faint,
                  ),
                ),
              ],
            ),
          ),
          // .opt-list
          Padding(
            padding: EdgeInsets.fromLTRB(8, 6, 8, note == null ? 16 : 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < opts.length; i++) ...[
                  if (i > 0) const SizedBox(height: 4),
                  opts[i],
                ],
              ],
            ),
          ),
          // .menu-note
          if (note != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Text(
                note,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13,
                  height: 1.75,
                  color: _muted,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// .opt: the row with its name, its line and the round check that fills in.
  Widget _opt(
    _Copy t, {
    required bool selected,
    required String name,
    required String sub,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        decoration: BoxDecoration(
          color: selected ? _selected : null,
          borderRadius: BorderRadius.circular(AnivioShape.r_row),
        ),
        child: Row(
          children: [
            Expanded(child: _optMain(name, sub)),
            const SizedBox(width: 13),
            // .check
            Opacity(
              opacity: selected ? 1 : 0,
              child: Container(
                width: 26,
                height: 26,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: _accent,
                  shape: BoxShape.circle,
                ),
                child: _RefIcon(_Ic.check, size: 15, color: _white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// .opt-main: the row's name with its line under it.
  Widget _optMain(String name, String sub) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 15,
            fontWeight: FontWeight.w800,
            height: 18 / 15,
            color: _rowInk,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          sub,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            height: 15 / 12.5,
            color: _muted,
          ),
        ),
      ],
    );
  }

  /// .toast: the pill above the bar that confirms the last change.
  Widget _toastPill() {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _toast == null ? 0 : 1,
        duration: const Duration(milliseconds: 300),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
              decoration: BoxDecoration(
                color: _toastFill,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: _toastLine),
              ),
              child: Text(
                _toast ?? '',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                  color: anivioWhiteInDark,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One icon from the reference's own path table.
class _RefIcon extends StatelessWidget {
  const _RefIcon(this.inner, {required this.size, required this.color});

  final String inner;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" '
      'stroke="currentColor" stroke-width="2" stroke-linecap="round" '
      'stroke-linejoin="round">$inner</svg>',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

/// One CSS radial gradient over the given area: an ellipse of the given radii
/// at the given fraction, fading out at [stop].
void _paintGlow(
  Canvas canvas,
  Size s,
  double cx,
  double cy,
  double rx,
  double ry,
  Color colour,
  double stop,
) {
  final sy = ry / rx;
  final centre = Offset(cx * s.width, cy * s.height / sy);
  final matrix = Matrix4.diagonal3Values(1, sy, 1).storage;
  final paint = Paint()
    ..shader = ui.Gradient.radial(
      centre,
      rx,
      [colour, colour.withValues(alpha: 0)],
      [0, stop],
      TileMode.clamp,
      matrix,
    );
  canvas.drawRect(Offset.zero & Size(s.width, s.height * sy), paint);
}

/// The reference's page glow: three elliptical radial gradients over the base
/// colour, at the sizes and alphas its own `.phone` rule states.
class _PageGlow extends StatelessWidget {
  const _PageGlow();

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(painter: _PageGlowPainter());
}

class _PageGlowPainter extends CustomPainter {
  const _PageGlowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    _paintGlow(
      canvas,
      size,
      0.92,
      -0.04,
      430,
      300,
      _accent.withValues(alpha: .26),
      .64,
    );
    canvas.restore();
    canvas.save();
    _paintGlow(
      canvas,
      size,
      -0.14,
      0.46,
      360,
      330,
      _accent.withValues(alpha: .12),
      .64,
    );
    canvas.restore();
    canvas.save();
    _paintGlow(
      canvas,
      size,
      1.08,
      0.98,
      440,
      360,
      _accent2.withValues(alpha: .15),
      .64,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PageGlowPainter old) => false;
}
