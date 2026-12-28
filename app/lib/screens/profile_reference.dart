// Profile, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main), <section data-screen="profile">,
// rendered at 402x874. Tokens: app/lib/design/anivio_tokens.dart. Icons:
// app/lib/design/anivio_icons.dart.
//
// No cards anywhere (owner rule 2026-12-23): the account header and
// every menu sit directly on the background, rows split by hairlines;
// only the logout sheet keeps its shaped surface. The three standing
// rules hold here: no colour gradients, no dark shadow behind a
// surface (the reference's avatar ring glow and its outer shadows are gone), and
// no crimson glow behind a button. The avatar keeps its crimson ring, which is a
// border, not a shadow.
//
// The card opens the profile page and every menu row opens its screen: the
// caller routes by name through [ReferenceProfileScreen.onOpenRoute]. There
// are no toggles here: skip-intro, autoplay-next and data-saver live only in
// Playback & Quality, and new-episode notifications only in Notification
// Settings — duplicates on this screen were removed.
//
// Scope: the profile section only. It has no header in the reference, and the AI
// button and the bottom navigation are shell chrome, so neither is built here;
// the section keeps its own bottom padding.
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, ThemeMode;

import '../data/app_state.dart'
    show authGateway, refreshAfterSignOut, tabRetapTick, themeModeN, userTick;
import '../data/auth_gateway.dart';
import '../data/downloads/real_download_engine.dart';
import '../data/history_store.dart';
import '../data/import/import_models.dart';
import '../data/import/import_service.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../data/rewards.dart'
    show RewardsRepository, rewardsState, rewardTitleById;
import '../design/hold_confirm.dart';
import '../glass/native_glass.dart' show GlassCircleButton;
import 'real_data_widgets.dart';
import 'rewards_widgets.dart'
    show FramedAvatar, RewardsQuestsSection, TitleBadge;

/// One row of a menu; values are filled from real state where shown.
class _Row {
  const _Row(
    this.label, {
    this.icon,
    this.value,
    this.route,
    this.subtitle,
    this.glass = false,
    this.glassSymbol,
  });
  final String label;
  final String? subtitle;
  final String? icon;
  final String? value;

  /// Apple-glass circle icon instead of the plain glyph (the
  /// الإنجازات والألقاب and شكل المساعد الشخصي rows).
  final bool glass;

  /// SF Symbol for the glass circle; [icon] is the fallback glyph.
  final String? glassSymbol;

  /// The shell route this row opens, for navigation rows.
  final String? route;
}

/// Settings entries, same menu design. Delete account lives inside
/// account settings (its own row there opens the delete flow), so it is
/// not duplicated here.
const List<_Row> _settingsRows = [
  _Row('إعدادات الحساب', icon: 'user', route: 'accountsettings'),
  _Row('الإشعارات', icon: 'bell', route: 'notifications'),
  _Row('إعدادات الإشعارات', icon: 'bell-off', route: 'notificationsettings'),
  _Row('اللغة', icon: 'captions', route: 'languagesettings'),
  _Row('التشغيل والجودة', icon: 'monitor-play', route: 'playbackquality'),
  _Row('إعدادات التنزيلات', icon: 'download', route: 'downloadssettings'),
  _Row('التخزين', icon: 'layers', route: 'storagesettings'),
  _Row('الإبلاغ عن خطأ', icon: 'triangle-alert', route: 'bugreport'),
  _Row('حول أنيفيو', icon: 'info', route: 'about'),
];

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _rowRule => anivioTone(0x14FFFFFF);
Color get _rowInk => anivioTone(0xFFE8E5EA);

class ReferenceProfileScreen extends StatefulWidget {
  const ReferenceProfileScreen({
    super.key,
    this.onOpenProfile,
    this.onOpenSync,
    this.onOpenLogin,
    this.onOpenRoute,
    this.auth,
    this.importer,
  });

  /// The الحسابات والمزامنة row opens the sync screen.
  final VoidCallback? onOpenSync;

  /// Opens a shell route by name ('downloads', 'appearance',
  /// 'accountsettings', …). Every navigation row reports through here;
  /// the sync row prefers [onOpenSync] when the caller set it.
  final ValueChanged<String>? onOpenRoute;

  /// The reference's card opens the profile page; this screen reports the tap
  /// and leaves the navigation to whoever mounts it. Signed out, the card
  /// and the last row open sign-in instead ([onOpenLogin]).
  final VoidCallback? onOpenProfile;

  /// Opens the sign-in screen when signed out.
  final VoidCallback? onOpenLogin;

  /// The auth operations; null uses the app's real gateway. Tests inject a
  /// fake so no network is touched.
  final AuthGateway? auth;

  /// Connected-account count for the sync row. Null uses the real
  /// import service; tests inject a fake.
  final SyncImporter? importer;

  @override
  State<ReferenceProfileScreen> createState() => _ReferenceProfileScreenState();
}

class _ReferenceProfileScreenState extends State<ReferenceProfileScreen> {
  final ScrollController _scroll = ScrollController();
  void _openRow(_Row row) {
    final route = row.route;
    if (route == null) return;
    if (route == 'sync' && widget.onOpenSync != null) {
      widget.onOpenSync!();
    } else {
      widget.onOpenRoute?.call(route);
    }
  }

  AuthGateway get _auth => widget.auth ?? authGateway;
  bool get _signedIn => _auth.signedIn;

  /// The account's display name once the server has told us; until
  /// then «حسابك» — never the email's local part.
  String? _displayName;

  /// The logout Hold sheet is open; a plain tap on the row only
  /// opens it, signing out needs the full hold.
  bool _logoutSheet = false;
  bool _loggingOut = false;

  /// How many import accounts are actually connected; null while the
  /// secure store has not answered (the row then shows no value rather
  /// than a guessed one).
  int? _connectedAccounts;

  late final SyncImporter _importer = widget.importer ?? ImportService();

  List<_Row> get _accountRows => [
    _Row(
      'الحسابات والمزامنة',
      icon: 'refresh-cw',
      value: switch (_connectedAccounts) {
        null => null,
        0 => 'لا حسابات مرتبطة',
        1 => 'حساب واحد مرتبط',
        2 => 'حسابان مرتبطان',
        final n => '$n حسابات مرتبطة',
      },
      route: 'sync',
    ),
    _Row(
      'التنزيلات',
      icon: 'download',
      route: 'downloads',
      value: switch (downloadEngine.completed.length) {
        0 => 'لا تنزيلات',
        1 => 'عنصر واحد',
        2 => 'عنصران',
        final n => '$n عناصر',
      },
    ),
    _Row(
      'المظهر',
      icon: 'palette',
      value: switch (themeModeN.value) {
        ThemeMode.dark => 'مظلم',
        ThemeMode.light => 'فاتح',
        ThemeMode.system => 'تلقائي',
      },
      route: 'appearance',
    ),
  ];

  Future<void> _loadConnected() async {
    try {
      var count = 0;
      for (final provider in ImportProvider.values) {
        if ((await _importer.connection(provider)).connected) count++;
      }
      if (mounted) setState(() => _connectedAccounts = count);
    } catch (_) {
      // Secure store unavailable: leave the value off instead of lying.
    }
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    historyStore.addListener(_rebuild);
    downloadEngine.start();
    downloadEngine.addListener(_rebuild);
    themeModeN.addListener(_rebuild);
    userTick.addListener(_onUserTick);
    tabRetapTick.addListener(_onTabRetap);
    _loadName();
    _loadConnected();
    RewardsRepository.instance.load();
  }

  void _onTabRetap() {
    if (tabRetapTick.value.tab != 4 || !_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    tabRetapTick.removeListener(_onTabRetap);
    _scroll.dispose();
    historyStore.removeListener(_rebuild);
    downloadEngine.removeListener(_rebuild);
    themeModeN.removeListener(_rebuild);
    userTick.removeListener(_onUserTick);
    super.dispose();
  }

  void _onUserTick() {
    _loadName();
    // Linked-account count refreshes with the account, not only
    // on first build.
    _loadConnected();
  }

  Future<void> _loadName() async {
    if (!_signedIn) {
      if (mounted && _displayName != null) {
        setState(() => _displayName = null);
      }
      return;
    }
    // Cached name first (persisted with the session): correct on the
    // first frame after a restart, no waiting on the network.
    final cached = _auth.cachedDisplayName;
    if (cached != null && cached != _displayName && mounted) {
      setState(() => _displayName = cached);
    }
    try {
      final user = await _auth.currentUser();
      if (!mounted) return;
      if (user?.displayName != null) {
        setState(() => _displayName = user!.displayName);
        return;
      }
    } catch (_) {}
    // Username is only a fallback; its failure/slowness must never
    // block or erase the display name above.
    try {
      final username = await _auth.username();
      if (mounted && _displayName == null) {
        setState(() => _displayName = username);
      }
    } catch (_) {}
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await _auth.signOut();
    } catch (_) {
      // Local session is dropped by signOut even when the server
      // call fails; the gate below is still the honest end state.
    }
    refreshAfterSignOut();
    if (mounted) {
      setState(() {
        _displayName = null;
        _logoutSheet = false;
        _loggingOut = false;
      });
    }
  }

  Widget _logoutSheetView() {
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: () => setState(() => _logoutSheet = false),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            30 + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: anivioSheetFill(_surface),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: _surfaceBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 44,
                  height: 5,
                  decoration: BoxDecoration(
                    color: _surfaceBorder,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Text(
                'تسجيل الخروج؟',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  color: AnivioColour.ink,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'بتنسجل خروجك على هذا الجهاز، وترجع لشاشة تسجيل الدخول. '
                'تقدمك ومكتبتك بيبقوا محفوظين في حسابك.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 14,
                  height: 1.8,
                  color: AnivioColour.muted,
                ),
              ),
              const SizedBox(height: 20),
              HoldConfirmButton(
                label: 'تسجيل الخروج',
                enabled: !_loggingOut,
                busy: _loggingOut,
                busyLabel: 'جارٍ تسجيل الخروج…',
                onConfirmed: _logout,
              ),
              const SizedBox(height: 10),
              AnivioPressable(
                onTap: () => setState(() => _logoutSheet = false),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  alignment: Alignment.center,
                  child: Text(
                    'إلغاء',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: AnivioColour.muted,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild when the session changes elsewhere (sign-in, restore, OAuth
    // return) so the card and the logout row never lie about it.
    return ValueListenableBuilder<int>(
      valueListenable: userTick,
      builder: (context, _, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: Stack(
          children: [
            SingleChildScrollView(
              controller: _scroll,
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 122),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _accountCard(),
                  // Support sits first, right below the profile card
                  // (owner 2026-12-20: «خلي خيارات الدعم فوق»).
                  _menu(const [
                    _Row(
                      'خيارات الدعم',
                      icon: 'heart',
                      subtitle: 'Anivio مجاني — الدعم اختياري',
                      route: 'support',
                    ),
                  ], index: 3),
                  // بتلات ساكورا: the store's home is المزيد + الملف,
                  // no sixth tab (approved preview).
                  ValueListenableBuilder(
                    valueListenable: rewardsState,
                    builder: (context, state, _) => _menu([
                      _Row(
                        'متجر البتلات',
                        icon: 'shopping-basket',
                        glass: true,
                        glassSymbol: 'basket.fill',
                        value: state == null ? null : '${state.balance}',
                        route: 'store',
                      ),
                      _Row(
                        'الإنجازات والألقاب',
                        icon: 'trophy',
                        glass: true,
                        glassSymbol: 'trophy.fill',
                        value: state == null
                            ? null
                            : rewardTitleById(state.equipped.titleId)?.name,
                        route: 'achievements',
                      ),
                      const _Row(
                        'شكل المساعد الشخصي',
                        icon: 'sparkles',
                        glass: true,
                        glassSymbol: 'person.crop.circle',
                        route: 'assistantlook',
                      ),
                    ], index: 4),
                  ),
                  // مهام اليوم: here in More only, never on Home.
                  const RewardsQuestsSection(),
                  Container(
                    margin: const EdgeInsets.only(top: 16),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(color: _rowRule),
                        bottom: BorderSide(color: _rowRule),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'شن ما يتغيرش',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: AnivioColour.ink,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'الموسم، مكتبتي، البحث، المشغّل، والقارئ يقعدوا نظاف زي ما هم. البتلات تظهر بس في الرئيسية والملف والمزيد، والألقاب جنب الاسم في المجتمع والتعليقات. ما فيش إزعاج داخل المشاهدة.',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            height: 1.6,
                            color: AnivioColour.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  _menu(_accountRows, index: 0),
                  _menu(_settingsRows, index: 1),
                  _menu([
                    _Row(
                      _signedIn ? 'تسجيل الخروج' : 'تسجيل الدخول',
                      icon: 'log-out',
                    ),
                  ], index: 2),
                ],
              ),
            ),
            if (_logoutSheet) _logoutSheetView(),
          ],
        ),
      ),
    );
  }

  /// .profile-card.acct-card: the avatar, the name, the meta line and the hint.
  Widget _accountCard() {
    return AnivioPressable(
      onTap: _signedIn ? widget.onOpenProfile : widget.onOpenLogin,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.fromLTRB(0, 24, 0, 20),
        child: Column(
          children: [
            ValueListenableBuilder(
              valueListenable: rewardsState,
              builder: (context, state, _) => FramedAvatar(
                size: 86,
                frameId: state?.equipped.frame,
                child: const CurrentAvatar(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 14, bottom: 3),
              child: ValueListenableBuilder(
                valueListenable: rewardsState,
                builder: (context, state, _) => Text(
                  _signedIn ? (_displayName ?? 'حسابك') : 'سجّل دخولك',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.2,
                    color: state?.equipped.nameColour ?? AnivioColour.ink,
                  ),
                ),
              ),
            ),
            if (_signedIn)
              ValueListenableBuilder(
                valueListenable: rewardsState,
                builder: (context, state, _) {
                  final title = state == null
                      ? null
                      : rewardTitleById(state.equipped.titleId);
                  if (title == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: TitleBadge(title),
                  );
                },
              ),
            if (_signedIn)
              Text(
                _auth.email ?? 'مسجّل الدخول',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  height: 1.26,
                  color: AnivioColour.muted,
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 11),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'الملف الشخصي',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                      color: AnivioColour.accent2,
                    ),
                  ),
                  const SizedBox(width: 2),
                  AnivioIcon(
                    'chevron-left',
                    size: 15,
                    color: AnivioColour.accent2,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// .menu: rows directly on the background, hairline between them.
  Widget _menu(List<_Row> rows, {required int index}) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            AnivioPressable(
              onTap: rows[i].route != null
                  ? () => _openRow(rows[i])
                  : index == 2
                  ? (_signedIn
                        ? () => setState(() => _logoutSheet = true)
                        : widget.onOpenLogin)
                  : null,
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 58),
                padding: const EdgeInsets.symmetric(vertical: 16),
                decoration: BoxDecoration(
                  border: i == rows.length - 1
                      ? null
                      : Border(bottom: BorderSide(color: _rowRule)),
                ),
                child: Row(
                  children: [
                    if (rows[i].glass) ...[
                      GlassCircleButton(
                        onTap: () => _openRow(rows[i]),
                        symbol: rows[i].glassSymbol ?? 'trophy.fill',
                        label: rows[i].label,
                        size: 38,
                        fallback: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: _surfaceBorder),
                          ),
                          child: Center(
                            child: AnivioIcon(
                              rows[i].icon ?? 'trophy',
                              size: 19,
                              color: AnivioColour.accent2,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 13),
                    ] else if (rows[i].icon != null) ...[
                      AnivioIcon(
                        rows[i].icon!,
                        size: 21,
                        color: AnivioColour.accent2,
                      ),
                      const SizedBox(width: 13),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            rows[i].label,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: _rowInk,
                            ),
                          ),
                          if (rows[i].subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              rows[i].subtitle!,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: AnivioColour.muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (rows[i].value == null && rows[i].route != null)
                      AnivioIcon(
                        'chevron-left',
                        size: 17,
                        color: AnivioColour.faint,
                      )
                    else if (rows[i].value != null)
                      Text(
                        rows[i].value!,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AnivioColour.muted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
