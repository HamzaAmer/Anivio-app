// The language settings screen, rebuilt from the design reference.
//
// Reference: docs/design/settings/language.html ("Anivio — اللغة"). One screen
// in two languages: the interface language menu, the note about anime titles,
// the preferred subtitle order and the manga content language, with the copy
// and the page direction swapping between Arabic and English.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own paths,
// kept file-local because this page's set is not the shared Lucide sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the panel
// border #26262e, the row rule #232329, the row text #e8e5ea, the selected
// row's rgba(225,29,72,.14), the titles note's gradient and border, its copy
// colour #e6cdd4, its example chip's fills, and the toast's #1d1d23 / #2e2e37.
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

// From the reference CSS.
Color get _line => anivioTone(0xFF26262E); // --line on this page
Color get _lineSoft => anivioTone(0xFF232329); // --line-soft
Color get _rowInk => anivioTone(0xFFE8E5EA);
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _selected => anivioTone(0x24E11D48); // rgba(225,29,72,.14)
Color get _noteInk => anivioTone(0xFFE6CDD4);
Color get _noteLine => anivioTone(0x61E11D48); // rgba(225,29,72,.38)
Color get _chipFill => anivioTone(0x57000000); // rgba(0,0,0,.34)
Color get _chipLine => anivioTone(0x24FFFFFF); // rgba(255,255,255,.14)
Color get _toastFill => anivioTone(0xFF1D1D23);
Color get _toastLine => anivioTone(0xFF2E2E37);
Color get _navFaint => anivioTone(0xFF8F8B96);
const Color _white = Color(0xFFFFFFFF);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => AnivioColour.faint;

/// The reference's icon markup, exactly as its own ICONS table writes it.
abstract final class _Ic {
  static const chevronRight = '<path d="m9 18 6-6-6-6"/>';
  static const chevronLeft = '<path d="m15 18-6-6 6-6"/>';
  static const chevronUp = '<path d="m18 15-6-6-6 6"/>';
  static const check = '<path d="M20 6 9 17l-5-5"/>';
  static const languages = '<path d="m5 8 6 6"/><path d="m4 14 6-6 2-3"/>'
      '<path d="M2 5h12"/><path d="M7 2h1"/><path d="m22 22-5-10-5 10"/>'
      '<path d="M14 18h6"/>';
  static const captions = '<rect x="2" y="5" width="20" height="14" rx="2"/>'
      '<path d="M7 15h4M15 15h2M7 11h2M13 11h4"/>';
  static const bookOpen = '<path d="M12 7v14"/>'
      '<path d="M3 18a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1h5a4 4 0 0 1 4 4 4 4 0 0 1 '
      '4-4h5a1 1 0 0 1 1 1v13a1 1 0 0 1-1 1h-6a3 3 0 0 0-3 3 3 3 0 0 0-3-3z"/>';
  static const info = '<circle cx="12" cy="12" r="10"/>'
      '<path d="M12 16v-4"/><path d="M12 8h.01"/>';
  // The bar's five glyphs, from this page's own markup.
  static const house = '<path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'
      '<path d="M9 22V12h6v10"/>';
  static const calendar = '<rect x="3" y="4" width="18" height="18" rx="2"/>'
      '<path d="M16 2v4M8 2v4M3 10h18"/>';
  static const users = '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/>'
      '<circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/>'
      '<path d="M16 3.13a4 4 0 0 1 0 7.75"/>';
  static const bookmark = '<path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/>';
  static const ellipsis =
      '<circle cx="5" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="19" cy="12" r="1.6" fill="currentColor" stroke="none"/>';
}

/// The reference's own copy, both languages, in its own order.
class _Copy {
  const _Copy({
    required this.dir,
    required this.title,
    required this.sub,
    required this.uiHead,
    required this.uiNote,
    required this.arName,
    required this.arSub,
    required this.enName,
    required this.enSub,
    required this.titlesNote,
    required this.subHead,
    required this.subNote,
    required this.first,
    required this.second,
    required this.promote,
    required this.contentHead,
    required this.contentNote,
    required this.arContent,
    required this.enContent,
    required this.arLabel,
    required this.enLabel,
    required this.toastUi,
    required this.toastSubPrefix,
    required this.toastContentPrefix,
    required this.tabs,
  });

  final TextDirection dir;
  final String title;
  final String sub;
  final String uiHead;
  final String uiNote;
  final String arName;
  final String arSub;
  final String enName;
  final String enSub;
  final String titlesNote;
  final String subHead;
  final String subNote;
  final String first;
  final String second;
  final String promote;
  final String contentHead;
  final String contentNote;
  final String arContent;
  final String enContent;
  final String arLabel;
  final String enLabel;
  final String toastUi;
  final String toastSubPrefix;
  final String toastContentPrefix;
  final List<String> tabs;

  String labelOf(String code) => code == 'ar' ? arLabel : enLabel;

  static const ar = _Copy(
    dir: TextDirection.rtl,
    title: 'اللغة',
    sub: 'لغة الواجهة والترجمة والمحتوى',
    uiHead: 'لغة الواجهة',
    uiNote: 'تتغيّر لغة التطبيق واتجاهه فورًا.',
    arName: 'العربية',
    arSub: 'واجهة عربية — من اليمين لليسار',
    enName: 'English',
    enSub: 'English interface — left to right',
    titlesNote: 'عناوين الأنمي تبقى بالإنجليزية دائمًا، مهما كانت لغة الواجهة.',
    subHead: 'لغة الترجمة المفضلة',
    subNote: 'تُعرض الترجمة بهذا الترتيب: الأولى متى توفّرت، وإلا اللي بعدها. '
        'اضغط لغة لرفعها للأولى.',
    first: 'الأولى',
    second: 'الثانية',
    promote: 'اجعلها الأولى',
    contentHead: 'لغة محتوى المانغا والمانهوا',
    contentNote: 'الفصول تُعرض بهذه اللغة أولاً متى توفّرت.',
    arContent: 'فصول مترجمة للعربية',
    enContent: 'فصول مترجمة للإنجليزية',
    arLabel: 'العربية',
    enLabel: 'English',
    toastUi: 'لغة الواجهة: العربية',
    toastSubPrefix: 'الترجمة الأولى: ',
    toastContentPrefix: 'لغة المحتوى: ',
    tabs: ['الرئيسية', 'الموسم', 'المجتمع', 'مكتبتي', 'المزيد'],
  );

  static const en = _Copy(
    dir: TextDirection.ltr,
    title: 'Language',
    sub: 'Interface, subtitle and content language',
    uiHead: 'Interface language',
    uiNote: 'The app language and direction change instantly.',
    arName: 'العربية',
    arSub: 'Arabic interface — right to left',
    enName: 'English',
    enSub: 'English interface — left to right',
    titlesNote:
        'Anime titles always stay in English, whatever the interface language.',
    subHead: 'Preferred subtitle language',
    subNote: 'Subtitles follow this order: the first when available, otherwise '
        'the next. Tap a language to make it first.',
    first: 'First',
    second: 'Second',
    promote: 'Make first',
    contentHead: 'Manga & manhwa content language',
    contentNote: 'Chapters are shown in this language first when available.',
    arContent: 'Chapters translated into Arabic',
    enContent: 'Chapters translated into English',
    arLabel: 'Arabic',
    enLabel: 'English',
    toastUi: 'Interface language: English',
    toastSubPrefix: 'First subtitles: ',
    toastContentPrefix: 'Content language: ',
    tabs: ['Home', 'Season', 'Community', 'Library', 'More'],
  );
}

/// The language settings screen.
class ReferenceLanguageScreen extends StatefulWidget {
  const ReferenceLanguageScreen({super.key, this.onBack});

  /// Called by the round back button; the shell pops the route.
  final VoidCallback? onBack;

  @override
  State<ReferenceLanguageScreen> createState() => _ReferenceLanguageScreenState();
}

class _ReferenceLanguageScreenState extends State<ReferenceLanguageScreen> {
  String _ui = 'ar';
  List<String> _subOrder = ['ar', 'en'];
  String _content = 'ar';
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
    _showToast(_t.toastUi);
  }

  void _promote(String code) {
    if (_subOrder.first == code) return;
    setState(() => _subOrder = [code, code == 'ar' ? 'en' : 'ar']);
    _showToast('${_t.toastSubPrefix}${_t.labelOf(code)}');
  }

  void _setContent(String code) {
    if (_content == code) return;
    setState(() => _content = code);
    _showToast('${_t.toastContentPrefix}${_t.labelOf(code)}');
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
          first: true,
          headIcon: _Ic.languages,
          head: t.uiHead,
          val: t.labelOf(_ui),
          note: t.uiNote,
          opts: [
            _opt(t, selected: _ui == 'ar', name: t.arName, sub: t.arSub,
                onTap: () => _setUi('ar')),
            _opt(t, selected: _ui == 'en', name: t.enName, sub: t.enSub,
                onTap: () => _setUi('en')),
          ],
        ),
        _titlesNote(t),
        _menu(
          t,
          headIcon: _Ic.captions,
          head: t.subHead,
          val: t.labelOf(_subOrder.first),
          note: t.subNote,
          opts: [
            for (var i = 0; i < _subOrder.length; i++)
              _rankOpt(
                t,
                code: _subOrder[i],
                index: i,
                onTap: () => _promote(_subOrder[i]),
              ),
          ],
        ),
        _menu(
          t,
          headIcon: _Ic.bookOpen,
          head: t.contentHead,
          val: t.labelOf(_content),
          note: t.contentNote,
          opts: [
            _opt(t, selected: _content == 'ar', name: t.arLabel, sub: t.arContent,
                onTap: () => _setContent('ar')),
            _opt(t, selected: _content == 'en', name: t.enLabel, sub: t.enContent,
                onTap: () => _setContent('en')),
          ],
        ),
      ],
    );
  }

  /// .app-head: this page's head is a panel of its own, with the round back
  /// button and the two lines beside it.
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t.title,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: _ink,
                  ),
                ),
                Text(
                  t.sub,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    height: 16 / 13,
                    color: _muted,
                  ),
                ),
              ],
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
    required String note,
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
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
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
                decoration: const BoxDecoration(color: _accent, shape: BoxShape.circle),
                child: _RefIcon(_Ic.check, size: 15, color: _white),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// .opt with a .rank and the promote affordance: the subtitle order rows.
  Widget _rankOpt(
    _Copy t, {
    required String code,
    required int index,
    required VoidCallback onTap,
  }) {
    final first = index == 0;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        decoration: BoxDecoration(
          color: first ? _selected : null,
          borderRadius: BorderRadius.circular(AnivioShape.r_row),
        ),
        child: Row(
          children: [
            // .rank
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: first ? _accent : AnivioColour.panel2,
                shape: BoxShape.circle,
                border: first ? null : Border.all(color: _lineSoft),
              ),
              child: Text(
                '${index + 1}',
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: first ? _white : _muted,
                ),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: _optMain(t.labelOf(code), first ? t.first : t.second),
            ),
            const SizedBox(width: 13),
            // .promote: every row but the first offers it.
            Opacity(
              opacity: first ? 0 : 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _RefIcon(_Ic.chevronUp, size: 15, color: _accent2),
                  const SizedBox(width: 3),
                  Text(
                    t.promote,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      height: 15 / 12.5,
                      color: _accent2,
                    ),
                  ),
                ],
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

  /// .titles-note: the crimson note that keeps anime titles in English.
  Widget _titlesNote(_Copy t) {
    return Container(
      margin: const EdgeInsets.fromLTRB(2, 16, 2, 0),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [anivioTone(0x29E11D48), anivioTone(0x0AE11D48)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _noteLine),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: _RefIcon(_Ic.info, size: 19, color: _accent2),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t.titlesNote,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 1.75,
                    color: _noteInk,
                  ),
                ),
                const SizedBox(height: 8),
                // .ex: the example chip, its own 32px tall pill that hugs
                // its text rather than filling the column.
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: _chipFill,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: _chipLine),
                  ),
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      'Solo Leveling',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                        color: anivioWhiteInDark,
                      ),
                    ),
                  ),
                ),
                ),
              ],
            ),
          ),
        ],
      ),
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
void _paintGlow(Canvas canvas, Size s, double cx, double cy, double rx, double ry,
    Color colour, double stop) {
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
  Widget build(BuildContext context) => const CustomPaint(painter: _PageGlowPainter());
}

class _PageGlowPainter extends CustomPainter {
  const _PageGlowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    _paintGlow(canvas, size, 0.92, -0.04, 430, 300, _accent.withValues(alpha: .26), .64);
    canvas.restore();
    canvas.save();
    _paintGlow(canvas, size, -0.14, 0.46, 360, 330, _accent.withValues(alpha: .12), .64);
    canvas.restore();
    canvas.save();
    _paintGlow(canvas, size, 1.08, 0.98, 440, 360, _accent2.withValues(alpha: .15), .64);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PageGlowPainter old) => false;
}
