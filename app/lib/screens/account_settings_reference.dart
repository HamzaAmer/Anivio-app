// The account settings screen, rebuilt from the design reference.
//
// Reference: docs/design/settings/account-settings.html ("Anivio — إعدادات
// الحساب"). One screen with a card-style header, the account card, four menu
// groups, and five sheets behind them: change email (form and sent views),
// change password (strength meter and rules), username, accounts and sync, log
// out, and delete. Logging out and deleting end on their own full-screen
// states.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own Lucide
// paths, kept file-local because this page's set is not the shared sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the surface
// #141418, the second line #26262e, the row ink #e8e5ea, the row rule
// rgba(255,255,255,.08), the warning amber #fbbf24, the sheet's #15151a, the
// grab #3c3c45, the close button's rgba(127,127,140,.16), the meter's four
// colours, the sync logos' gradients, the end logo's #881337, and the toast's
// #1d1d23 / #2e2e37.
//
// The three standing rules hold for the surfaces: flat fills, no dark outer
// shadow, no crimson glow of their own. The reference's card shadows are the
// one thing dropped throughout, as on every screen before this one.
//
// The bottom bar is the brief's locked one. This preview draws a glass lens
// with a blur, which the brief's locked bar overrides, so nothing of it is
// taken.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField, TextInputType;

import '../data/app_state.dart' show authGateway, refreshAfterSignOut, userTick;
import '../data/import/import_job.dart';
import '../data/import/import_models.dart';
import '../data/import/import_service.dart';
import '../data/import/import_store.dart' show ImportConnection;
import '../data/auth_gateway.dart';
import '../data/supabase/supabase_client.dart' show AuthErrorKind;
import '../design/sync_app_icons.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_design_system.dart';
import '../design/hold_confirm.dart';
import '../design/sakura_loading.dart';

// From the reference CSS.
Color get _surface => anivioTone(0xFF141418);
Color get _line2 => anivioTone(0xFF26262E);
Color get _rowInk => anivioTone(0xFFE8E5EA);
Color get _rowRule => anivioTone(0x14FFFFFF); // rgba(255,255,255,.08)
Color get _warn => anivioTone(0xFFFBBF24);
Color get _sheetFill => anivioTone(0xFF15151A);
Color get _grabFill => anivioTone(0xFF3C3C45);
Color get _closeBg => anivioTone(0x297F7F8C); // rgba(127,127,140,.16)
Color get _dangerMenu => anivioTone(0x0FE11D48); // rgba(225,29,72,.06)
Color get _dangerLine => anivioTone(0x61E11D48); // rgba(225,29,72,.38)
Color get _rowSub => anivioTone(0xBFFB7185); // rgba(251,113,133,.75)
Color get _okSoft => anivioTone(0x2134D399); // rgba(52,211,153,.13)
Color get _okLine => anivioTone(0x5934D399); // rgba(52,211,153,.35)
Color get _warnSoft => anivioTone(0x1FFBBF24); // rgba(251,191,36,.12)
Color get _warnLine => anivioTone(0x61FBBF24); // rgba(251,191,36,.38)
Color get _meterTrack => anivioTone(0xFF26262E);
Color get _endDeep => anivioTone(0xFF881337);
Color get _toastFill => anivioTone(0xFF1D1D23);
Color get _toastLine => anivioTone(0xFF2E2E37);
Color get _scrim => anivioTone(0x99000000); // rgba(0,0,0,.6)
const Color _white = Color(0xFFFFFFFF);
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
const Color _accentSoft = AnivioColour.accent_soft;
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => AnivioColour.faint;
Color get _line => AnivioColour.line;
Color get _panel => AnivioColour.panel;
Color get _panel2 => AnivioColour.panel2;
Color get _ok => AnivioColour.ok;

/// The reference's icon markup, exactly as its own ICONS table writes it.
abstract final class _Ic {
  static const chevronRight = '<path d="m9 18 6-6-6-6"/>';
  static const chevronDown = '<path d="m6 9 6 6 6-6"/>';
  static const chevronLeft = '<path d="m15 18-6-6 6-6"/>';
  static const mail =
      '<rect width="20" height="16" x="2" y="4" rx="2"/>'
      '<path d="m22 7-8.97 5.7a1.94 1.94 0 0 1-2.06 0L2 7"/>';
  static const mailCheck =
      '<path d="M22 13V6a2 2 0 0 0-2-2H4a2 2 0 0 0-2 '
      '2v12c0 1.1.9 2 2 2h8"/><path d="m22 7-8.97 5.7a1.94 1.94 0 0 1-2.06 '
      '0L2 7"/><path d="m16 19 2 2 4-4"/>';
  static const keyRound =
      '<path d="M2.586 17.414A2 2 0 0 0 2 18.828V21a1 1 0 '
      '0 0 1 1h3a1 1 0 0 0 1-1v-1a1 1 0 0 1 1-1h1a1 1 0 0 0 1-1v-1a1 1 0 0 1 '
      '1-1h.172a2 2 0 0 0 1.414-.586l.814-.814a6.5 6.5 0 1 0-4-4z"/>'
      '<circle cx="16.5" cy="7.5" r=".5" fill="currentColor"/>';
  static const userRound =
      '<circle cx="12" cy="8" r="5"/>'
      '<path d="M20 21a8 8 0 0 0-16 0"/>';
  static const atSign =
      '<circle cx="12" cy="12" r="4"/>'
      '<path d="M16 8v5a3 3 0 0 0 6 0v-1a10 10 0 1 0-4 8"/>';
  static const refreshCw =
      '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 '
      '2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 '
      '9.75 0 0 1-6.74-2.74L3 16"/><path d="M8 16H3v5"/>';
  static const logOut =
      '<path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/>'
      '<polyline points="16 17 21 12 16 7"/><line x1="21" x2="9" y1="12" y2="12"/>';
  static const trash2 =
      '<path d="M3 6h18"/>'
      '<path d="M19 6v14c0 1-1 2-2 2H7c-1 0-2-1-2-2V6"/>'
      '<path d="M8 6V4c0-1 1-2 2-2h4c1 0 2 1 2 2v2"/>'
      '<line x1="10" x2="10" y1="11" y2="17"/><line x1="14" x2="14" y1="11" y2="17"/>';
  static const badgeCheck =
      '<path d="M3.85 8.62a4 4 0 0 1 4.78-4.77 4 4 0 0 '
      '1 6.74 0 4 4 0 0 1 4.78 4.78 4 4 0 0 1 0 6.74 4 4 0 0 1-4.77 4.78 4 4 '
      '0 0 1-6.75 0 4 4 0 0 1-4.78-4.77 4 4 0 0 1 0-6.76Z"/>'
      '<path d="m9 12 2 2 4-4"/>';
  static const eye =
      '<path d="M2.062 12.348a1 1 0 0 1 0-.696 10.75 10.75 0 0 '
      '1 19.876 0 1 1 0 0 1 0 .696 10.75 10.75 0 0 1-19.876 0"/>'
      '<circle cx="12" cy="12" r="3"/>';
  static const eyeOff =
      '<path d="M10.733 5.076a10.744 10.744 0 0 1 11.205 '
      '6.575 1 1 0 0 1 0 .696 10.747 10.747 0 0 1-1.444 2.49"/>'
      '<path d="M14.084 14.158a3 3 0 0 1-4.242-4.242"/>'
      '<path d="M17.479 17.499a10.75 10.75 0 0 1-15.417-5.151 1 1 0 0 1 0-.696 '
      '10.75 10.75 0 0 1 4.446-5.143"/><path d="m2 2 20 20"/>';
  static const triangleAlert =
      '<path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 '
      '14A2 2 0 0 0 4 21h16a2 2 0 0 0 1.73-3"/><path d="M12 9v4"/>'
      '<path d="M12 17h.01"/>';
  static const check = '<path d="M20 6 9 17l-5-5"/>';
  static const x = '<path d="M18 6 6 18"/><path d="m6 6 12 12"/>';
  static const circleCheck =
      '<circle cx="12" cy="12" r="10"/>'
      '<path d="m9 12 2 2 4-4"/>';
  static const circleAlert =
      '<circle cx="12" cy="12" r="10"/>'
      '<line x1="12" x2="12" y1="8" y2="12"/><line x1="12" x2="12.01" y1="16" y2="16"/>';
  static const circle = '<circle cx="12" cy="12" r="10"/>';
  // The approved bar's own five glyphs.
}

/// One of the three apps the sync sheet offers.
class _SyncApp {
  const _SyncApp({
    required this.id,
    required this.provider,
    required this.name,
    required this.ar,
    required this.desc,
    required this.loginHint,
    this.googleGuide,
  });

  final String id;
  final ImportProvider provider;
  final String name;
  final String ar;
  final String desc;
  final String loginHint;

  /// Steps for Google-linked accounts, in the card's own text style.
  /// No Google button exists — no direct Google-token import path is
  /// available for these services; the same account connects by
  /// password once one is set inside the service's own app.
  final String? googleGuide;
}

List<_SyncApp> get _syncApps => [
  _SyncApp(
    id: 'cloud',
    provider: ImportProvider.animeCloud,
    name: 'Anime Cloud',
    ar: 'أنمي كلاود',
    desc: 'سجل المشاهدة ومكتبتك',
    loginHint: 'البريد الإلكتروني',
  ),
  _SyncApp(
    id: 'slayer',
    provider: ImportProvider.animeSlayer,
    name: 'Anime Slayer',
    ar: 'أنمي سلاير',
    desc: 'الحلقات المشاهدة وتقدمك فيها',
    loginHint: 'البريد الإلكتروني',
    googleGuide:
        'حسابك في سلاير مربوط بجوجل؟ ما فيش زر جوجل هنا، لأن سلاير ما يعطيش طريقة ربط مباشرة لتطبيق ثاني — لكن حسابك نفسه يشتغل: '
        '1) افتح سلاير وسجّل دخولك بجوجل. '
        '2) أضِف بريدك (نفس بريد جوجل) في إعدادات حسابك لو ما كانش مضاف. '
        '3) اطلب «نسيت كلمة السر» على نفس البريد وعيّن كلمة سر جديدة. '
        '4) ارجع هنا واربط ببريدك الإلكتروني وكلمة السر الجديدة — نفس حسابك وسجلّك.',
  ),
  _SyncApp(
    id: 'witcher',
    provider: ImportProvider.animeWitcher,
    name: 'Anime Witcher',
    ar: 'أنمي ويتشر',
    desc: 'مكتبتك وآخر ما شاهدته',
    loginHint: 'البريد الإلكتروني',
    googleGuide:
        'حسابك في ويتشر مربوط بجوجل؟ ما فيش زر جوجل هنا، لأن ويتشر ما يعطيش طريقة ربط مباشرة لتطبيق ثاني — لكن حسابك نفسه يشتغل: '
        '1) افتح ويتشر وسجّل دخولك بجوجل. '
        '2) عيّن كلمة سر لحسابك من داخل ويتشر (تغيير كلمة السر). '
        '3) ارجع هنا واربط ببريد جوجل نفسه وكلمة السر اللي عيّنتها — نفس حسابك وسجلّك.',
  ),
];

/// The account settings screen.
class ReferenceAccountSettingsScreen extends StatefulWidget {
  const ReferenceAccountSettingsScreen({
    super.key,
    this.onBack,
    this.onLogin,
    this.onDeleteAccount,
    this.auth,
    this.importer,
    this.job,
  });

  /// Called by the header's round back button; the shell pops.
  final VoidCallback? onBack;

  /// The end states' button (sign in again / start over): the shell opens
  /// the login route. Null keeps the preview's own reset.
  final VoidCallback? onLogin;

  /// The حذف الحساب row: the shell opens the standalone delete flow.
  /// Null keeps this screen's own delete sheet (preview/tests).
  final VoidCallback? onDeleteAccount;

  /// The auth operations; null uses the app's real gateway. Tests inject a
  /// fake so no network is touched.
  final AuthGateway? auth;

  /// The import pipeline behind the sync sheet — the same service and
  /// shared job the Accounts & Sync screen uses, so connection state
  /// is one source of truth on both surfaces. Tests inject fakes.
  final SyncImporter? importer;
  final ImportJob? job;

  @override
  State<ReferenceAccountSettingsScreen> createState() =>
      _ReferenceAccountSettingsScreenState();
}

class _ReferenceAccountSettingsScreenState
    extends State<ReferenceAccountSettingsScreen> {
  /// The account's address; the signed-out line until a session says otherwise.
  String _email = 'غير مسجّل الدخول';
  String? _pendingEmail;

  /// Null until the server reports one (or none is chosen yet).
  String? _username;
  String? _displayName;

  /// Proven passwordless (Google-only) account: no password row
  /// value, no current-password fields, delete needs no password.
  bool _passwordlessOnly = false;

  String get _usernameLabel =>
      _username == null ? 'بدون اسم مستخدم' : '@$_username';
  final Set<String> _syncOpen = {};

  /// Real connection state per service id, read from the shared
  /// import store; absent while loading.
  final Map<String, ImportConnection> _connections = {};
  final Map<String, String> _syncErrors = {};
  String? _disconnectingId;
  String? _confirmDisconnectId;
  final Map<String, TextEditingController> _syncLogins = {
    for (final app in _syncApps) app.id: TextEditingController(),
  };
  final Map<String, TextEditingController> _syncPasswords = {
    for (final app in _syncApps) app.id: TextEditingController(),
  };

  late final SyncImporter _importer = widget.importer ?? ImportService();
  late final ImportJob _job = widget.job ?? sharedImportJob;

  int get _connectedCount =>
      _connections.values.where((c) => c.connected).length;

  String? _sheet; // name | email | password | username | sync | logout | delete
  String? _end; // logout | deleted
  bool _emailSent = false;

  String? _toast;
  Timer? _toastTimer;
  Timer? _userDebounce;

  final TextEditingController _nameCtl = TextEditingController();
  final TextEditingController _emailCtl = TextEditingController();
  final TextEditingController _userCtl = TextEditingController();
  final TextEditingController _curPass = TextEditingController();
  final TextEditingController _newPass = TextEditingController();
  final TextEditingController _confirmPass = TextEditingController();
  final TextEditingController _deleteCtl = TextEditingController();
  final TextEditingController _deletePassCtl = TextEditingController();
  bool _showCur = false;
  bool _showNew = false;
  bool _showConfirm = false;
  String _nameFb = '';
  String _nameFbKind = '';
  String _emailFb = '';
  String _emailFbKind = ''; // ok | err
  String _userFb = '';
  String _userFbKind = '';
  String _passFb = '';
  String _passFbKind = '';

  /// A sheet action is in flight; its button disables until it answers.
  bool _busy = false;

  /// Guards the username availability check against out-of-order answers.
  int _userCheck = 0;

  AuthGateway get _auth => widget.auth ?? authGateway;

  @override
  void initState() {
    super.initState();
    // The card and rows show the real account when there is one; the
    // reference's placeholder values only stand while signed out.
    final email = _auth.email;
    if (email != null) _email = email;
    _loadAccount();
    _lastJobPhase = _job.phase;
    _job.addListener(_onJobChanged);
    _loadSyncConnections();
  }

  ImportJobPhase _lastJobPhase = ImportJobPhase.idle;

  void _onJobChanged() {
    if (!mounted) return;
    final phase = _job.phase;
    // Reload the shared connection state on every phase transition
    // that can change it: connect succeeded (fetching), review
    // waiting, done (new import counts), error (may still be
    // connected). Progress labels within a phase do not reload.
    if (phase != _lastJobPhase &&
        (phase == ImportJobPhase.fetching ||
            phase == ImportJobPhase.done ||
            phase == ImportJobPhase.error ||
            phase == ImportJobPhase.reviewReady)) {
      _loadSyncConnections();
    }
    _lastJobPhase = phase;
    setState(() {});
  }

  /// Connection state comes from the shared import store — the same
  /// one the external sync screen writes — so an account connected
  /// there shows connected here, with its last import.
  Future<void> _loadSyncConnections() async {
    for (final app in _syncApps) {
      try {
        final connection = await _importer.connection(app.provider);
        if (mounted) setState(() => _connections[app.id] = connection);
      } catch (_) {
        if (mounted) {
          setState(
            () => _syncErrors[app.id] =
                'ما قدرنا نقرأ حالة الربط على هذا الجهاز، حاول مرة ثانية.',
          );
        }
      }
    }
  }

  Future<void> _loadAccount() async {
    if (!_auth.signedIn) return;
    // Cached name first: the edit-name row/sheet shows the current
    // name immediately after a restart, before any round-trip.
    final cached = _auth.cachedDisplayName;
    if (cached != null && cached != _displayName && mounted) {
      setState(() => _displayName = cached);
    }
    try {
      final user = await _auth.currentUser();
      if (!mounted) return;
      setState(() {
        if (user?.email != null) _email = user!.email!;
        _pendingEmail = user?.newEmail;
        if (user?.displayName != null) _displayName = user!.displayName;
        _passwordlessOnly = user?.passwordlessOnly ?? false;
      });
    } catch (_) {
      // The session's own email/name are already shown; a failed check
      // changes nothing rather than inventing values.
    }
    // Username separately: a slow/failed username lookup must not
    // delay or discard the display name loaded above.
    try {
      final username = await _auth.username();
      if (mounted) setState(() => _username = username);
    } catch (_) {}
  }

  /// Runs one real sheet action; [onError] gets the classified failure.
  Future<void> _attempt(
    Future<void> Function() call, {
    required void Function(AuthErrorKind kind, Object error) onError,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await call();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      onError(authErrorKind(_auth, e), e);
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
  }

  @override
  void dispose() {
    for (final c in [
      _nameCtl,
      _emailCtl,
      _userCtl,
      _curPass,
      _newPass,
      _confirmPass,
      _deleteCtl,
      _deletePassCtl,
    ]) {
      c.dispose();
    }
    _toastTimer?.cancel();
    _userDebounce?.cancel();
    _job.removeListener(_onJobChanged);
    for (final c in [..._syncLogins.values, ..._syncPasswords.values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _closeSheet() {
    setState(() {
      _sheet = null;
      _emailSent = false;
    });
  }

  static final RegExp _emailRe = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  /// The reference's own reserved addresses.
  static const List<String> _takenEmails = [
    'admin@anivio.app',
    'support@anivio.app',
    'anivio@anivio.app',
  ];

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            // The page's own two radial gradients, as on the screens before
            // this one.
            const Positioned.fill(child: _PageGlow()),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: _end == null
                    ? _settingsScreen()
                    : _endView(_end == 'logout'),
              ),
            ),
            if (_end == null)
              if (_sheet != null) _sheetLayer(),
            if (_toast != null) _toastLayer(),
          ],
        ),
      ),
    );
  }
  // ---------------------------------------------------------------------
  // The screen itself.
  // ---------------------------------------------------------------------

  Widget _settingsScreen() {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 172),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _head(),
          _profileCard(),
          const SizedBox(height: 10),
          _menuGroup([
            _menuButton(
              icon: _Ic.userRound,
              label: 'تعديل الاسم',
              val: _displayName ?? 'بدون اسم',
              valLtr: false,
              chevron: true,
              onTap: _openNameSheet,
            ),
            _menuButton(
              icon: _Ic.mail,
              label: 'تغيير البريد',
              val: _pendingEmail != null ? 'بانتظار التأكيد' : _email,
              chevron: true,
              onTap: () => setState(() => _sheet = 'email'),
            ),
            _menuButton(
              icon: _Ic.keyRound,
              label: 'تغيير كلمة السر',
              val: _passwordlessOnly ? 'عبر Google' : '••••••••',
              chevron: true,
              onTap: () => setState(() => _sheet = 'password'),
            ),
            _menuButton(
              icon: _Ic.atSign,
              label: 'اسم المستخدم',
              val: _usernameLabel,
              chevron: true,
              last: true,
              onTap: () => setState(() => _sheet = 'username'),
            ),
          ]),
          const SizedBox(height: 10),
          _menuGroup([
            _menuButton(
              icon: _Ic.refreshCw,
              label: 'الحسابات والمزامنة',
              val: _connectedCount == 0
                  ? '3 تطبيقات'
                  : '$_connectedCount متصل من 3',
              valLtr: false,
              chevron: true,
              last: true,
              onTap: () {
                _loadSyncConnections();
                setState(() => _sheet = 'sync');
              },
            ),
          ]),
          const SizedBox(height: 10),
          _menuGroup([
            _menuButton(
              icon: _Ic.logOut,
              label: 'تسجيل الخروج',
              last: true,
              onTap: () => setState(() => _sheet = 'logout'),
            ),
          ]),
          const SizedBox(height: 16),
          _menuGroup([
            _menuButton(
              icon: _Ic.trash2,
              label: 'حذف الحساب',
              sub: 'يحذف حسابك وكل بياناتك نهائياً',
              danger: true,
              last: true,
              onTap:
                  widget.onDeleteAccount ??
                  () => setState(() => _sheet = 'delete'),
            ),
          ], danger: true),
        ],
      ),
    );
  }

  /// .app-head: the round back button and the two-line title.
  Widget _head() {
    return Container(
      margin: const EdgeInsets.only(top: 4, bottom: 11),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line2),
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
                color: _panel2,
                shape: BoxShape.circle,
                border: Border.all(color: _line),
              ),
              child: _RefIcon(_Ic.chevronRight, size: 20, color: _ink),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'إعدادات الحساب',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: _ink,
                  ),
                ),
                Text(
                  'بريدك وكلمة سرّك وحساباتك المرتبطة',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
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

  /// .profile-card: avatar, name, handle, email and the verified badge.
  Widget _profileCard() {
    final pending = _pendingEmail != null;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 13, 18, 12),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line2),
      ),
      child: Column(
        children: [
          // The ring is a solid pass, not a shadow: a 2px accent border with a
          // 5px ring of rgba(225,29,72,.22) around it. The ring is painted
          // outside the avatar's 60px box, as the CSS box-shadow is.
          SizedBox(
            width: 60,
            height: 60,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Container(
                  width: 70,
                  height: 70,
                  decoration: BoxDecoration(
                    color: anivioTone(0x38E11D48), // rgba(225,29,72,.22)
                    shape: BoxShape.circle,
                  ),
                ),
                Container(
                  width: 60,
                  height: 60,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: _accent, width: 2),
                  ),
                  child: Image.asset(
                    'assets/profile/avatar.jpg',
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) =>
                        Container(color: anivioTone(0xFF2A1218)),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _displayName ?? 'حسابك',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 20,
              fontWeight: FontWeight.w900,
              height: 1.35,
              color: _ink,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            _usernameLabel,
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 14,
              fontWeight: FontWeight.w800,
              height: 17 / 14,
              color: _accent2,
            ),
          ),
          const SizedBox(height: 7),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _RefIcon(_Ic.mail, size: 16, color: _faint),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  _pendingEmail ?? _email,
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 16 / 13.5,
                    color: _muted,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            decoration: BoxDecoration(
              color: pending ? _warnSoft : _okSoft,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: pending ? _warnLine : _okLine),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _RefIcon(
                  pending ? _Ic.mail : _Ic.badgeCheck,
                  size: 15,
                  color: pending ? _warn : _ok,
                ),
                const SizedBox(width: 7),
                Text(
                  pending ? 'بانتظار تأكيد البريد' : 'بريد مؤكد',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w900,
                    height: 15 / 12.5,
                    color: pending ? _warn : _ok,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// .menu: a card of rows. [danger] swaps the fill, the border and the ink.
  Widget _menuGroup(List<Widget> rows, {bool danger = false}) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: danger ? _dangerMenu : _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: danger ? _dangerLine : _line2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }

  Widget _menuButton({
    required String icon,
    required String label,
    String? sub,
    String? val,
    bool valLtr = true,
    bool chevron = false,
    bool danger = false,
    bool last = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: _rowRule)),
        ),
        child: Row(
          children: [
            _RefIcon(icon, size: 21, color: danger ? _accent2 : _accent2),
            const SizedBox(width: 13),
            if (sub == null)
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    height: 21 / 15,
                    color: danger ? _accent2 : _rowInk,
                  ),
                ),
              )
            else
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        height: 21 / 15,
                        color: _accent2,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      sub,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        height: 18 / 12,
                        color: _rowSub,
                      ),
                    ),
                  ],
                ),
              ),
            if (val != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: Text(
                  val,
                  textDirection: valLtr ? TextDirection.ltr : TextDirection.rtl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: valLtr
                        ? AnivioType.latinFace
                        : AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    height: 16 / 13,
                    color: _faint,
                  ),
                ),
              ),
            if (chevron) ...[
              const SizedBox(width: 6),
              _RefIcon(_Ic.chevronLeft, size: 18, color: _faint),
            ],
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Sheets.
  // ---------------------------------------------------------------------

  Widget _sheetLayer() {
    // Drafts live in this screen's controllers, so closing by scrim
    // tap or drag and reopening shows them again — nothing typed is
    // silently lost.
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: _closeSheet,
        scrimColor: _scrim,
        child: _sheetBody(),
      ),
    );
  }

  Widget _sheetBody() {
    final Widget content;
    switch (_sheet) {
      case 'name':
        content = _nameSheet();
      case 'email':
        content = _emailSheet();
      case 'password':
        content = _passwordSheet();
      case 'username':
        content = _usernameSheet();
      case 'sync':
        content = _syncSheet();
      case 'logout':
        content = _logoutSheet();
      default:
        content = _deleteSheet();
    }
    return Container(
      constraints: const BoxConstraints(maxHeight: 874 * 0.9),
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        // No keyboard inset here: AnivioSheetLayer lifts the whole
        // sheet above the keyboard and reveals the focused field.
        30 + MediaQuery.paddingOf(context).bottom,
      ),
      decoration: BoxDecoration(
        color: _sheetFill,
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AnivioRadius.sheet),
        ),
        border: Border(top: BorderSide(color: _line2)),
      ),
      child: SingleChildScrollView(child: content),
    );
  }

  Widget _grab() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Center(
        child: Container(
          width: 44,
          height: 5,
          decoration: BoxDecoration(
            color: _grabFill,
            borderRadius: BorderRadius.circular(99),
          ),
        ),
      ),
    );
  }

  Widget _sheetHead(String title, {Color? colour}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 18,
                fontWeight: FontWeight.w900,
                height: 22 / 18,
                color: colour ?? _ink,
              ),
            ),
          ),
          GestureDetector(
            onTap: _closeSheet,
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _closeBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _line),
              ),
              child: _RefIcon(_Ic.x, size: 20, color: _ink),
            ),
          ),
        ],
      ),
    );
  }

  Widget _note(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13.5,
          height: 1.8,
          color: _muted,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Edit display name.
  // ---------------------------------------------------------------------

  void _openNameSheet() {
    _nameCtl.text = _displayName ?? '';
    _nameFb = '';
    _nameFbKind = '';
    setState(() => _sheet = 'name');
  }

  Widget _nameSheet() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grab(),
        _sheetHead('تعديل الاسم'),
        _note(
          'هذا الاسم اللي يظهر في حسابك وملفك والترحيب بيك، وهو غير اسم المستخدم $_usernameLabel.',
        ),
        _fieldLabel('الاسم', top: 0),
        _field(
          controller: _nameCtl,
          hint: 'اسمك',
          ltr: false,
          kind: _nameFbKind,
          onChanged: _validateName,
        ),
        _feedback(_nameFb, _nameFbKind),
        const SizedBox(height: 18),
        _button(
          label: _busy ? 'جارٍ الحفظ…' : 'حفظ الاسم',
          busy: _busy,
          primary: true,
          enabled: _nameFbKind == 'ok' && !_busy,
          onTap: _saveName,
        ),
      ],
    );
  }

  void _validateName(String raw) {
    final v = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    setState(() {
      if (v.isEmpty) {
        _nameFb = 'اكتب اسمك أولاً';
        _nameFbKind = 'err';
      } else if (v.length < 2) {
        _nameFb = 'الاسم قصير هلبا — حرفين على الأقل';
        _nameFbKind = 'err';
      } else if (v.length > 40) {
        _nameFb = 'الاسم طويل هلبا — 40 حرفاً بالكثير';
        _nameFbKind = 'err';
      } else if (v == _displayName) {
        _nameFb = 'هذا اسمك الحالي أصلاً';
        _nameFbKind = 'err';
      } else {
        _nameFb = 'جاهز للحفظ';
        _nameFbKind = 'ok';
      }
    });
  }

  void _saveName() {
    final next = _nameCtl.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    _attempt(
      () async {
        final saved = await _auth.updateDisplayName(next);
        if (!mounted) return;
        setState(() {
          // The card (and every screen reading currentUser) shows the
          // server's name from here on.
          _displayName = saved ?? next;
          _nameFb = '';
          _nameFbKind = '';
          _sheet = null;
        });
        // Profile, my-profile and the home greeting listen to
        // userTick and re-read currentUser, so the new name shows
        // there without an app restart.
        userTick.value++;
        _showToast('تم حفظ اسمك');
      },
      onError: (kind, _) {
        setState(() {
          _nameFb = authErrorMessageAr(kind);
          _nameFbKind = 'err';
        });
      },
    );
  }

  // ---------------------------------------------------------------------
  // Change email.
  // ---------------------------------------------------------------------

  Widget _emailSheet() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grab(),
        _sheetHead('تغيير البريد'),
        if (!_emailSent) ...[
          _note(
            'بنرسل رابط تأكيد لبريدك الجديد، ويبقى بريدك الحالي فعّالاً حتى تؤكده.',
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _line),
            ),
            child: Row(
              children: [
                _RefIcon(_Ic.mail, size: 17, color: _accent2),
                const SizedBox(width: 9),
                Text(
                  'البريد الحالي',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 17 / 13.5,
                    color: _muted,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    _email,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.left,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      height: 17 / 13.5,
                      color: _ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
          _fieldLabel('البريد الجديد', top: 14),
          _field(
            controller: _emailCtl,
            hint: 'name@example.com',
            ltr: true,
            kind: _emailFbKind,
            onChanged: _validateEmail,
          ),
          _feedback(_emailFb, _emailFbKind),
          const SizedBox(height: 18),
          _button(
            label: 'إرسال رابط التأكيد',
            primary: true,
            enabled: _emailFbKind == 'ok' && !_busy,
            onTap: _sendEmail,
          ),
        ] else ...[
          _sentView(
            icon: _Ic.mailCheck,
            title: 'تحقق من بريدك',
            body: 'أرسلنا رابط التأكيد إلى ',
            emphasis: _pendingEmail ?? '',
            tail: '. اضغط الرابط في الرسالة ويتغيّر بريدك على طول.',
          ),
          const SizedBox(height: 18),
          _button(
            label: 'تأكيد البريد الآن',
            primary: true,
            enabled: !_busy,
            onTap: _confirmEmail,
          ),
          const SizedBox(height: 10),
          _button(
            label: 'إعادة إرسال الرابط',
            primary: false,
            enabled: !_busy,
            onTap: _resendEmail,
          ),
        ],
      ],
    );
  }

  void _validateEmail(String raw) {
    final v = raw.trim().toLowerCase();
    setState(() {
      if (v.isEmpty) {
        _emailFb = '';
        _emailFbKind = '';
      } else if (!_emailRe.hasMatch(v)) {
        _emailFb = 'صيغة البريد غير صحيحة — تأكد من @ والنطاق';
        _emailFbKind = 'err';
      } else if (v == _email) {
        _emailFb = 'هذا بريدك الحالي أصلاً';
        _emailFbKind = 'err';
      } else if (_takenEmails.contains(v)) {
        _emailFb = 'هذا البريد مستخدم في حساب آخر';
        _emailFbKind = 'err';
      } else {
        _emailFb = 'صيغة صحيحة — بنرسل رابط تأكيد لهذا البريد';
        _emailFbKind = 'ok';
      }
    });
  }

  void _sendEmail() {
    final next = _emailCtl.text.trim().toLowerCase();
    _attempt(
      () async {
        final pending = await _auth.updateEmail(next);
        if (!mounted) return;
        setState(() {
          _pendingEmail = pending ?? next;
          _emailSent = true;
        });
        _showToast('أرسلنا رابط التأكيد إلى بريدك الجديد');
      },
      onError: (kind, _) {
        setState(() {
          _emailFb = kind == AuthErrorKind.alreadyRegistered
              ? 'هذا البريد مستخدم في حساب آخر'
              : authErrorMessageAr(kind);
          _emailFbKind = 'err';
        });
      },
    );
  }

  /// The sent view's confirm button checks with the server whether the
  /// link was opened; it does not confirm anything by itself.
  void _confirmEmail() {
    _attempt(() async {
      final user = await _auth.currentUser();
      if (!mounted) return;
      if (user != null && user.newEmail == null && user.email != null) {
        setState(() {
          _email = user.email!;
          _pendingEmail = null;
          _emailSent = false;
          _emailCtl.clear();
          _emailFb = '';
          _emailFbKind = '';
          _sheet = null;
        });
        _showToast('تم تأكيد بريدك الجديد');
      } else {
        _showToast('ما تأكدش البريد بعد — افتح رابط التأكيد في بريدك الجديد');
      }
    }, onError: (kind, _) => _showToast(authErrorMessageAr(kind)));
  }

  void _resendEmail() {
    final pending = _pendingEmail;
    if (pending == null) return;
    _attempt(() async {
      await _auth.resendEmailChange(pending);
      if (!mounted) return;
      _showToast('أعدنا إرسال رابط التأكيد');
    }, onError: (kind, _) => _showToast(authErrorMessageAr(kind)));
  }

  // ---------------------------------------------------------------------
  // Username.
  // ---------------------------------------------------------------------

  Widget _usernameSheet() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grab(),
        _sheetHead('اسم المستخدم'),
        _note(
          'يظهر في ملفك والمجتمع. حروف إنجليزية صغيرة وأرقام وشرطة سفلية، من 3 إلى 20 حرفاً.',
        ),
        _fieldLabel('اسم المستخدم الجديد', top: 0),
        Stack(
          children: [
            _field(
              controller: _userCtl,
              hint: 'hamza',
              ltr: true,
              kind: _userFbKind,
              paddingLeft: 34,
              onChanged: _validateUsername,
            ),
            Positioned(
              left: 15,
              top: 0,
              bottom: 0,
              child: Center(
                child: Text(
                  '@',
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: _faint,
                  ),
                ),
              ),
            ),
          ],
        ),
        _feedback(_userFb, _userFbKind),
        const SizedBox(height: 18),
        _button(
          label: 'حفظ اسم المستخدم',
          primary: true,
          enabled: _userFbKind == 'ok' && !_busy,
          onTap: _saveUsername,
        ),
      ],
    );
  }

  static final RegExp _userRe = RegExp(r'^[a-z0-9_]{3,20}$');
  static const List<String> _takenUsernames = [
    'admin',
    'anivio',
    'support',
    'moderator',
    'hamzah',
  ];

  void _validateUsername(String raw) {
    final v = raw.trim().toLowerCase();
    final check = ++_userCheck;
    setState(() {
      if (v.isEmpty) {
        _userFb = '';
        _userFbKind = '';
      } else if (!_userRe.hasMatch(v)) {
        _userFb = 'من 3 إلى 20 حرفاً: حروف إنجليزية صغيرة وأرقام وشرطة سفلية';
        _userFbKind = 'err';
      } else if (v == _username) {
        _userFb = 'هذا اسمك الحالي أصلاً';
        _userFbKind = 'err';
      } else if (_takenUsernames.contains(v)) {
        _userFb = 'هذا الاسم محجوز — جرّب غيره';
        _userFbKind = 'err';
      } else {
        // Format is fine; availability is the server's word, not a guess.
        _userFb = 'جاري التحقق من التوفر…';
        _userFbKind = '';
      }
    });
    _userDebounce?.cancel();
    if (_userFbKind == 'err' || v.isEmpty) return;
    // Debounced: one availability request per pause in typing,
    // not one per keystroke.
    _userDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted || check != _userCheck) return;
      _auth
          .usernameAvailable(v)
          .then((available) {
            if (!mounted || check != _userCheck) return;
            setState(() {
              _userFb = available ? '@$v متاح' : 'هذا الاسم مستخدم — جرّب غيره';
              _userFbKind = available ? 'ok' : 'err';
            });
          })
          .catchError((Object e) {
            if (!mounted || check != _userCheck) return;
            setState(() {
              _userFb = authErrorMessageAr(authErrorKind(_auth, e));
              _userFbKind = 'err';
            });
          });
    });
  }

  void _saveUsername() {
    final next = _userCtl.text.trim().toLowerCase();
    _attempt(
      () async {
        await _auth.setUsername(next);
        if (!mounted) return;
        setState(() {
          _username = next;
          _userCtl.clear();
          _userFb = '';
          _userFbKind = '';
          _sheet = null;
        });
        userTick.value++;
        _showToast('صار اسمك @$_username');
      },
      onError: (kind, e) {
        final m = '$e'.toLowerCase();
        setState(() {
          _userFb = m.contains('30 days')
              ? 'تقدر تغيّر اسم المستخدم مرة كل 30 يوم'
              : m.contains('taken')
              ? 'هذا الاسم مستخدم — جرّب غيره'
              : m.contains('reserved')
              ? 'هذا الاسم محجوز — جرّب غيره'
              : authErrorMessageAr(kind);
          _userFbKind = 'err';
        });
      },
    );
  }

  // ---------------------------------------------------------------------
  // Log out.
  // ---------------------------------------------------------------------

  Widget _logoutSheet() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grab(),
        _sentView(
          icon: _Ic.logOut,
          title: 'تسجيل الخروج؟',
          body: 'بتنسجل خروجك من حساب ',
          emphasis: _usernameLabel,
          tail: ' على هذا الجهاز. تقدمك ومكتبتك بيبقوا محفوظين في حسابك.',
          top: 4,
        ),
        const SizedBox(height: 18),
        HoldConfirmButton(
          label: 'تسجيل الخروج',
          enabled: !_busy,
          busy: _busy,
          onConfirmed: _logout,
        ),
        const SizedBox(height: 10),
        _button(label: 'إلغاء', primary: false, onTap: _closeSheet),
      ],
    );
  }

  // ---------------------------------------------------------------------
  // Change password.
  // ---------------------------------------------------------------------

  Widget _passwordSheet() {
    if (_passwordlessOnly) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _grab(),
          _sheetHead('كلمة السر'),
          _note(
            'حسابك مسجّل عبر Google وما عنداش كلمة سر في Anivio. '
            'لو تبي تضيف كلمة سر، استعمل «نسيت كلمة السر» في شاشة '
            'تسجيل الدخول وحيوصلك رابط تعيين على بريدك.',
          ),
          const SizedBox(height: 18),
          _button(label: 'تمام', primary: true, onTap: _closeSheet),
        ],
      );
    }
    final nw = _newPass.text;
    final rules = _passRules(nw);
    final score = _passScore(nw, rules);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grab(),
        _sheetHead('تغيير كلمة السر'),
        _fieldLabel('كلمة السر الحالية', top: 6),
        _passField(
          controller: _curPass,
          shown: _showCur,
          onEye: () => setState(() => _showCur = !_showCur),
          onChanged: (_) => _validatePassword(),
        ),
        _fieldLabel('كلمة السر الجديدة'),
        _passField(
          controller: _newPass,
          shown: _showNew,
          onEye: () => setState(() => _showNew = !_showNew),
          onChanged: (_) => _validatePassword(),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (var i = 0; i < 4; i++) ...[
              if (i > 0) const SizedBox(width: 5),
              Expanded(
                child: Container(
                  height: 5,
                  decoration: BoxDecoration(
                    color: i < score ? _meterColours[score] : _meterTrack,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 10),
            SizedBox(
              width: 52,
              child: Text(
                nw.isEmpty ? 'القوة' : _meterLabels[score],
                textAlign: TextAlign.left,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w900,
                  height: 15 / 12.5,
                  color: nw.isEmpty ? _faint : _meterColours[score],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(height: 7),
          Row(
            children: [
              _RefIcon(
                rules[i] ? _Ic.circleCheck : _Ic.circle,
                size: 15,
                color: rules[i] ? _ok : _faint,
              ),
              const SizedBox(width: 8),
              Text(
                _ruleLabels[i],
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 16 / 13,
                  color: rules[i] ? _ok : _faint,
                ),
              ),
            ],
          ),
        ],
        _fieldLabel('تأكيد كلمة السر الجديدة'),
        _passField(
          controller: _confirmPass,
          shown: _showConfirm,
          onEye: () => setState(() => _showConfirm = !_showConfirm),
          onChanged: (_) => _validatePassword(),
        ),
        _feedback(_passFb, _passFbKind),
        const SizedBox(height: 18),
        _button(
          label: 'حفظ كلمة السر الجديدة',
          primary: true,
          enabled: _passFbKind == 'ok' && !_busy,
          onTap: _savePassword,
        ),
      ],
    );
  }

  static final List<Color> _meterColours = [
    anivioTone(0xFF26262E),
    AnivioColors.accent,
    anivioTone(0xFFF59E0B),
    anivioTone(0xFFA3E635),
    anivioTone(0xFF34D399),
  ];
  static const List<String> _meterLabels = [
    'القوة',
    'ضعيفة',
    'متوسطة',
    'قوية',
    'ممتازة',
  ];
  static const List<String> _ruleLabels = [
    '8 أحرف على الأقل',
    'حروف وأرقام معاً',
    'رمز واحد على الأقل مثل ! أو #',
  ];

  /// The reference's three rules: length, letters with digits, a symbol.
  List<bool> _passRules(String nw) => [
    nw.length >= 8,
    RegExp(r'[A-Za-z\u0600-\u06FF]').hasMatch(nw) &&
        RegExp(r'[0-9\u0660-\u0669]').hasMatch(nw),
    RegExp(r'[^A-Za-z0-9\u0600-\u06FF\u0660-\u0669]').hasMatch(nw),
  ];

  /// The reference's score: one for length, one for twelve, one for the mix,
  /// one for the symbol, and a floor of one once anything is typed.
  int _passScore(String nw, List<bool> rules) {
    var score = 0;
    if (nw.length >= 8) score++;
    if (nw.length >= 12) score++;
    if (rules[1]) score++;
    if (rules[2]) score++;
    if (nw.isNotEmpty && score == 0) score = 1;
    return score;
  }

  void _logout() {
    _attempt(() async {
      await _auth.signOut();
      refreshAfterSignOut();
      if (!mounted) return;
      setState(() {
        _sheet = null;
        _end = 'logout';
      });
    }, onError: (kind, _) => _showToast(authErrorMessageAr(kind)));
  }

  void _savePassword() {
    final email = _auth.email;
    if (email == null) {
      setState(() {
        _passFb = authErrorMessageAr(AuthErrorKind.notSignedIn);
        _passFbKind = 'err';
      });
      return;
    }
    _attempt(
      () async {
        // The current password is verified by signing in with it; only then
        // is the new one set. A wrong current password changes nothing.
        await _auth.signIn(email, _curPass.text);
        await _auth.updatePassword(_newPass.text);
        if (!mounted) return;
        setState(() {
          _curPass.clear();
          _newPass.clear();
          _confirmPass.clear();
          _passFb = '';
          _passFbKind = '';
          _sheet = null;
        });
        _showToast('تم تغيير كلمة السر');
      },
      onError: (kind, _) {
        setState(() {
          _passFb = kind == AuthErrorKind.wrongCredentials
              ? 'كلمة السر الحالية مش صحيحة'
              : authErrorMessageAr(kind);
          _passFbKind = 'err';
        });
      },
    );
  }

  void _deleteAccount() {
    if (_busy || _deleteCtl.text.trim() != 'حذف') return;
    if (!_passwordlessOnly && _deletePassCtl.text.isEmpty) return;
    _attempt(
      () async {
        await _auth.deleteAccount(
          password: _passwordlessOnly ? null : _deletePassCtl.text,
        );
        refreshAfterSignOut();
        if (!mounted) return;
        setState(() {
          _sheet = null;
          _end = 'deleted';
        });
      },
      onError: (kind, _) {
        // Includes the missing delete_account RPC: the account was NOT
        // deleted, and the sheet stays up saying so.
        _showToast(
          kind == AuthErrorKind.offline ||
                  kind == AuthErrorKind.notConfigured ||
                  kind == AuthErrorKind.notSignedIn
              ? authErrorMessageAr(kind)
              : 'ما تمّش الحذف — حسابك ما انحذفش، حاول مرة ثانية',
        );
      },
    );
  }

  void _validatePassword() {
    final cur = _curPass.text;
    final nw = _newPass.text;
    final cf = _confirmPass.text;
    final rules = _passRules(nw);
    setState(() {
      if (nw.isNotEmpty && cur.isNotEmpty && nw == cur) {
        _passFb = 'كلمة السر الجديدة نفس الحالية — اختر وحدة مختلفة';
        _passFbKind = 'err';
      } else if (cf.isNotEmpty && nw != cf) {
        _passFb = 'التأكيد ما يطابقش كلمة السر الجديدة';
        _passFbKind = 'err';
      } else if (cf.isNotEmpty &&
          nw.isNotEmpty &&
          nw == cf &&
          rules[0] &&
          rules[1]) {
        _passFb = 'جاهزة للحفظ';
        _passFbKind = 'ok';
      } else {
        _passFb = '';
        _passFbKind = '';
      }
    });
  }

  // ---------------------------------------------------------------------
  // Accounts and sync.
  // ---------------------------------------------------------------------

  Widget _syncSheet() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grab(),
        _sheetHead('الحسابات والمزامنة'),
        for (final app in _syncApps) _syncCard(app),
      ],
    );
  }

  Widget _syncCard(_SyncApp app) {
    final connected = _connections[app.id]?.connected ?? false;
    final open = _syncOpen.contains(app.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 13),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() {
              if (open) {
                _syncOpen.remove(app.id);
              } else {
                _syncOpen.add(app.id);
              }
            }),
            child: Container(
              constraints: const BoxConstraints(minHeight: 76),
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  // Official app icon (user 2026-12-15), same 48 tile.
                  ClipRRect(
                    borderRadius: BorderRadius.circular(15),
                    child: Image.memory(
                      switch (app.id) {
                        'slayer' => slayerIconBytes,
                        'witcher' => witcherIconBytes,
                        _ => cloudIconBytes,
                      },
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                app.ar,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: AnivioType.arabicFace,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  height: 20 / 16,
                                  color: _ink,
                                ),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              app.name,
                              style: TextStyle(
                                fontFamily: AnivioType.latinFace,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                height: 15 / 12,
                                color: _faint,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          app.desc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 12.5,
                            height: 16 / 12.5,
                            color: _muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (connected) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _okSoft,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: _okLine),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _RefIcon(_Ic.check, size: 13, color: _ok),
                          const SizedBox(width: 6),
                          Text(
                            'متصل',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              height: 14 / 11.5,
                              color: _ok,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Transform.rotate(
                    angle: open ? 3.14159265 : 0,
                    child: _RefIcon(_Ic.chevronDown, size: 20, color: _faint),
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 17),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    connected
                        ? _connectedLine(app)
                        : 'سجّل دخولك بحسابك في ${app.ar} وسيستورد Anivio سجل مشاهدتك وتقدمك تلقائياً.',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13,
                      height: 1.75,
                      color: _muted,
                    ),
                  ),
                  if (!connected && app.googleGuide != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      app.googleGuide!,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 13,
                        height: 1.75,
                        color: _muted,
                      ),
                    ),
                  ],
                  const SizedBox(height: 13),
                  if (connected) ...[
                    _button(
                      label: _syncPrimaryLabel(app),
                      primary: true,
                      enabled: _syncPrimaryEnabled(app),
                      onTap: () => _syncNow(app),
                    ),
                    const SizedBox(height: 10),
                    if (_confirmDisconnectId == app.id) ...[
                      HoldConfirmButton(
                        label: 'قطع ربط ${app.ar}',
                        enabled:
                            _disconnectingId == null &&
                            !_job.isRunning &&
                            !_job.reviewPending,
                        busy: _disconnectingId == app.id,
                        busyLabel: 'جارٍ قطع الربط…',
                        onConfirmed: () => _disconnect(app),
                      ),
                      const SizedBox(height: 10),
                      _button(
                        label: 'إلغاء',
                        primary: false,
                        onTap: () =>
                            setState(() => _confirmDisconnectId = null),
                      ),
                    ] else
                      _button(
                        label: _disconnectingId == app.id
                            ? 'جارٍ قطع الربط…'
                            : 'قطع الربط',
                        busy: _disconnectingId == app.id,
                        primary: false,
                        enabled:
                            _disconnectingId == null &&
                            !_job.isRunning &&
                            !_job.reviewPending,
                        onTap: () =>
                            setState(() => _confirmDisconnectId = app.id),
                      ),
                  ] else if (!_syncConfigured(app))
                    Text(
                      'الاتصال مش مضبوط في هذا الإصدار، فما نقدروش نربط حسابك بـ${app.ar} توا.',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 13,
                        height: 1.75,
                        fontWeight: FontWeight.w700,
                        color: _accent2,
                      ),
                    )
                  else ...[
                    _syncField(app, mail: true),
                    const SizedBox(height: 10),
                    _syncField(app, mail: false),
                    const SizedBox(height: 10),
                    _button(
                      label: _job.isFor(app.provider) && _job.isRunning
                          ? _job.label
                          : 'ربط الحساب واستيراد التقدم',
                      primary: true,
                      enabled: !_job.isRunning && !_job.reviewPending,
                      onTap: () => _connect(app),
                    ),
                  ],
                  if (_syncError(app) != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _syncError(app)!,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 13,
                        height: 1.75,
                        fontWeight: FontWeight.w700,
                        color: _accent2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  bool _syncConfigured(_SyncApp app) => switch (app.provider) {
    ImportProvider.animeCloud => true,
    ImportProvider.animeSlayer => _importer.slayerConfigured,
    ImportProvider.animeWitcher => _importer.witcherConfigured,
  };

  String? _syncError(_SyncApp app) =>
      _syncErrors[app.id] ??
      (_job.isFor(app.provider) &&
              (_job.phase == ImportJobPhase.error || _job.reviewPending)
          ? _job.error
          : null);

  String _connectedLine(_SyncApp app) {
    final c = _connections[app.id];
    final who = c?.displayName;
    final last = c?.lastImportAt;
    final counts = c?.lastImportTitles;
    return 'حسابك مربوط${who == null ? '' : ' بـ $who'}. '
        '${last == null ? 'لسا ما صارش استيراد.' : 'آخر مزامنة: ${_relativeAr(last)}.'}'
        '${counts == null ? '' : ' استُورد $counts عملًا (${c!.lastImportEpisodes ?? 0} حلقة).'}';
  }

  String _relativeAr(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'الآن';
    if (d.inMinutes < 60) return 'منذ ${d.inMinutes} دقيقة';
    if (d.inHours < 24) return 'منذ ${d.inHours} ساعة';
    if (d.inDays < 30) return 'منذ ${d.inDays} يوم';
    return '${at.year}/${at.month}/${at.day}';
  }

  String _syncPrimaryLabel(_SyncApp app) {
    if (_job.isFor(app.provider) && _job.isRunning) return _job.label;
    if (_job.isFor(app.provider) && _job.reviewPending) {
      return 'مراجعة الاستيراد (${_job.reviewItems.length} عملًا) في صفحة المزامنة';
    }
    return 'مزامنة الآن';
  }

  bool _syncPrimaryEnabled(_SyncApp app) =>
      !_job.isRunning && !_job.reviewPending && _disconnectingId == null;

  /// Connect + fetch + match as the shared background job, exactly as
  /// the external sync screen starts it; the review waits there (and
  /// on this card) until the user confirms it.
  void _connect(_SyncApp app) {
    final login = _syncLogins[app.id]!.text.trim();
    final password = _syncPasswords[app.id]!.text;
    if (login.isEmpty || password.isEmpty) {
      setState(() => _syncErrors[app.id] = 'أدخل بيانات الدخول أولاً.');
      return;
    }
    setState(() => _syncErrors.remove(app.id));
    // The password served its one login call; never keep it in the
    // field (the closure copy is dropped with the job run).
    _syncPasswords[app.id]!.clear();
    _job.start(
      importer: _importer,
      provider: app.provider,
      connect: () async {
        final connection = await _importer.connect(
          app.provider,
          login: login,
          password: password,
        );
        if (mounted) {
          setState(() => _connections[app.id] = connection);
        }
      },
    );
  }

  void _syncNow(_SyncApp app) {
    setState(() => _syncErrors.remove(app.id));
    _job.start(importer: _importer, provider: app.provider);
  }

  Future<void> _disconnect(_SyncApp app) async {
    // Same guard as the external sync screen: never disconnect
    // under a running or pending-review import.
    if (_disconnectingId != null || _job.isRunning || _job.reviewPending) {
      return;
    }
    setState(() {
      _disconnectingId = app.id;
      _confirmDisconnectId = null;
    });
    try {
      await _importer.disconnect(app.provider);
      _syncLogins[app.id]!.clear();
      _syncPasswords[app.id]!.clear();
      _syncErrors.remove(app.id);
      _job.clearFinished(app.provider);
      await _loadSyncConnections();
      if (mounted) _showToast('قطعنا ربط ${app.ar}');
    } catch (_) {
      if (mounted) {
        setState(
          () => _syncErrors[app.id] = 'ما تمّش قطع الربط، حاول مرة ثانية.',
        );
      }
    } finally {
      if (mounted) setState(() => _disconnectingId = null);
    }
  }

  /// The card's field, exactly as designed — a real text field now:
  /// it was a placeholder Text, so taps did nothing and nothing
  /// could be typed (device 2026-12-15).
  Widget _syncField(_SyncApp app, {required bool mail}) {
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        color: anivioTone(0xFF0C0C0F), // .sync-body .field
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line2),
      ),
      child: TextField(
        controller: mail ? _syncLogins[app.id] : _syncPasswords[app.id],
        obscureText: !mail,
        keyboardType: mail ? TextInputType.emailAddress : TextInputType.text,
        textAlign: TextAlign.left,
        textDirection: TextDirection.ltr,
        cursorColor: _accent,
        style: TextStyle(
          fontFamily: AnivioType.latinFace,
          fontSize: 14.5,
          height: 18 / 14.5,
          color: _ink,
        ),
        decoration: InputDecoration(
          hintText: mail ? app.loginHint : 'كلمة السر',
          hintStyle: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14.5,
            height: 18 / 14.5,
            color: _faint,
          ),
          isDense: true,
          // Full-height tap area: the whole 52px field focuses,
          // not just the text line in its middle.
          contentPadding: const EdgeInsets.symmetric(vertical: 16),
          border: InputBorder.none,
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Delete the account.
  // ---------------------------------------------------------------------

  Widget _deleteSheet() {
    final armed =
        _deleteCtl.text.trim() == 'حذف' &&
        (_passwordlessOnly || _deletePassCtl.text.isNotEmpty);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _grab(),
        _sheetHead('حذف الحساب', colour: _accent2),
        Column(
          children: [
            const SizedBox(height: 2),
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _accentSoft,
                shape: BoxShape.circle,
                border: Border.all(color: anivioTone(0x66E11D48)),
              ),
              child: _RefIcon(_Ic.triangleAlert, size: 32, color: _accent2),
            ),
            const SizedBox(height: 16),
            Text(
              'هذا الإجراء نهائي',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 18,
                fontWeight: FontWeight.w900,
                height: 22 / 18,
                color: _ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'أول ما تحذف حسابك، بينحذف معاه كل شيء وما فيش طريقة ترجّعه:',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                height: 1.85,
                color: _muted,
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
        for (var i = 0; i < 4; i++) ...[
          if (i > 0) const SizedBox(height: 9),
          Row(
            children: [
              _RefIcon(_Ic.x, size: 16, color: _accent2),
              const SizedBox(width: 9),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(text: _deleteLines[i]),
                      if (i == 0)
                        TextSpan(
                          text: ' \u2066$_usernameLabel\u2069',
                          style: TextStyle(
                            fontFamily: AnivioType.latinFace,
                            color: _muted,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 17 / 13.5,
                    color: _muted,
                  ),
                ),
              ),
            ],
          ),
        ],
        // .delete-list carries a 6px bottom margin before the label.
        const SizedBox(height: 6),
        _fieldLabel('للتأكيد، أكتب «حذف»'),
        _field(
          controller: _deleteCtl,
          hint: 'حذف',
          hintArabic: true,
          ltr: false,
          onChanged: (_) => setState(() {}),
        ),
        if (!_passwordlessOnly) ...[
          _fieldLabel('كلمة السر الحالية (إلزامية لحساب البريد)'),
          _passField(
            controller: _deletePassCtl,
            shown: _showCur,
            onEye: () => setState(() => _showCur = !_showCur),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 18),
        HoldConfirmButton(
          label: 'حذف حسابي نهائياً',
          enabled: armed && !_busy,
          busy: _busy,
          busyLabel: 'جارٍ حذف الحساب…',
          onConfirmed: _deleteAccount,
        ),
        const SizedBox(height: 10),
        _button(label: 'إلغاء، بنخليه', primary: false, onTap: _closeSheet),
      ],
    );
  }

  static const List<String> _deleteLines = [
    'ملفك الشخصي واسم المستخدم',
    'سجل مشاهدتك وتقدمك في كل الأعمال',
    'مكتبتك وتقييماتك وتعليقاتك في المجتمع',
    'حساباتك المرتبطة للمزامنة',
  ];

  // ---------------------------------------------------------------------
  // End states: logged out, and the account deleted.
  // ---------------------------------------------------------------------

  Widget _endView(bool loggedOut) {
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 34, vertical: 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 76,
            height: 76,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment(-0.6, -0.8),
                end: Alignment(0.6, 0.8),
                colors: [_accent, _endDeep],
              ),
              borderRadius: BorderRadius.circular(AnivioRadius.card),
            ),
            child: Text(
              'A',
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: 36,
                fontWeight: FontWeight.w800,
                height: 43 / 36,
                color: _white,
              ),
            ),
          ),
          const SizedBox(height: 22),
          Text(
            loggedOut ? 'سجلت خروجك' : 'تم حذف حسابك',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 23,
              fontWeight: FontWeight.w900,
              height: 28 / 23,
              color: _ink,
            ),
          ),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text(
              loggedOut
                  ? 'تقدمك ومكتبتك محفوظة في حسابك، وترجع تلقاها زي ما خلّيتها أول ما تسجّل دخولك من جديد.'
                  : 'انحذف ملفك وسجل مشاهدتك ومكتبتك وحساباتك المرتبطة نهائياً. شكراً على الوقت اللي قضيته معانا.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14.5,
                height: 1.9,
                color: _muted,
              ),
            ),
          ),
          const SizedBox(height: 26),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: _button(
              label: 'تسجيل الدخول مجدداً',
              primary: loggedOut,
              onTap: () {
                if (widget.onLogin != null) {
                  widget.onLogin!();
                  return;
                }
                // No preview reset in production: without a shell
                // hand-over there is nowhere honest to go but stay.
                _showToast('سجّل دخولك من جديد عشان تكمل');
              },
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------
  // The toast.
  // ---------------------------------------------------------------------

  Widget _toastLayer() {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 96,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Center(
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
                height: 17 / 13.5,
                color: anivioWhiteInDark,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Shared pieces.
  // ---------------------------------------------------------------------

  /// .sent-view: the centred icon, heading and one line of copy.
  Widget _sentView({
    required String icon,
    required String title,
    required String body,
    required String emphasis,
    required String tail,
    double top = 8,
  }) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 2),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _accentSoft,
              shape: BoxShape.circle,
              border: Border.all(color: anivioTone(0x66E11D48)),
            ),
            child: _RefIcon(icon, size: 32, color: _accent2),
          ),
          const SizedBox(height: 16),
          Text(
            title,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 18,
              fontWeight: FontWeight.w900,
              height: 22 / 18,
              color: _ink,
            ),
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 300),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: body),
                  TextSpan(
                    text: '\u2066$emphasis\u2069',
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      color: _ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  TextSpan(text: tail),
                ],
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                height: 1.85,
                color: _muted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldLabel(String text, {double top = 14}) {
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13.5,
          fontWeight: FontWeight.w800,
          height: 17 / 13.5,
          color: _muted,
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required bool ltr,
    String kind = '',
    bool hintArabic = false,
    bool? latin,
    double paddingLeft = 15,
    required ValueChanged<String> onChanged,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: kind == 'ok'
              ? anivioTone(0x8C34D399)
              : kind == 'err'
              ? anivioTone(0xA6E11D48)
              : _line2,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(left: paddingLeft - 15),
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          textDirection: ltr ? TextDirection.ltr : TextDirection.rtl,
          textAlign: ltr ? TextAlign.left : TextAlign.right,
          cursorColor: _accent,
          style: TextStyle(
            fontFamily: (latin ?? ltr)
                ? AnivioType.latinFace
                : AnivioType.arabicFace,
            fontSize: 14.5,
            height: 18 / 14.5,
            color: _ink,
          ),
          decoration: InputDecoration(
            isDense: true,
            border: InputBorder.none,
            // Full-height tap area (see _syncField).
            contentPadding: const EdgeInsets.symmetric(vertical: 17),
            hintText: hint,
            hintStyle: TextStyle(
              fontFamily: hintArabic || !(latin ?? ltr)
                  ? AnivioType.arabicFace
                  : AnivioType.latinFace,
              fontSize: 14.5,
              height: 18 / 14.5,
              color: _faint,
            ),
          ),
        ),
      ),
    );
  }

  Widget _passField({
    required TextEditingController controller,
    required bool shown,
    required VoidCallback onEye,
    required ValueChanged<String> onChanged,
  }) {
    return Stack(
      children: [
        _field(
          controller: controller,
          hint: '••••••••',
          ltr: true,
          latin: false,
          onChanged: onChanged,
        ),
        Positioned(
          right: 6,
          top: 0,
          bottom: 0,
          child: GestureDetector(
            onTap: onEye,
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: 40,
              child: Center(
                child: _RefIcon(
                  shown ? _Ic.eyeOff : _Ic.eye,
                  size: 19,
                  color: _faint,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _feedback(String text, String kind) {
    return Container(
      constraints: const BoxConstraints(minHeight: 22),
      margin: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          if (kind.isEmpty && text.startsWith('جاري')) ...[
            const SakuraLoading.inline(size: 20),
            const SizedBox(width: 7),
          ] else if (kind.isNotEmpty) ...[
            _RefIcon(
              kind == 'ok' ? _Ic.circleCheck : _Ic.circleAlert,
              size: 15,
              color: kind == 'ok' ? _ok : _accent2,
            ),
            const SizedBox(width: 7),
          ],
          Flexible(
            child: Text(
              text,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                height: 19.5 / 13,
                color: kind == 'ok'
                    ? _ok
                    : kind == 'err'
                    ? _accent2
                    : _faint,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _button({
    required String label,
    required bool primary,
    String? icon,
    bool enabled = true,
    bool busy = false,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: enabled ? 1 : 0.42,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: primary ? _accent : _panel2,
            borderRadius: BorderRadius.circular(AnivioShape.r_btn),
            border: primary ? null : Border.all(color: _line),
          ),
          // The icon leads the row, so in RTL it sits at the label's right,
          // as every other row on this screen does.
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                const SakuraLoading.inline(size: 24),
                const SizedBox(width: 8),
              ] else if (icon != null) ...[
                _RefIcon(icon, size: 18, color: primary ? _white : _ink),
                const SizedBox(width: 8),
              ],
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  height: 20 / 15,
                  color: primary ? _white : _ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The reference's icon markup drawn at [size].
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

/// The page's two radial crimson passes, drawn once behind everything.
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
      0.90,
      -0.05,
      430,
      300,
      _accent.withValues(alpha: .28),
      .64,
    );
    canvas.restore();
    canvas.save();
    _paintGlow(
      canvas,
      size,
      -0.10,
      1.04,
      400,
      320,
      _accent.withValues(alpha: .15),
      .64,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PageGlowPainter old) => false;
}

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
