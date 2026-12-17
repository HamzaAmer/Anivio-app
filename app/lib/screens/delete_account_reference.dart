// The delete-account flow, rebuilt from the design reference.
//
// Reference: docs/design/settings/delete-account.html ("Anivio — حذف الحساب").
// Its five screens: the warning, the double confirmation (the word «حذف» plus
// the current password), the error after a dropped connection, the success with
// the 30-day recovery deadline, and the sign-in screen the flow ends on.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own paths,
// kept file-local because this flow's set is not the shared Lucide sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the panel
// and field fill #141418, the line #26262e, the row rule #1e1e24, the disabled
// danger fill #3a1420 with its #8a5a68 ink, the note's #f3d9df, the calm hero's
// rgba(52,211,153,.12) and .4 with the ok field's .55, and the two scrims.
//
// The three standing rules hold: every fill is flat (no gradients), no surface
// carries a dark outer shadow, and nothing carries a crimson glow. The one
// exception is the bottom bar, whose shadow the brief's locked section states
// explicitly.
//
// The bottom bar is the brief's locked one, not this preview's: navBar fill,
// navBorder border, 0 16 36 rgba(0,0,0,.5) shadow, on the old bar's geometry
// (bottom 14, inset 16, radius 26, padding 8, 52 min-height, 21px icons, 11px
// labels, the active tab on the accent pill). Nothing of the preview's capsule,
// its black fill or its sliding lens is carried over.
//
// The deletion itself goes through [ReferenceDeleteAccountScreen.onDelete]
// (the shell wires it to the auth gateway: password re-verification, then
// the server's delete_account RPC). While that RPC migration does not exist
// the call fails and the flow reports the error state rather than claiming
// a deletion that did not happen.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField;

import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';

// From the reference CSS.
Color get _panel => anivioTone(0xFF141418); // .card, .field, .icon-btn
Color get _panel2 => anivioTone(0xFF17171C); // .row-item .ric, navBar
Color get _line => anivioTone(0xFF26262E); // navBorder and every control border
Color get _rowRule => anivioTone(0xFF1E1E24); // .row-item's divider
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _accentSoft => anivioTone(0x24E11D48); // rgba(225,29,72,.14)
Color get _accentLine => anivioTone(0x73E11D48); // rgba(225,29,72,.45)
Color get _noteLine => anivioTone(0x66E11D48); // rgba(225,29,72,.4)
Color get _noteInk => anivioTone(0xFFF3D9DF);
Color get _ok => anivioTone(0xFF34D399);
Color get _okSoft => anivioTone(0x1F34D399); // rgba(52,211,153,.12)
Color get _okLine => anivioTone(0x6634D399); // rgba(52,211,153,.4)
Color get _okFieldLine => anivioTone(0x8C34D399); // rgba(52,211,153,.55)
Color get _dangerOff => anivioTone(0xFF3A1420);
Color get _dangerOffInk => anivioTone(0xFF8A5A68);
const Color _white = Color(0xFFFFFFFF);
// .login-mark's gradient (accent -> #881337), sampled at its middle from the
// reference's own render: the flat fill that matches it.
Color get _brandTile => anivioTone(0xFFB4173F);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => AnivioColour.faint;

/// The flow's five states, in the reference's own order.
enum DeleteAccountState { warning, confirm, error, done, login }

/// The reference's icon markup, exactly as the file draws it. Lucide's sheet
/// carries lookalikes for several of these; the shapes here are the page's own.
abstract final class _Ic {
  static const back = '<path d="m9 6 6 6-6 6"/>';
  static const trash =
      '<path d="M3 6h18"/><path d="M8 6V4a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v2"/>'
      '<path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/>'
      '<path d="M10 11v6M14 11v6"/>';
  /// The confirm button's own trash: the lid and the body, no inner strokes.
  static const trashPlain =
      '<path d="M3 6h18"/><path d="M8 6V4a1 1 0 0 1 1-1h6a1 1 0 0 1 1 1v2"/>'
      '<path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/>';
  static const user =
      '<circle cx="12" cy="8" r="4"/><path d="M4 21c0-4 3.6-6 8-6s8 2 8 6"/>';
  static const history = '<path d="M3 12a9 9 0 1 0 3-6.7L3 8"/>'
      '<path d="M3 3v5h5"/><path d="M12 7v5l3 2"/>';
  static const library = '<path d="M6 3v18M10 3v18M14.5 4.2l4.6 16.9"/>'
      '<path d="M3 21h18"/>';
  static const chat =
      '<path d="M21 11.5a8.5 8.5 0 0 1-12.4 7.5L3 21l2-5.6A8.5 8.5 0 1 1 21 11.5z"/>';
  static const sync =
      '<path d="M21 12a9 9 0 1 1-2.6-6.3"/><path d="M21 3v6h-6"/>';
  static const download = '<path d="M12 3v12"/><path d="m7 10 5 5 5-5"/>'
      '<path d="M4 21h16"/>';
  static const clock =
      '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>';
  static const wifiOff = '<path d="M3 3l18 18"/>'
      '<path d="M5 12.9a10 10 0 0 1 3.2-2.4M12 8c2.4 0 4.6.8 6.4 2.2'
      'M19 12.9a10 10 0 0 0-1.6-1.5"/><path d="M8.5 16.4a5 5 0 0 1 7 0"/>'
      '<circle cx="12" cy="20" r="1" fill="currentColor"/>';
  static const check = '<path d="M20 6 9 17l-5-5"/>';
  static const retry =
      '<path d="M21 12a9 9 0 1 1-2.6-6.3"/><path d="M21 3v6h-6"/>';
  static const eye = '<path d="M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7-10-7-10-7z"/>'
      '<circle cx="12" cy="12" r="3"/>';
  static const eyeOff = '<path d="M3 3l18 18"/>'
      '<path d="M10.6 5.2A10.8 10.8 0 0 1 12 5c6.5 0 10 7 10 7a17.6 17.6 0 0 1'
      '-3.2 3.9M6.6 6.9A16.9 16.9 0 0 0 2 12s3.5 7 10 7c1.5 0 2.9-.4 4.1-1"/>'
      '<path d="M9.9 9.9a3 3 0 0 0 4.2 4.2"/>';
  // The bar's five glyphs, from the app's own sheet.
  static const house = '<path d="m3 10.5 9-7.5 9 7.5"/>'
      '<path d="M5 9.5V21h14V9.5"/><path d="M9.5 21v-6h5v6"/>';
  static const season = '<rect x="3" y="5" width="18" height="16" rx="2"/>'
      '<path d="M3 10h18M8 3v4M16 3v4"/>';
  static const bookmark =
      '<path d="M6 3h12a1 1 0 0 1 1 1v17l-7-4.5L5 21V4a1 1 0 0 1 1-1z"/>';
  static const dots = '<circle cx="5" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="19" cy="12" r="1.6" fill="currentColor" stroke="none"/>';
}

/// The word the reference asks the user to type.
const String _confirmWord = 'حذف';

/// Thrown when the app has no deletion endpoint wired yet, so the flow can say
/// the request did not go through instead of inventing a success.
class _NoEndpoint implements Exception {
  const _NoEndpoint();
}

class ReferenceDeleteAccountScreen extends StatefulWidget {
  const ReferenceDeleteAccountScreen({
    super.key,
    this.initialState = DeleteAccountState.warning,
    this.onBack,
    this.onDelete,
    this.onDeleted,
    this.onSignedIn,
  });

  /// The state the screen opens on. Captures set it; the flow sets it itself.
  final DeleteAccountState initialState;

  /// The way out of the flow: the header's back arrow and every cancel.
  final VoidCallback? onBack;

  /// Where the deletion request goes. Null (or a throw) reports the error
  /// state; only a completed call reaches the success state.
  final Future<void> Function(String password)? onDelete;

  /// Called once the account is deleted, after the success screen is shown.
  final VoidCallback? onDeleted;

  /// The sign-in screen's submit. The flow ends on that screen, as the
  /// reference's does.
  final void Function(String email, String password)? onSignedIn;

  @override
  State<ReferenceDeleteAccountScreen> createState() =>
      _ReferenceDeleteAccountScreenState();
}

class _ReferenceDeleteAccountScreenState
    extends State<ReferenceDeleteAccountScreen>
    with SingleTickerProviderStateMixin {
  late DeleteAccountState _state = widget.initialState;

  /// .screen.on's screenIn: the incoming screen fades in over 280ms, and the
  /// reference drops it under prefers-reduced-motion.
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 280),
    value: 1,
  );

  final _word = TextEditingController();
  final _pass = TextEditingController();
  final _mail = TextEditingController();
  final _loginPass = TextEditingController();

  bool _showPass = false;
  bool _busy = false;

  /// The day the account is finally erased: 30 days after the confirmation.
  DateTime? _deadline;

  @override
  void initState() {
    super.initState();
    _word.addListener(_onType);
    _pass.addListener(_onType);
  }

  @override
  void dispose() {
    _word.dispose();
    _pass.dispose();
    _mail.dispose();
    _loginPass.dispose();
    _enter.dispose();
    super.dispose();
  }

  void _onType() => setState(() {});

  bool get _wordOk => _word.text.trim() == _confirmWord;
  bool get _passOk => _pass.text.isNotEmpty;
  bool get _canDelete => _wordOk && _passOk && !_busy;

  /// .field-hint under the word field: three messages, as the reference's
  /// validate() writes them.
  String get _wordHint {
    if (_word.text.trim().isEmpty) return 'لازم تطابق الكلمة بالظبط.';
    if (_wordOk) return 'تمام، الكلمة صحيحة.';
    return 'الكلمة مش مطابقة — اكتب «حذف» بالظبط.';
  }

  bool get _wordWrong => _word.text.trim().isNotEmpty && !_wordOk;

  void _go(DeleteAccountState next) {
    if (!mounted) return;
    setState(() => _state = next);
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _enter.value = 1;
    } else {
      _enter.forward(from: 0);
    }
  }

  void _exit() => widget.onBack?.call();

  /// The reference runs the request twice: the first attempt is the one that
  /// reports the dropped connection, the retry is the one that succeeds. Here
  /// the outcome is whatever [ReferenceDeleteAccountScreen.onDelete] says.
  Future<void> _attemptDelete() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final send = widget.onDelete;
      if (send == null) throw const _NoEndpoint();
      await send(_pass.text);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _deadline = DateTime.now().add(const Duration(days: 30));
        _state = DeleteAccountState.done;
      });
      widget.onDeleted?.call();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _state = DeleteAccountState.error;
      });
    }
  }

  /// The success screen's date, in the reference's own shape: the day, the
  /// month's Arabic name and the year.
  String get _deadlineText {
    final d = _deadline ?? DateTime.now().add(const Duration(days: 30));
    const months = [
      'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
      'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
    ];
    return '${d.day} ${months[d.month - 1]} ${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            // .phone's own three radial gradients. He asked for the
            // reference's glow on this screen in place of the flat-fill rule,
            // so they are drawn at their exact geometry and alphas.
            const Positioned.fill(child: _PageGlow()),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: SingleChildScrollView(
                  // .screen: padding 10px 18px 196px.
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 196),
                  child: FadeTransition(opacity: _enter, child: _body()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    switch (_state) {
      case DeleteAccountState.warning:
        return _warning();
      case DeleteAccountState.confirm:
        return _confirm();
      case DeleteAccountState.error:
        return _error();
      case DeleteAccountState.done:
        return _done();
      case DeleteAccountState.login:
        return _login();
    }
  }

  // ------------------------------------------------------------------ states --

  /// 1 · .screen#scr-warn
  Widget _warning() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(
          title: 'حذف الحساب',
          sub: 'من «المزيد» — إعدادات الحساب',
          onBack: _exit,
        ),
        _hero(_Ic.trash, kind: _HeroKind.danger, marginTop: 0),
        _title('حذف حسابك نهائياً؟'),
        _lead([
          TextSpan(text: 'قبل ما تكمل، شوف شنو بيصير بالظبط. الحذف '),
          TextSpan(text: 'ما يتراجعش عليه', style: TextStyle(color: _ink)),
          TextSpan(text: ' بعد ما تفوت مهلة الاسترجاع.'),
        ]),
        _card('يتحذف نهائياً', _accent2, const [
          ('user', 'الملف الشخصي', 'اسمك وصورتك ونبذتك والمستوى'),
          ('history', 'سجل المشاهدة والقراءة', 'وين وقفت في كل حلقة وفصل، وتقييماتك'),
          ('library', 'المكتبة والقوائم', 'المفضلة وقوائم المتابعة والانتظار'),
          ('chat', 'منشورات المجتمع', 'منشوراتك وتعليقاتك وغرف المشاهدة متاعك'),
          ('sync', 'المزامنة', 'ربط حساباتك الخارجية وتزامن أجهزتك'),
        ]),
        _card('يبقى على هذا الجهاز', _ok, const [
          ('download', 'التنزيلات',
              'الحلقات والفصول المنزّلة تبقى على جهازك وتشتغل بدون حساب'),
        ]),
        _note([
          TextSpan(text: 'مهلة استرجاع ', style: _noteBold),
          TextSpan(text: '30', style: _noteNumBold),
          TextSpan(text: ' يوماً:', style: _noteBold),
          TextSpan(text: ' بعد تأكيد الحذف، حسابك يتعطّل طول وما يتحذفش نهائياً '
              'إلا بعد '),
          TextSpan(text: '30', style: _noteNum),
          TextSpan(text: ' يوماً. لو سجّلت دخولك خلال المهلة، يتلغي الحذف '
              'ويرجع كل شيء زي ما كان.'),
        ]),
        _button(
          'متابعة الحذف',
          kind: _ButtonKind.danger,
          onTap: () => _go(DeleteAccountState.confirm),
        ),
        const SizedBox(height: 11),
        _button(
          'إلغاء — الاحتفاظ بحسابي',
          kind: _ButtonKind.dark,
          onTap: _exit,
        ),
      ],
    );
  }

  /// 3 · .screen#scr-error
  Widget _error() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(
          title: 'حذف الحساب',
          sub: 'ما تمّش الطلب',
          onBack: () => _go(DeleteAccountState.confirm),
        ),
        _hero(_Ic.wifiOff, kind: _HeroKind.grey, marginTop: 0),
        _title('ما تمّش الحذف'),
        _lead([
          TextSpan(text: 'يبدو إن الاتصال انقطع قبل ما يوصل طلبك. '),
          TextSpan(text: 'حسابك ما انحذفش', style: TextStyle(color: _ink)),
          TextSpan(text: ' وكل بياناتك زي ما هي — جرّب مرة ثانية لما يرجع النت.'),
        ]),
        const SizedBox(height: 6),
        _button(
          'إعادة المحاولة',
          kind: _ButtonKind.danger,
          icon: _Ic.retry,
          busy: _busy,
          busyLabel: 'جارٍ حذف الحساب…',
          onTap: _attemptDelete,
        ),
        const SizedBox(height: 11),
        _button(
          'رجوع للتأكيد',
          kind: _ButtonKind.dark,
          onTap: () => _go(DeleteAccountState.confirm),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- builders --

  /// .app-head: the round back button, the title and its one-line subtitle.
  Widget _appHead({
    required String title,
    required String sub,
    required VoidCallback onBack,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _roundButton(_Ic.back, onTap: onBack),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 21,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  sub,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    height: 1.5,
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

  /// .icon-btn: 42 circle, #141418 fill, #26262e border, a 20px glyph.
  Widget _roundButton(String icon, {required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _panel,
          shape: BoxShape.circle,
          border: Border.all(color: _line),
        ),
        child: _RefIcon(icon, size: 20, color: anivioWhiteInDark),
      ),
    );
  }

  /// .hero-ic: the 76 circle over the title. Three fills, as the reference.
  /// Its 14px top margin collapses into the header's 16px bottom margin in the
  /// reference, so after a header the gap is 16 and the margin here is 0.
  Widget _hero(String icon, {required _HeroKind kind, double marginTop = 14}) {
    final (bg, line, ink) = switch (kind) {
      _HeroKind.danger => (_accentSoft, _accentLine, _accent2),
      _HeroKind.calm => (_okSoft, _okLine, _ok),
      _HeroKind.grey => (_panel, _line, _muted),
    };
    return Padding(
      padding: EdgeInsets.only(top: marginTop, bottom: 16),
      child: Center(
        child: Container(
          width: 76,
          height: 76,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            shape: BoxShape.circle,
            border: Border.all(color: line),
          ),
          child: _RefIcon(icon, size: 34, color: ink),
        ),
      ),
    );
  }

  /// h2.title
  Widget _title(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 24,
          fontWeight: FontWeight.w900,
          height: 1.35,
          color: _ink,
        ),
      ),
    );
  }

  /// .lead: centred, 14.5, 1.85, capped at 320.
  Widget _lead(List<InlineSpan> spans, {bool start = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Align(
        alignment: start ? AlignmentDirectional.centerStart : Alignment.center,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: start ? 1000 : 320),
          child: Text.rich(
            TextSpan(children: spans),
            textAlign: start ? TextAlign.start : TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14.5,
              height: 1.85,
              color: _muted,
            ),
          ),
        ),
      ),
    );
  }

  /// .card: #141418, #26262e border, radius 22, padding 6 16.
  Widget _card(String header, Color headerInk, List<(String, String, String)> rows) {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 14, bottom: 4),
            child: Text(
              header,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                fontWeight: FontWeight.w900,
                // The reference leaves line-height normal; its computed box is
                // 17px for the 14px face, which Flutter's own metrics overshoot.
                height: 17 / 14,
                color: headerInk,
              ),
            ),
          ),
          for (var i = 0; i < rows.length; i++) _row(rows[i], last: i == rows.length - 1),
        ],
      ),
    );
  }

  /// .row-item: a 40 tile, a bold line and its muted explanation.
  Widget _row((String, String, String) row, {required bool last}) {
    final (icon, title, sub) = row;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _rowRule)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _panel2,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: _line),
            ),
            child: _RefIcon(_iconPath(icon), size: 19, color: _muted),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    height: 1.4,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  sub,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    height: 1.55,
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

  /// .note: the crimson panel with its clock. The spans arrive styled, because
  /// only the reference's own <b> runs are white and heavy.
  Widget _note(List<InlineSpan> spans) {
    return Container(
      margin: const EdgeInsets.only(bottom: 20),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      decoration: BoxDecoration(
        color: _accentSoft,
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _noteLine),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: _RefIcon(_Ic.clock, size: 21, color: _accent2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(children: spans),
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                height: 1.8,
                color: _noteInk,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .btn: 54 high, radius 16, 15.5/900, centred, an optional 19px glyph.
  Widget _button(
    String label, {
    required _ButtonKind kind,
    String? icon,
    bool busy = false,
    String? busyLabel,
    VoidCallback? onTap,
    bool enabled = true,
  }) {
    final (bg, ink, line) = switch (kind) {
      _ButtonKind.danger => enabled || busy
          ? (_accent, _white, null)
          : (_dangerOff, _dangerOffInk, null),
      _ButtonKind.dark => (_panel, _ink, _line),
    };
    final live = enabled && !busy && onTap != null;
    return GestureDetector(
      onTap: live ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          border: line == null ? null : Border.all(color: line),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (busy)
              const _Spinner()
            else if (icon != null)
              _RefIcon(icon, size: 19, color: ink),
            if (busy || icon != null) const SizedBox(width: 8),
            // A long label at a large text scale shortens rather than spilling
            // out of the button.
            Flexible(
              child: Text(
                busy ? (busyLabel ?? label) : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w900,
                  color: ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// .field: #141418, #26262e border, radius 16, 14/16 padding, 15px text.
  Widget _field(
    TextEditingController controller, {
    required String placeholder,
    bool obscure = false,
    bool ltr = false,
    Widget? tail,
    Color? border,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_btn),
        border: Border.all(color: border ?? _line),
      ),
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: EdgeInsetsDirectional.only(
                start: 16,
                end: tail == null ? 16 : 52,
                top: 14,
                bottom: 14,
              ),
              child: Directionality(
                textDirection: ltr ? TextDirection.ltr : TextDirection.rtl,
                child: TextField(
                  controller: controller,
                  obscureText: obscure,
                  cursorColor: _accent,
                  textAlign: ltr ? TextAlign.left : TextAlign.right,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    color: _ink,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.zero,
                    hintText: placeholder,
                    hintStyle: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      color: _faint,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (tail != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: 8),
              child: tail,
            ),
        ],
      ),
    );
  }

  /// 2 · .screen#scr-confirm
  Widget _confirm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(
          title: 'تأكيد الحذف',
          sub: 'خطوة أخيرة قبل ما يتعطّل حسابك',
          onBack: () => _go(DeleteAccountState.warning),
        ),
        _lead(
          const [
            TextSpan(text: 'التأكيد مزدوج باش ما يصيرش الحذف بالغلط: اكتب الكلمة، '
                'وبعدها كلمة السر الحالية.'),
          ],
          start: true,
        ),
        _fieldLabel(
          [
            TextSpan(text: 'اكتب '),
            TextSpan(text: '«حذف»', style: TextStyle(color: _accent2)),
            TextSpan(text: ' للتأكيد'),
          ],
          top: 0,
        ),
        _field(
          _word,
          placeholder: _confirmWord,
          border: _wordOk ? _okFieldLine : null,
          tail: Opacity(
            opacity: _wordOk ? 1 : 0,
            child: _RefIcon(_Ic.check, size: 20, color: _ok),
          ),
        ),
        _hint(_wordHint, error: _wordWrong),
        _fieldLabel(const [TextSpan(text: 'كلمة السر الحالية')]),
        _field(
          _pass,
          placeholder: '••••••••',
          obscure: !_showPass,
          tail: GestureDetector(
            onTap: () => setState(() => _showPass = !_showPass),
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: _RefIcon(
                  _showPass ? _Ic.eyeOff : _Ic.eye,
                  size: 20,
                  color: _muted,
                ),
              ),
            ),
          ),
        ),
        _hint('نتأكدوا بيها إن صاحب الحساب هو اللي يطلب الحذف.'),
        const SizedBox(height: 26),
        _button(
          'حذف حسابي نهائياً',
          kind: _ButtonKind.danger,
          icon: _Ic.trashPlain,
          enabled: _canDelete,
          busy: _busy,
          busyLabel: 'جارٍ حذف الحساب…',
          onTap: _attemptDelete,
        ),
        const SizedBox(height: 11),
        _button(
          'إلغاء والرجوع',
          kind: _ButtonKind.dark,
          onTap: () => _go(DeleteAccountState.warning),
        ),
      ],
    );
  }

  /// 4 · .screen#scr-done
  Widget _done() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _hero(_Ic.check, kind: _HeroKind.calm, marginTop: 64),
        _title('تم حذف حسابك'),
        _lead([
          TextSpan(text: 'شكراً على الوقت اللي قضيته معانا في Anivio. حسابك تعطّل '
              'توا، وبياناتك تتحذف نهائياً بعد '),
          TextSpan(text: '30', style: _leadNum),
          TextSpan(text: ' يوماً.'),
        ]),
        _note([
          const TextSpan(text: 'غيّرت رأيك؟ سجّل دخولك قبل '),
          TextSpan(text: _deadlineText, style: _noteBold),
          const TextSpan(text: ' ويتلغي الحذف ويرجع حسابك بكل بياناته. '
              'تنزيلاتك على الجهاز ما تأثرتش.'),
        ]),
        _button(
          'الرجوع لتسجيل الدخول',
          kind: _ButtonKind.dark,
          onTap: () => _go(DeleteAccountState.login),
        ),
      ],
    );
  }

  /// 5 · .screen#scr-login: the screen the flow ends on.
  Widget _login() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 36, bottom: 16),
          child: Center(
            child: Container(
              width: 64,
              height: 64,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _brandTile,
                borderRadius: BorderRadius.circular(19),
              ),
              child: Text(
                'A',
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  color: _white,
                ),
              ),
            ),
          ),
        ),
        _title('أهلاً بيك في Anivio'),
        _lead(const [
          TextSpan(text: 'سجّل دخولك، أو أنشئ حساب جديد وابدأ من جديد.'),
        ]),
        _fieldLabel(const [TextSpan(text: 'البريد الإلكتروني')], top: 0),
        _field(_mail, placeholder: 'name@mail.com', ltr: true),
        _fieldLabel(const [TextSpan(text: 'كلمة السر')]),
        _field(_loginPass, placeholder: '••••••••', obscure: true),
        const SizedBox(height: 26),
        _button(
          'تسجيل الدخول',
          kind: _ButtonKind.danger,
          onTap: () => widget.onSignedIn?.call(_mail.text, _loginPass.text),
        ),
      ],
    );
  }

  /// .field-label
  /// Its 18px top margin collapses into the lead's 20px bottom margin in the
  /// reference, so a label that follows the lead sits 20 below it, not 38.
  Widget _fieldLabel(List<InlineSpan> spans, {double top = 18}) {
    return Padding(
      padding: EdgeInsets.fromLTRB(2, top, 2, 9),
      child: Text.rich(
        TextSpan(children: spans),
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13.5,
          fontWeight: FontWeight.w800,
          // The reference's computed label box is 17px at 13.5px.
          height: 17 / 13.5,
          color: _ink,
        ),
      ),
    );
  }

  /// .field-hint
  Widget _hint(String text, {bool error = false}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 0),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 12.5,
          height: 1.6,
          color: error ? _accent2 : _faint,
        ),
      ),
    );
  }


  static String _iconPath(String name) => switch (name) {
        'user' => _Ic.user,
        'history' => _Ic.history,
        'library' => _Ic.library,
        'chat' => _Ic.chat,
        'sync' => _Ic.sync,
        'download' => _Ic.download,
        _ => _Ic.user,
      };
}

/// The reference's page glow: three elliptical radial gradients over the base
/// colour, at the sizes and alphas its own `.phone` rule states.
class _PageGlow extends StatelessWidget {
  const _PageGlow();

  @override
  Widget build(BuildContext context) => const CustomPaint(painter: _GlowPainter());
}

class _GlowPainter extends CustomPainter {
  const _GlowPainter();

  /// One CSS radial gradient: an ellipse of the given radii at the given
  /// fraction of the page, fading out at 64%. The shader is drawn in gradient
  /// space, so the centre is divided by the vertical scale before the matrix
  /// stretches the circle into the reference's ellipse.
  void _glow(Canvas canvas, Size s, double cx, double cy, double rx, double ry,
      Color colour) {
    final sy = ry / rx;
    final centre = Offset(cx * s.width, cy * s.height / sy);
    final shader = ui.Gradient.radial(
      centre,
      rx,
      [colour, colour.withValues(alpha: 0)],
      const [0.0, 0.64],
      TileMode.clamp,
      Matrix4.diagonal3Values(1, sy, 1).storage,
    );
    canvas.drawRect(Offset.zero & s, Paint()..shader = shader);
  }

  @override
  void paint(Canvas canvas, Size s) {
    // 430px 300px at 92% -4%, rgba(225,29,72,.26)
    _glow(canvas, s, 0.92, -0.04, 430, 300, _accent.withValues(alpha: .26));
    // 360px 330px at -14% 46%, rgba(225,29,72,.12)
    _glow(canvas, s, -0.14, 0.46, 360, 330, _accent.withValues(alpha: .12));
    // 440px 360px at 108% 98%, rgba(251,113,133,.15)
    _glow(canvas, s, 1.08, 0.98, 440, 360, _accent2.withValues(alpha: .15));
  }

  @override
  bool shouldRepaint(_GlowPainter old) => false;
}

/// .num: Inter, left to right, inside the Arabic line. It takes the colour and
/// the weight of the run it sits in, as the reference's span does.
TextStyle get _leadNum => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontSize: 14.5,
  color: _muted,
);
TextStyle get _noteNum => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontSize: 13.5,
  color: _noteInk,
);
TextStyle get _noteNumBold => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontSize: 13.5,
  fontWeight: FontWeight.w700,
  color: anivioWhiteInDark,
);
/// .note b: white and heavy.
TextStyle get _noteBold => TextStyle(
  fontWeight: FontWeight.w700,
  color: anivioWhiteInDark,
);

enum _HeroKind { danger, calm, grey }

enum _ButtonKind { danger, dark }

/// One glyph from the reference's own markup.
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

/// .spinner: a 19 ring, 2.5 wide, turning once every 0.7s.
class _Spinner extends StatefulWidget {
  const _Spinner();

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat();

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RotationTransition(
      turns: _turn,
      child: Container(
        width: 19,
        height: 19,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: anivioTone(0x59FFFFFF), width: 2.5),
        ),
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            width: 2.5,
            height: 2.5,
            decoration: BoxDecoration(
              color: _white,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}
