// Email confirmation, rebuilt from the design reference.
//
// Reference: docs/design/extra/email-confirmation.html - the reachable
// states are sent and change (see EmailConfirmState).
// Rendered at 402x874. Tokens: app/lib/design/anivio_tokens.dart. Icons:
// app/lib/design/anivio_icons.dart, extended with the eight Lucide shapes this
// file uses that the set did not carry yet (mail, external-link, triangle-alert,
// monitor-play, link-2-off, wifi-off, circle-check, circle-x), taken from this
// reference's own markup.
//
// Values this reference's CSS states that the token file does not carry are
// marked "from the reference CSS" below and listed in the closeout report:
//   panel #141418 and line #26262E (the token file has #101013 / #232329; every
//   reference screen in this build already paints the reference's own pair),
//   amber #FBBF24 (the token file's gold is #F5C518), the rose/amber/green alpha
//   tints, and the screen-in and check-draw curves.
//
// The three standing rules hold: every fill is flat (no colour gradient), no
// surface carries a dark outer shadow (the reference's toast shadow is dropped),
// and no button carries a crimson glow.
//
// The states are states of this one screen, as they are in the reference:
// the buttons move between them the way the reference's own script does. The
// demo chips above the phone in the reference file are its review harness, not
// part of the screen, so they are not built here.
//
// Scope: this screen only. The reference gives it no bottom navigation in any
// state, so none is built and the bar stays the shell's chrome.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField;
import 'package:url_launcher/url_launcher.dart';

import '../data/app_state.dart' show authGateway;
import '../data/auth_gateway.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';

/// The two reachable states of the confirmation flow: the mail is
/// sent, or the user changes the address. (The reference's pending /
/// success / expired / offline states were never entered in
/// production and were deleted in Batch 4.)
enum EmailConfirmState { sent, change }

// From the reference CSS: this file's own palette names.
Color get _surface => anivioTone(0xFF141418); // --panel
Color get _surface2 => anivioTone(0xFF17171C); // --panel2 (the token value)
Color get _line => anivioTone(0xFF26262E); // --line
Color get _amber =>
    anivioTone(0xFFFBBF24); // --amber (the token gold is #F5C518)
Color get _green => AnivioColour.ok; // --green (#34D399)
Color get _rose => AnivioColour.accent2; // --rose (#FB7185)
const Color _crimson = AnivioColour.accent; // --crimson (#E11D48)
Color get _toastFill => anivioTone(0xFF1D1D23); // .toast background

// The reference's own tints, kept as written.
Color get _roseTint => anivioTone(0x1FE11D48); // rgba(225,29,72,.12)
Color get _roseLine => anivioTone(0x47E11D48); // rgba(225,29,72,.28)
Color get _roseRing => anivioTone(0x8CFB7185); // rgba(251,113,133,.55)
Color get _focusLine => anivioTone(0xA6FB7185); // rgba(251,113,133,.65)
Color get _errLine => anivioTone(0xCCE11D48); // rgba(225,29,72,.8)
Color get _okLine => anivioTone(0x8C34D399); // rgba(52,211,153,.55)

/// .screen.active: opacity 0 to 1 with a 14px slide, .34s
/// cubic-bezier(.32,.72,.24,1). From the reference CSS.
const Duration _enterDuration = Duration(milliseconds: 340);
const Curve _enterCurve = Cubic(0.32, 0.72, 0.24, 1);

class ReferenceEmailConfirmScreen extends StatefulWidget {
  const ReferenceEmailConfirmScreen({
    super.key,
    this.initialState = EmailConfirmState.sent,
    this.email = '',
    this.onBack,
    this.auth,
  });

  /// The state the screen opens in.
  final EmailConfirmState initialState;

  /// The address the flow is about. Placeholder data: the reference's own.
  final String email;

  /// The change state's back button; null leaves it inert.
  final VoidCallback? onBack;

  /// The auth operations; null uses the app's real gateway. Tests inject a
  /// fake so no network is touched.
  final AuthGateway? auth;

  @override
  State<ReferenceEmailConfirmScreen> createState() =>
      _ReferenceEmailConfirmScreenState();
}

class _ReferenceEmailConfirmScreenState
    extends State<ReferenceEmailConfirmScreen>
    with TickerProviderStateMixin {
  /// Resend cooldown: 30 seconds after every actual send.
  static const int _resendSeconds = 30;

  late EmailConfirmState _state = widget.initialState;

  /// The address the flow is about: the signed-in session's when there is
  /// one, else the address the caller opened this screen for (sign-up).
  late String _email = _auth.email ?? widget.email;

  AuthGateway get _auth => widget.auth ?? authGateway;
  int _remaining = 0;
  Timer? _tick;

  /// The send-in-flight sakura on the resend button and the two retry buttons.
  bool _sending = false;

  final TextEditingController _newEmail = TextEditingController();
  final FocusNode _emailFocus = FocusNode();
  bool _touched = false;

  String? _toast;
  bool _toastWarn = false;
  Timer? _toastTimer;

  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: _enterDuration,
  )..forward();

  /// .icon-hero .ping: 2.4s cubic-bezier(0,0,.2,1) infinite.
  late final AnimationController _ping = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
  );

  @override
  void initState() {
    super.initState();
    // No countdown on open: we do not know when the original mail
    // was sent, so arming 30s here would fake a wait. The countdown
    // arms only after a resend/change actually goes out.
    // .input-wrap:focus-within raises the border to rgba(251,113,133,.65).
    _emailFocus.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs here rather than in initState: the reduced-motion setting comes
    // from MediaQuery, which is not available until dependencies are built.
    _syncRunning();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _toastTimer?.cancel();
    _newEmail.dispose();
    _emailFocus.dispose();
    _enter.dispose();
    _ping.dispose();
    super.dispose();
  }

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// The looping and one-shot controllers follow the state and the platform's
  /// reduced-motion setting, as the reference's own media query does.
  void _syncRunning() {
    final reduced = _reduced;
    if (_state == EmailConfirmState.sent && !reduced) {
      if (!_ping.isAnimating) _ping.repeat();
    } else {
      _ping.stop();
      _ping.value = 0;
    }
  }

  void _go(EmailConfirmState next) {
    if (!mounted || next == _state) return;
    setState(() => _state = next);
    if (!_reduced) {
      _enter.forward(from: 0);
    } else {
      _enter.value = 1;
    }
    _syncRunning();
  }

  void _startCountdown() {
    _tick?.cancel();
    _remaining = _resendSeconds;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      setState(() => _remaining = _remaining > 0 ? _remaining - 1 : 0);
      if (_remaining == 0) t.cancel();
    });
  }

  String get _countdown {
    final s = _remaining < 0 ? 0 : _remaining;
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  void _showToast(String message, {bool warn = false}) {
    _toastTimer?.cancel();
    setState(() {
      _toast = message;
      _toastWarn = warn;
    });
    _toastTimer = Timer(const Duration(milliseconds: 3400), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  /// A real re-send of the confirmation mail. The countdown restarts only
  /// when the mail actually went out; a failure says why and changes
  /// nothing.
  Future<void> _resend() async {
    if (_sending || _remaining > 0) return;
    setState(() => _sending = true);
    try {
      await _auth.resendConfirmation(_email);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      _showToast(authErrorMessageAr(authErrorKind(_auth, e)), warn: true);
      return;
    }
    if (!mounted) return;
    setState(() => _sending = false);
    _startCountdown();
    _showToast('أُرسلت رسالة تأكيد جديدة إلى $_email');
  }

  /// «فتح تطبيق البريد»: hands a mailto: URL to the device's mail app. If no
  /// app answers, the tap says so rather than doing nothing.
  Future<void> _openMail() async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri(scheme: 'mailto'),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (!mounted || opened) return;
    _showToast('ما لقينا تطبيق بريد على الجهاز.');
  }

  /// .field-msg: the reference validates on input and on blur. Empty and the
  /// same address are errors; a different, well-formed address is the only
  /// thing that enables the button.
  static final RegExp _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  String? _fieldMessage() {
    final v = _newEmail.text.trim();
    if (v.isEmpty) {
      return _touched ? 'اكتب البريد الإلكتروني الجديد أولاً.' : null;
    }
    if (!_emailRe.hasMatch(v)) {
      return 'صيغة البريد مش صحيحة — تأكد من @ واسم النطاق.';
    }
    if (v.toLowerCase() == _email.toLowerCase()) {
      return 'هذا نفس بريدك الحالي — اكتب بريد مختلف.';
    }
    return null;
  }

  bool get _fieldValid =>
      _fieldMessage() == null && _newEmail.text.trim().isNotEmpty;

  Future<void> _submitChange() async {
    setState(() => _touched = true);
    if (!_fieldValid || _sending) return;
    final next = _newEmail.text.trim();
    if (!_auth.signedIn) {
      // Without a session there is no server call that moves a pending
      // sign-up to another address; say so instead of pretending.
      _showToast(
        'ما نقدروش نغيّروا البريد قبل تأكيده — أكّد بريدك الحالي أو أنشئ حساب بالبريد الصحيح',
        warn: true,
      );
      return;
    }
    setState(() => _sending = true);
    try {
      await _auth.updateEmail(next);
    } catch (e) {
      if (!mounted) return;
      setState(() => _sending = false);
      _showToast(authErrorMessageAr(authErrorKind(_auth, e)), warn: true);
      return;
    }
    if (!mounted) return;
    setState(() {
      _sending = false;
      _email = next;
      _newEmail.clear();
      _touched = false;
    });
    _startCountdown();
    _go(EmailConfirmState.sent);
    _showToast('أرسلنا رسالة تأكيد إلى $next');
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                // .screen: padding 14px 22px 30px.
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(22, 14, 22, 30),
                  child: AnimatedBuilder(
                    animation: _enter,
                    builder: (context, _) {
                      final t = _enter.value;
                      return Opacity(
                        opacity: t.clamp(0.0, 1.0),
                        child: Transform.translate(
                          // translateX(-14px)
                          offset: Offset(-14 * (1 - t), 0),
                          child: _body(),
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
            PositionedDirectional(
              start: 22,
              end: 22,
              bottom: 26,
              child: IgnorePointer(
                ignoring: _toast == null,
                child: AnimatedSlide(
                  offset: _toast == null
                      ? const Offset(0, 16 / 60)
                      : Offset.zero,
                  duration: const Duration(milliseconds: 300),
                  curve: _enterCurve,
                  child: AnimatedOpacity(
                    opacity: _toast == null ? 0 : 1,
                    duration: const Duration(milliseconds: 300),
                    child: _toastView(),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() => switch (_state) {
    EmailConfirmState.sent => _sentBody(),
    EmailConfirmState.change => _changeBody(),
  };

  // ---------------------------------------------------------------- states --

  /// 1) sent: the confirmation mail has gone out.
  Widget _sentBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _iconHero('mail', _HeroTone.crimson, ping: true),
        _title('تحقق من بريدك'),
        _lede([
          TextSpan(text: 'أرسلنا رسالة تأكيد إلى بريدك. افتحها واضغط '),
          TextSpan(text: '«تأكيد الحساب»', style: _bold),
          TextSpan(text: ' عشان تفعّل حسابك بالكامل.'),
        ]),
        _emailPill('mail'),
        _hintCard(
          icon: 'info',
          iconColor: _rose,
          body: [
            TextSpan(text: 'ما وصلتك الرسالة؟ شوف مجلد '),
            TextSpan(text: 'البريد غير المرغوب فيه', style: _bold),
            TextSpan(
              text: '، وتأكد إن العنوان اللي فوق مكتوب صح. الرابط صالح لفترة محدودة.',
            ),
          ],
        ),
        const SizedBox(height: 26),
        _primary(
          label: 'فتح تطبيق البريد',
          icon: 'external-link',
          iconStroke: 2.1,
          onTap: _openMail,
        ),
        const SizedBox(height: 12),
        _resendGhost(),
        Visibility(
          visible: _remaining > 0,
          maintainSize: true,
          maintainAnimation: true,
          maintainState: true,
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'تقدر تطلب رسالة جديدة بعد '),
                  TextSpan(text: _countdown, style: _countdownStyle),
                ],
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 12.5,
                height: 1.7,
                color: AnivioColour.faint,
              ),
            ),
          ),
        ),
        const SizedBox(height: 4),
        _linkButton(
          'البريد غلط؟ غيّر البريد',
          onTap: () => _go(EmailConfirmState.change),
        ),
        _linkButton('رجوع لتسجيل الدخول', onTap: widget.onBack ?? () {}),
      ],
    );
  }

  /// 2) change: type a different address and send the mail to it.
  Widget _changeBody() {
    final message = _fieldMessage();
    final error = message != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            children: [
              AnivioPressable(
                scale: 0.97,
                onTap: widget.onBack ?? () => _go(EmailConfirmState.sent),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: _surface2,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: _line),
                  ),
                  child: Center(
                    child: AnivioIcon(
                      'chevron-right',
                      size: 20,
                      color: AnivioColour.ink,
                      strokeWidth: 2.2,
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
                      'تغيير البريد',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                        color: AnivioColour.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'نرسل رسالة التأكيد للعنوان الجديد',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        color: AnivioColour.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        _hintCard(
          icon: 'mail',
          iconColor: _rose,
          body: [
            const TextSpan(text: 'البريد الحالي: '),
            TextSpan(text: _email, style: _bold),
            TextSpan(
              text: _auth.signedIn
                  ? '\nاكتب البريد الجديد ونرسل له رسالة تأكيد؛ بريدك الحالي يبقى شغّال لين تأكد الجديد.'
                  : '\nقبل تأكيد البريد ما نقدروش ننقلوا الحساب لعنوان ثاني. لو كتبته غلط، ارجع وأنشئ حساب بالبريد الصحيح.',
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.only(bottom: 9),
                child: Text(
                  'البريد الإلكتروني الجديد',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AnivioColour.muted,
                  ),
                ),
              ),
              _emailField(showOk: !error && _fieldValid),
              if (message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 9),
                  child: Text(
                    message,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      height: 1.6,
                      color: error ? _rose : _green,
                    ),
                  ),
                ),
              if (!error && _fieldValid)
                Padding(
                  padding: EdgeInsets.only(top: 9),
                  child: Text(
                    'تمام — نرسل رسالة التأكيد إلى هذا العنوان.',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      height: 1.6,
                      color: _green,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        _primary(
          label: _auth.signedIn
              ? 'إرسال رسالة التأكيد'
              : 'إنشاء حساب بالبريد الصحيح',
          busyLabel: 'جارٍ الإرسال…',
          busy: _sending,
          onTap: _auth.signedIn
              ? (_fieldValid ? _submitChange : null)
              : (widget.onBack ?? () {}),
        ),
        const SizedBox(height: 6),
        _linkButton('إلغاء والرجوع', onTap: () => _go(EmailConfirmState.sent)),
      ],
    );
  }

  // ------------------------------------------------------------ components --

  /// .icon-hero: 92x92 at radius 30, one of the reference's four tones.
  Widget _iconHero(
    String icon,
    _HeroTone tone, {
    bool ping = false,
    double top = 34,
  }) {
    final (bg, line, ink) = (_roseTint, _roseLine, _rose);
    return Padding(
      padding: EdgeInsets.only(top: top),
      child: Center(
        child: SizedBox(
          width: 92,
          height: 92,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(30),
                    border: Border.all(color: line),
                  ),
                  child: Center(
                    child: AnivioIcon(
                      icon,
                      size: 42,
                      color: ink,
                      strokeWidth: 1.8,
                    ),
                  ),
                ),
              ),
              if (ping)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _ping,
                      builder: (context, _) {
                        final t = Curves.easeOut.transform(_ping.value);
                        return Transform.scale(
                          scale: 1 + 0.22 * t,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(30),
                              border: Border.all(color: _roseRing),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// h2.title: 26/900, centred, 24 below the hero, line-height 1.35.
  Widget _title(String text) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: AnivioType.arabicFace,
        fontSize: 26,
        fontWeight: FontWeight.w900,
        height: 1.35,
        color: AnivioColour.ink,
      ),
    ),
  );

  /// .lede: 14.5/1.85 muted, centred, capped at 310.
  Widget _lede(List<InlineSpan> body) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 310),
        child: Text.rich(
          TextSpan(children: body),
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14.5,
            height: 1.85,
            color: AnivioColour.muted,
          ),
        ),
      ),
    ),
  );

  /// .email-pill: the address in a 999 pill, the Latin face inside.
  Widget _emailPill(String icon, {double iconStroke = 2}) => Padding(
    padding: const EdgeInsets.only(top: 18),
    child: Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: _line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnivioIcon(icon, size: 16, color: _rose, strokeWidth: iconStroke),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                _email,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: AnivioColour.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// .hint-card: panel, line, radius 22, 16/18, icon first.
  Widget _hintCard({
    required String icon,
    required Color iconColor,
    required List<InlineSpan> body,
  }) => Padding(
    padding: const EdgeInsets.only(top: 22),
    child: Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: AnivioIcon(icon, size: 20, color: iconColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text.rich(
              TextSpan(children: body),
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13,
                height: 1.8,
                color: AnivioColour.muted,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  /// .btn-primary: 54 high, radius 16, flat crimson, white 15/900.
  Widget _primary({
    required String label,
    String? busyLabel,
    bool busy = false,
    String? icon,
    bool iconFilled = false,
    double iconStroke = 2,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null && !busy;
    return AnivioPressable(
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
          height: 54,
          decoration: BoxDecoration(
            color: _crimson,
            borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (busy)
                const SakuraLoading.inline(size: 24)
              else if (icon != null)
                AnivioIcon(
                  icon,
                  size: 19,
                  color: anivioTone(0xFFFFFFFF),
                  filled: iconFilled,
                  strokeWidth: iconStroke,
                ),
              if (busy || icon != null) const SizedBox(width: 9),
              Text(
                busy ? (busyLabel ?? label) : label,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: anivioTone(0xFFFFFFFF),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// .btn-ghost.js-resend: 52 high, panel2, the countdown on the left.
  Widget _resendGhost() {
    final waiting = _remaining > 0;
    final disabled = waiting || _sending;
    return AnivioPressable(
      onTap: disabled ? null : _resend,
      child: Opacity(
        opacity: disabled ? 0.5 : 1,
        child: Container(
          height: 52,
          decoration: BoxDecoration(
            color: _surface2,
            borderRadius: BorderRadius.circular(AnivioShape.r_btn),
            border: Border.all(color: _line),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (_sending)
                const SakuraLoading.inline(size: 24)
              else
                AnivioIcon('refresh-cw', size: 18, color: AnivioColour.ink),
              const SizedBox(width: 9),
              Text(
                _sending ? 'جارٍ الإرسال…' : 'إعادة إرسال الرسالة',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: AnivioColour.ink,
                ),
              ),
              if (waiting) ...[
                const SizedBox(width: 9),
                Text(_countdown, style: _countdownFaint),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// .link-btn: rose, 14/800, min-height 40, radius 12.
  Widget _linkButton(String label, {required VoidCallback onTap}) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: AnivioPressable(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14,
            fontWeight: FontWeight.w800,
            color: _rose,
          ),
        ),
      ),
    ),
  );

  /// .bell: 42 at radius 14 with the reference's own crimson dot.
  Widget _emailField({required bool showOk}) {
    final message = _fieldMessage();
    final border = message != null
        ? _errLine
        : (showOk ? _okLine : (_emailFocus.hasFocus ? _focusLine : _line));
    return Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: border),
      ),
      child: Row(
        children: [
          AnivioIcon('mail', size: 19, color: AnivioColour.faint),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _newEmail,
              focusNode: _emailFocus,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submitChange(),
              keyboardType: TextInputType.emailAddress,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.left,
              cursorColor: _rose,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: AnivioColour.ink,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'name@example.com',
                hintStyle: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                  color: AnivioColour.faint,
                ),
              ),
            ),
          ),
          if (message != null)
            AnivioIcon('circle-x', size: 19, color: _rose, strokeWidth: 2.2)
          else if (showOk)
            AnivioIcon(
              'circle-check',
              size: 19,
              color: _green,
              strokeWidth: 2.4,
            ),
        ],
      ),
    );
  }

  /// .icon-hero.green with the reference's own check: a ring and a tick that
  /// draw themselves, 56x56 at stroke 3.4.
  Widget _toastView() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: _toastFill,
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          AnivioIcon(
            _toastWarn ? 'triangle-alert' : 'circle-check',
            size: 20,
            color: _toastWarn ? _amber : _green,
            strokeWidth: _toastWarn ? 2.2 : 2.4,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              _toast ?? '',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                height: 1.6,
                color: AnivioColour.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// .icon-hero's four tones.
enum _HeroTone { crimson }

/// .lede b: the reference's own emphasis.
TextStyle get _bold =>
    TextStyle(fontWeight: FontWeight.w800, color: AnivioColour.ink);

/// .resend-note .cd: Inter 700, muted, LTR.
TextStyle get _countdownStyle => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontWeight: FontWeight.w700,
  color: AnivioColour.muted,
);

/// .btn-ghost .cd: Inter 700, faint, 13.5.
TextStyle get _countdownFaint => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontSize: 13.5,
  fontWeight: FontWeight.w700,
  color: AnivioColour.faint,
);
