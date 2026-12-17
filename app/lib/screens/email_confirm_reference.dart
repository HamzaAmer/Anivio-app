// Email confirmation, rebuilt from the design reference.
//
// Reference: docs/design/extra/email-confirmation.html - six states, each one a
// <section id="screen-NAME">: sent, pending, change, success, expired, offline.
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
// The six states are states of this one screen, as they are in the reference:
// the buttons move between them the way the reference's own script does. The
// demo chips above the phone in the reference file are its review harness, not
// part of the screen, so they are not built here.
//
// Scope: this screen only. The reference gives it no bottom navigation in any
// state, so none is built and the bar stays the shell's chrome.
import 'dart:async';
import 'dart:math' as math;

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

/// The six states of the confirmation flow, in the reference's order.
enum EmailConfirmState { sent, pending, change, success, expired, offline }

// From the reference CSS: this file's own palette names.
Color get _surface => anivioTone(0xFF141418); // --panel
Color get _surface2 => anivioTone(0xFF17171C); // --panel2 (the token value)
Color get _line => anivioTone(0xFF26262E); // --line
Color get _amber => anivioTone(0xFFFBBF24); // --amber (the token gold is #F5C518)
Color get _green => AnivioColour.ok; // --green (#34D399)
Color get _rose => AnivioColour.accent2; // --rose (#FB7185)
const Color _crimson = AnivioColour.accent; // --crimson (#E11D48)
Color get _toastFill => anivioTone(0xFF1D1D23); // .toast background

// The reference's own tints, kept as written.
Color get _roseTint => anivioTone(0x1FE11D48); // rgba(225,29,72,.12)
Color get _roseLine => anivioTone(0x47E11D48); // rgba(225,29,72,.28)
Color get _roseRing => anivioTone(0x8CFB7185); // rgba(251,113,133,.55)
Color get _amberTint => anivioTone(0x1AFBBF24); // rgba(251,191,36,.10)
Color get _amberLine => anivioTone(0x4DFBBF24); // rgba(251,191,36,.30)
Color get _amberWash => anivioTone(0x12FBBF24); // rgba(251,191,36,.07)
Color get _amberBanner => anivioTone(0x52FBBF24); // rgba(251,191,36,.32)
Color get _greenTint => anivioTone(0x1A34D399); // rgba(52,211,153,.10)
Color get _greenLine => anivioTone(0x5234D399); // rgba(52,211,153,.32)
Color get _greenTag => anivioTone(0x4D34D399); // rgba(52,211,153,.30)
Color get _focusLine => anivioTone(0xA6FB7185); // rgba(251,113,133,.65)
Color get _errLine => anivioTone(0xCCE11D48); // rgba(225,29,72,.8)
Color get _okLine => anivioTone(0x8C34D399); // rgba(52,211,153,.55)
Color get _ghostWash => anivioTone(0x08FFFFFF); // rgba(255,255,255,.03)

/// .screen.active: opacity 0 to 1 with a 14px slide, .34s
/// cubic-bezier(.32,.72,.24,1). From the reference CSS.
const Duration _enterDuration = Duration(milliseconds: 340);
const Curve _enterCurve = Cubic(0.32, 0.72, 0.24, 1);

class ReferenceEmailConfirmScreen extends StatefulWidget {
  const ReferenceEmailConfirmScreen({
    super.key,
    this.initialState = EmailConfirmState.sent,
    this.email = 'hamza@example.com',
    this.onBack,
    this.onDone,
    this.auth,
  });

  /// The state the screen opens in. The capture harness renders all six.
  final EmailConfirmState initialState;

  /// The address the flow is about. Placeholder data: the reference's own.
  final String email;

  /// The change state's back button; null leaves it inert.
  final VoidCallback? onBack;

  /// "ابدأ المشاهدة" on the success state.
  final VoidCallback? onDone;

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
  /// .js-countdown: the reference arms 30 seconds on load and after every send.
  static const int _resendSeconds = 30;

  late EmailConfirmState _state = widget.initialState;

  /// The address the flow is about: the signed-in session's when there is
  /// one, else the address the caller opened this screen for (sign-up).
  late String _email = _auth.email ?? widget.email;

  AuthGateway get _auth => widget.auth ?? authGateway;
  int _remaining = _resendSeconds;
  Timer? _tick;

  /// The send-in-flight spinner on the resend button and the two retry buttons.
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

  /// The success state: .success-pop .55s and the check's two strokes, which
  /// finish at 1.0s (circle 0 to .7s, path .55s to 1.0s).
  late final AnimationController _success = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1000),
  );

  @override
  void initState() {
    super.initState();
    _startCountdown();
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
    _success.dispose();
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
    if (_state == EmailConfirmState.success) {
      if (reduced) {
        _success.value = 1;
      } else {
        _success.forward(from: 0);
      }
    } else {
      _success.value = 0;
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

  bool get _fieldValid => _fieldMessage() == null && _newEmail.text.trim().isNotEmpty;

  Future<void> _submitChange() async {
    setState(() => _touched = true);
    if (!_fieldValid || _sending) return;
    final next = _newEmail.text.trim();
    if (!_auth.signedIn) {
      // Without a session there is no server call that moves a pending
      // sign-up to another address; say so instead of pretending.
      _showToast(
          'ما نقدروش نغيّروا البريد قبل تأكيده — أكّد بريدك الحالي أو أنشئ حساب بالبريد الصحيح',
          warn: true);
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

  /// The expired/offline retries: a real re-send of the confirmation mail.
  /// Success lands on the sent state; failure stays put and says why.
  Future<void> _retry({required String toast}) async {
    if (_sending) return;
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
    _go(EmailConfirmState.sent);
    _showToast(toast);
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
                  offset: _toast == null ? const Offset(0, 16 / 60) : Offset.zero,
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

  Widget _body() {
    switch (_state) {
      case EmailConfirmState.sent:
        return _sentBody();
      case EmailConfirmState.pending:
        return _pendingBody();
      case EmailConfirmState.change:
        return _changeBody();
      case EmailConfirmState.success:
        return _successBody();
      case EmailConfirmState.expired:
        return _expiredBody();
      case EmailConfirmState.offline:
        return _offlineBody();
    }
  }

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
            TextSpan(text: '، وتأكد إن العنوان اللي فوق مكتوب صح. الرابط صالح لمدة '),
            TextSpan(text: '24 ساعة', style: _bold),
            TextSpan(text: '.'),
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
      ],
    );
  }

  /// 2) pending: the account before the address is confirmed.
  Widget _pendingBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'المزيد',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 24,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.ink,
                  ),
                ),
              ),
              AnivioPressable(
                onTap: () => _showToast(
                  'عندك إشعار واحد: أكّد بريدك الإلكتروني.',
                  warn: true,
                ),
                child: _bellButton(),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        _profileCard(),
        const SizedBox(height: 16),
        _warnBanner(),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 24, 2, 10),
          child: Text(
            'شنو يشتغل وشنو مقيّد لين تأكد',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: AnivioColour.muted,
            ),
          ),
        ),
        _capabilityRows(),
      ],
    );
  }

  /// 3) change: type a different address and send the mail to it.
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
            const TextSpan(
              text:
                  '\nلو كتبته غلط وقت التسجيل، اكتب الصح هنا ونرسل له رسالة تأكيد جديدة.',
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
          label: 'إرسال رسالة التأكيد',
          busyLabel: 'جارٍ الإرسال…',
          busy: _sending,
          onTap: _fieldValid ? _submitChange : null,
        ),
        const SizedBox(height: 6),
        _linkButton(
          'إلغاء والرجوع',
          onTap: () => _go(EmailConfirmState.sent),
        ),
      ],
    );
  }

  /// 4) success: the address is confirmed.
  Widget _successBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 64),
          child: Center(
            child: AnimatedBuilder(
              animation: _success,
              builder: (context, _) {
                final pop = _success.value == 0
                    ? 0.0
                    : const Cubic(0.34, 1.56, 0.64, 1)
                        .transform((_success.value / 0.55).clamp(0.0, 1.0));
                return Opacity(
                  opacity: pop.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.7 + 0.3 * pop,
                    child: _successHero(),
                  ),
                );
              },
            ),
          ),
        ),
        _title('تم تأكيد بريدك'),
        _lede(const [
          TextSpan(
            text:
                'حسابك صار مؤكد بالكامل. توا تقدر تنشر وتعلّق في المجتمع وتشاهد مع أصدقائك بدون أي قيود.',
          ),
        ]),
        _emailPill('check', iconStroke: 2.4),
        const SizedBox(height: 40),
        _primary(
          label: 'ابدأ المشاهدة',
          icon: 'play',
          iconFilled: true,
          iconStroke: 1.6,
          onTap: widget.onDone ??
              () => _showToast('أهلاً بيك في Anivio — حسابك مؤكد، مشاهدة ممتعة!'),
        ),
      ],
    );
  }

  /// 5) expired: the link is spent or out of date.
  Widget _expiredBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _iconHero('link-2-off', _HeroTone.amber, top: 64),
        _title('الرابط منتهي أو غير صالح'),
        _lede(const [
          TextSpan(
            text:
                'رابط التأكيد هذا انتهت صلاحيته أو انستعمل من قبل. ما فيش مشكلة — اطلب رابط جديد ونرسله لبريدك على طول.',
          ),
        ]),
        _emailPill('mail'),
        const SizedBox(height: 40),
        _primary(
          label: 'إرسال رابط تأكيد جديد',
          busyLabel: 'جارٍ إرسال رابط جديد…',
          busy: _sending,
          icon: 'refresh-cw',
          iconStroke: 2.1,
          onTap: () => _retry(
            toast: 'أرسلنا رابط تأكيد جديد إلى $_email',
          ),
        ),
      ],
    );
  }

  /// 6) offline: confirmation needs a connection.
  Widget _offlineBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _iconHero('wifi-off', _HeroTone.neutral, top: 64),
        _title('ما فيش اتصال'),
        _lede(const [
          TextSpan(
            text:
                'تأكيد البريد يحتاج إنترنت. تأكد من اتصالك وحاول من جديد — حسابك والرسالة اللي وصلتك ما يضيعوش.',
          ),
        ]),
        _hintCard(
          icon: 'download',
          iconColor: AnivioColour.muted,
          body: [
            TextSpan(text: 'اللي نزّلته من قبل يشتغل بدون اتصال من '),
            TextSpan(text: 'التنزيلات', style: _bold),
            TextSpan(
              text: '. التأكيد والنشر في المجتمع يحتاجوا إنترنت.',
            ),
          ],
        ),
        const SizedBox(height: 34),
        _primary(
          label: 'إعادة المحاولة',
          busyLabel: 'جارٍ التحقق من الاتصال…',
          busy: _sending,
          icon: 'refresh-cw',
          iconStroke: 2.1,
          onTap: () => _retry(
            toast: 'رجع الاتصال — رسالة التأكيد في بريدك، افتحها وأكّد حسابك.',
          ),
        ),
      ],
    );
  }

  // ------------------------------------------------------------ components --

  /// .icon-hero: 92x92 at radius 30, one of the reference's four tones.
  Widget _iconHero(String icon, _HeroTone tone, {bool ping = false, double top = 34}) {
    final (bg, line, ink) = switch (tone) {
      _HeroTone.crimson => (_roseTint, _roseLine, _rose),
      _HeroTone.neutral => (_surface2, _line, AnivioColour.muted),
      _HeroTone.amber => (_amberTint, _amberLine, _amber),
      _HeroTone.green => (_greenTint, _greenLine, _green),
    };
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
  }) =>
      Padding(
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
                const _Spinner(dark: false)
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
                const _Spinner(dark: true)
              else
                AnivioIcon(
                  'refresh-cw',
                  size: 18,
                  color: AnivioColour.ink,
                ),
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
  Widget _bellButton() => Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: _surface2,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _line),
            ),
            child: Center(
              child: AnivioIcon('bell', size: 20, color: AnivioColour.ink),
            ),
          ),
          PositionedDirectional(
            top: 10,
            end: 11,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: _crimson,
                shape: BoxShape.circle,
                border: Border.all(color: AnivioColour.bg, width: 2),
              ),
            ),
          ),
        ],
      );

  /// .profile-card: avatar, name with the unverified badge, address, meta.
  Widget _profileCard() => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(AnivioShape.r_card),
          border: Border.all(color: _line),
        ),
        child: Row(
          children: [
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: _roseTint,
                shape: BoxShape.circle,
                border: Border.all(color: anivioTone(0x59E11D48)),
              ),
              child: Center(
                child: Text(
                  'ح',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                    color: _rose,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        'حمزة',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: AnivioColour.ink,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: _amberTint,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: anivioTone(0x59FBBF24)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnivioIcon(
                              'triangle-alert',
                              size: 11,
                              color: _amber,
                              strokeWidth: 2.4,
                            ),
                            SizedBox(width: 4),
                            Text(
                              'غير مؤكد',
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                                color: _amber,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 13,
                      color: AnivioColour.muted,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'عضو منذ 2025 · المستوى 12',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AnivioColour.faint,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );

  /// .warn-banner: the amber card with the resend and the change buttons.
  Widget _warnBanner() {
    final waiting = _remaining > 0;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _amberWash,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _amberBanner),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: EdgeInsets.only(top: 1),
                child: AnivioIcon('mail', size: 22, color: _amber),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'أكّد بريدك الإلكتروني',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w900,
                        color: AnivioColour.ink,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text.rich(
                      TextSpan(
                        children: [
                          const TextSpan(
                            text:
                                'حسابك لسه ما تأكد. أرسلنا رسالة تأكيد إلى ',
                          ),
                          TextSpan(text: _email, style: _bold),
                          const TextSpan(
                            text:
                                ' — افتحها واضغط رابط التأكيد عشان تفتح كل المزايا.',
                          ),
                        ],
                      ),
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 13,
                        height: 1.8,
                        color: AnivioColour.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 5,
                child: AnivioPressable(
                  onTap: waiting || _sending ? null : _resend,
                  child: Opacity(
                    opacity: waiting || _sending ? 0.45 : 1,
                    child: Container(
                      height: 48,
                      decoration: BoxDecoration(
                        color: _crimson,
                        borderRadius:
                            BorderRadius.circular(AnivioShape.r_btn),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_sending) ...[
                            const _Spinner(dark: false),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            'إعادة الإرسال',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: anivioTone(0xFFFFFFFF),
                            ),
                          ),
                          if (waiting) ...[
                            const SizedBox(width: 6),
                            Opacity(
                              opacity: 0.85,
                              child: Text(_countdown, style: _countdownInBanner),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 4,
                child: AnivioPressable(
                  onTap: () => _go(EmailConfirmState.change),
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      color: _ghostWash,
                      borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                      border: Border.all(color: _line),
                    ),
                    child: Center(
                      child: Text(
                        'تغيير البريد',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AnivioColour.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// .rows: what works and what waits for the confirmation.
  Widget _capabilityRows() {
    Widget row({
      required String icon,
      required String title,
      required String sub,
      required bool locked,
    }) {
      return Container(
        constraints: const BoxConstraints(minHeight: 62),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: _surface2,
                borderRadius: BorderRadius.circular(13),
                border: Border.all(color: _line),
              ),
              child: Center(
                child: AnivioIcon(
                  icon,
                  size: 19,
                  color: locked ? AnivioColour.faint : _rose,
                ),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w800,
                      color: locked ? AnivioColour.muted : AnivioColour.ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12,
                      height: 1.6,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (locked)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _amberTint,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: _amberBanner),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnivioIcon(
                      'lock',
                      size: 11,
                      color: _amber,
                      strokeWidth: 2.4,
                    ),
                    SizedBox(width: 4),
                    Text(
                      'مقيّد',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: _amber,
                      ),
                    ),
                  ],
                ),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _greenTint,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: _greenTag),
                ),
                child: Text(
                  'متاح',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: _green,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    const items = [
      ('play', 'المشاهدة والقراءة', 'تابع الحلقات والفصول عادي', false),
      ('bookmark', 'مكتبتك وقائمتك', 'الحفظ والتقدم يشتغلوا', false),
      ('users', 'النشر والتعليق في المجتمع', 'يفتح بعد تأكيد البريد', true),
      ('monitor-play', 'المشاهدة مع الأصدقاء', 'إنشاء الغرف والدعوات بعد التأكيد', true),
    ];

    return Container(
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0) SizedBox(height: 1, child: ColoredBox(color: _line)),
            row(
              icon: items[i].$1,
              title: items[i].$2,
              sub: items[i].$3,
              locked: items[i].$4,
            ),
          ],
        ],
      ),
    );
  }

  /// .input-wrap: 56 high at radius 18, the mail icon, the field, the verdict.
  Widget _emailField({required bool showOk}) {
    final message = _fieldMessage();
    final border = message != null
        ? _errLine
        : (showOk
            ? _okLine
            : (_emailFocus.hasFocus ? _focusLine : _line));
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
  Widget _successHero() {
    return SizedBox(
      width: 92,
      height: 92,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: _greenTint,
          borderRadius: BorderRadius.circular(30),
          border: Border.all(color: _greenLine),
        ),
        child: Center(
          child: AnimatedBuilder(
            animation: _success,
            builder: (context, _) {
              final ring = const Interval(0, 0.7, curve: Cubic(0.65, 0, 0.35, 1))
                  .transform(_success.value.clamp(0.0, 1.0));
              final tick = const Interval(0.55, 1, curve: Cubic(0.65, 0, 0.35, 1))
                  .transform(_success.value.clamp(0.0, 1.0));
              return CustomPaint(
                size: const Size(56, 56),
                painter: _CheckPainter(ring: ring, tick: tick, color: _green),
              );
            },
          ),
        ),
      ),
    );
  }

  /// .toast: one line of confirmation above the bottom edge.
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
enum _HeroTone { crimson, neutral, amber, green }

/// .lede b: the reference's own emphasis.
TextStyle get _bold => TextStyle(
  fontWeight: FontWeight.w800,
  color: AnivioColour.ink,
);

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

/// The banner's countdown: Inter 13 at .85 opacity.
TextStyle get _countdownInBanner => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontSize: 13,
  fontWeight: FontWeight.w700,
  color: anivioTone(0xFFFFFFFF),
);

/// .spinner: an 18 ring with a turning gap, .7s linear.
class _Spinner extends StatefulWidget {
  const _Spinner({required this.dark});

  /// On the ghost button the ring is white at .18 with the rose on top.
  final bool dark;

  @override
  State<_Spinner> createState() => _SpinnerState();
}

class _SpinnerState extends State<_Spinner> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  )..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The ghost button's ring is white at .18 with the rose on top; on the
    // crimson button it is white at .35 with white on top.
    final ring = widget.dark ? anivioTone(0x2EFFFFFF) : anivioTone(0x59FFFFFF);
    final head = widget.dark ? _rose : anivioTone(0xFFFFFFFF);
    return RotationTransition(
      turns: _c,
      child: CustomPaint(
        size: const Size(18, 18),
        painter: _SpinnerPainter(ring: ring, head: head),
      ),
    );
  }
}

/// .spinner's ring: a full circle in the dim colour and a quarter arc in the
/// bright one. Drawn rather than bordered, because a circle-shaped Border
/// cannot carry two colours.
class _SpinnerPainter extends CustomPainter {
  const _SpinnerPainter({required this.ring, required this.head});

  final Color ring;
  final Color head;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromCircle(
      center: Offset(size.width / 2, size.height / 2),
      radius: size.width / 2 - 1.25,
    );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.butt
      ..isAntiAlias = true;
    canvas.drawCircle(rect.center, rect.width / 2, paint..color = ring);
    canvas.drawArc(rect, -math.pi / 2, math.pi / 2, false, paint..color = head);
  }

  @override
  bool shouldRepaint(_SpinnerPainter old) =>
      old.ring != ring || old.head != head;
}

/// The success check: the reference's ring at .45 opacity and its tick, drawn
/// as far as each stroke's own progress allows.
class _CheckPainter extends CustomPainter {
  const _CheckPainter({
    required this.ring,
    required this.tick,
    required this.color,
  });

  final double ring;
  final double tick;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 1.7;
    // circle r=26 in a 56 box, at opacity .45
    if (ring > 0) {
      stroke.color = color.withValues(alpha: 0.45);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        -math.pi / 2,
        2 * math.pi * ring,
        false,
        stroke,
      );
    }
    // path M17 29.5 L24.5 37 L39 21, scaled from the 56 box
    if (tick > 0) {
      stroke.color = color;
      final s = size.width / 56;
      final a = Offset(17 * s, 29.5 * s);
      final b = Offset(24.5 * s, 37 * s);
      final d = Offset(39 * s, 21 * s);
      final path = Path()
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy)
        ..lineTo(d.dx, d.dy);
      for (final metric in path.computeMetrics()) {
        canvas.drawPath(
          metric.extractPath(0, metric.length * tick),
          stroke,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_CheckPainter old) =>
      old.ring != ring || old.tick != tick || old.color != color;
}
