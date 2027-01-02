import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart';

import 'package:media_kit/media_kit.dart' show MediaKit;
import 'package:shared_preferences/shared_preferences.dart';

import 'data/account_scope.dart';
import 'data/analytics_ping.dart';
import 'data/app_state.dart';
import 'data/downloads/real_download_engine.dart';
import 'data/mia_legacy_cleanup.dart';
import 'data/first_run.dart';
import 'data/history_store.dart';
import 'data/nav_colour.dart';
import 'data/my_list.dart';
import 'data/prefs.dart';
import 'data/streak_reminder.dart';
import 'data/supabase/supabase_client.dart' show resolveAvatarReference;
import 'design/anivio_palette.dart' show anivioLightMode;
import 'glass/app_glass.dart' show LiquidGlassSetting, liquidGlassN;
import 'glass/native_glass.dart' show NativeScrollGate;
import 'screens/launch_splash.dart';
import 'screens/new_shell.dart';
import 'theme/app_theme.dart';
import 'theme/thmanyah_fonts.dart';

/// Time-boxed startup work: each future gets 6 seconds and its
/// failure is swallowed, so startup always reaches runApp.
Future<void> _startupWait(List<Future<dynamic>> futures) async {
  await Future.wait([
    for (final f in futures)
      f.timeout(const Duration(seconds: 6)).catchError((_) => null),
  ]);
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Only what the first frame needs blocks it, all in parallel: the
  // Arabic face (embedded as base64, no binary assets on the push
  // route), the small settings, pending account erasures, and the
  // saved session read from secure storage. Registration is
  // mandatory, so the shell gate must know signed-in vs login and the
  // account scope must be set before the first frame — but that is
  // the local read only. The token's network refresh used to be
  // awaited here too (up to 8s), which held the launch screen for
  // seconds before the opening; it now runs after runApp (see
  // _refreshRestoredSession).
  // Every startup wait is time-boxed: a hung store or font load
  // degrades the first frame, it never holds the splash forever.
  // The approved opening itself is unchanged (no skip).
  await _startupWait([
    loadThmanyahSans(),
    Prefs.load(),
    FirstRun.load(),
    NavColourSetting.load(),
    LiquidGlassSetting.load(),
    AccountScope.finishErasures(),
    supabase.restoreLocal(),
  ]);
  AccountScope.userId = supabase.session?.userId;
  // Downloads: load the registry and resume what was interrupted
  // (start() itself is sync; the registry load runs unawaited inside).
  downloadEngine.start();
  await _startupWait([myList.load(), historyStore.load(), loadLastEpisodes()]);
  await _startupWait([repairImportedCompletedStatuses()]);
  // Streak-at-risk local reminder: schedule sync only, permission is
  // requested in context (Library / notification settings), never here.
  StreakReminder.instance.attach();
  initializeLibrarySync();
  runApp(AnivioApp());
  // After the first frame, while the opening plays: the player engine
  // (nothing can open the player before this runs) and the glass
  // shaders — only when Liquid Glass is actually on; it is off by
  // default and precaching it blocked every cold start.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    MediaKit.ensureInitialized();
    if (liquidGlassN.value) unawaited(LiquidGlass.precache());
  });
  unawaited(loadCatalog());
  // Legacy-key purges: nothing in the app reads those keys any more
  // (Prefs already read what it needs above), so their ~90 sequential
  // secure-storage deletes no longer hold the first frame.
  unawaited(AccountScope.purgeLegacy());
  unawaited(MiaLegacyCleanup.run());
  // Pre-warm the Render Free backend while the user browses, so it is
  // already waking (or warm) before any episode or chapter is opened.
  // Fire-and-forget and silent by design: [BackendClient.warmUp] never
  // throws and is never awaited here, so it cannot delay startup.
  unawaited(backendClient.warmUp());
  // Aggregate-only user count (platform + version, once a day).
  unawaited(AnalyticsPing.maybeSend(backendClient));
  unawaited(loadGenres());
  unawaited(_refreshRestoredSession());
}

/// Renews the restored session's token after the first frame (the
/// local read already set the gate and the account scope), then loads
/// the user's data. A rejected refresh token signs out exactly as the
/// old pre-frame restore did — scope dropped, notice kept, login
/// opened — it just no longer holds the launch screen while the
/// network answers. A network failure keeps the saved session.
Future<void> _refreshRestoredSession() async {
  if (supabase.signedIn) {
    await supabase.refreshSession();
    if (!supabase.signedIn) {
      refreshAfterSignOut();
      authNotice.value = 'refreshSignedOut';
      openPage.value = 'login';
      return;
    }
  }
  await _restoreSession();
}

class AnivioApp extends StatefulWidget {
  AnivioApp({super.key, Locale? initialLocale, bool? initialDark})
    : initialLocale =
          initialLocale ??
          Locale(Uri.base.queryParameters['lang'] ?? Prefs.locale ?? 'ar'),
      forceTheme =
          initialDark != null || Uri.base.queryParameters.containsKey('theme'),
      initialDark =
          initialDark ?? (Uri.base.queryParameters['theme'] != 'light');
  final Locale initialLocale;
  final bool initialDark;
  final bool forceTheme;

  @override
  State<AnivioApp> createState() => _AnivioAppState();
}

class _AnivioAppState extends State<AnivioApp> with WidgetsBindingObserver {
  late Locale _locale = widget.initialLocale;

  static const _authLinkChannel = MethodChannel('anivio/auth_link');

  /// Last auth link handled: the same return can surface twice (initial
  /// link + route push) and an OAuth code is single-use, so a repeat must
  /// not re-exchange it and overwrite a good session with an error.
  String? _handledAuthLink;
  StreamSubscription<List<ConnectivityResult>>? _connectivity;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _connectivity = Connectivity().onConnectivityChanged.listen((results) {
      if (results.any((r) => r != ConnectivityResult.none)) {
        unawaited(refreshUser());
      }
    }, onError: (Object _) {});
    if (widget.forceTheme) {
      themeModeN.value = widget.initialDark ? ThemeMode.dark : ThemeMode.light;
    }
    themeModeN.addListener(_onTheme);
    dataTick.addListener(refreshUser);
    activeProfileId.addListener(_onProfile);
    // Android auth returns arrive with their full URI through
    // MainActivity's anivio/auth_link channel (cold start via
    // getInitialLink, warm via onLink): Flutter's built-in deep linking
    // drops the ?code= / #access_token= part, which silently landed the
    // user back on signup after Google/email confirmation.
    _authLinkChannel.setMethodCallHandler((call) async {
      if (call.method == 'onLink' && call.arguments is String) {
        final uri = Uri.tryParse(call.arguments as String);
        if (uri != null) await _handleAuthLink(uri);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        final initial = await _authLinkChannel.invokeMethod<String>(
          'getInitialLink',
        );
        final uri = initial == null ? null : Uri.tryParse(initial);
        if (uri != null) {
          await _handleAuthLink(uri);
          return;
        }
      } catch (_) {}
      // iOS / other platforms: cold start from the login-callback link.
      final initial =
          WidgetsBinding.instance.platformDispatcher.defaultRouteName;
      final uri = Uri.tryParse(initial);
      if (uri != null && uri.scheme == 'anivio') {
        didPushRouteInformation(RouteInformation(uri: uri));
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refreshUser());
  }

  @override
  void didChangePlatformBrightness() {
    // System theme mode: MaterialApp re-resolves its own theme, but
    // anivioLightMode is published from build() — without this
    // rebuild the reference screens kept the old appearance's
    // colours until some unrelated setState.
    if (themeModeN.value == ThemeMode.system && mounted) setState(() {});
  }

  void _onTheme() => setState(() {});

  void _onProfile() {
    syncRepo.profileId = activeProfileId.value;
    dataTick.value++;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivity?.cancel());
    themeModeN.removeListener(_onTheme);
    dataTick.removeListener(refreshUser);
    activeProfileId.removeListener(_onProfile);
    super.dispose();
  }

  /// Google sign-in returns here as anivio://login-callback?code=...
  @override
  Future<bool> didPushRouteInformation(RouteInformation info) async {
    // Only the exact auth-callback shape is ours; unknown anivio://
    // links are not claimed and never surface an auth error.
    if (info.uri.scheme != 'anivio' || info.uri.host != 'login-callback') {
      return false;
    }
    await _handleAuthLink(info.uri);
    return true;
  }

  Future<void> _handleAuthLink(Uri uri) async {
    if (uri.scheme != 'anivio' || uri.host != 'login-callback') return;
    final key = uri.toString();
    if (_handledAuthLink == key) return;
    _handledAuthLink = key;
    try {
      if (await supabase.completeRecovery(uri)) {
        openPage.value = 'newpass';
        return;
      }
      if (await supabase.completeFragmentSession(uri)) {
        // An email-confirmation (or email-change) link signed the user in.
        await supabase.refreshSession();
        await refreshAfterAuth();
        openPage.value = 'signedin';
        return;
      }
      if (await supabase.completeOAuth(uri)) {
        // A deletion the user already confirmed («حذف» + Hold) but
        // whose Google session was too old for delete_account_now:
        // this fresh session completes it now.
        final prefs = await SharedPreferences.getInstance();
        if (prefs.getBool(pendingDeleteKey) ?? false) {
          await prefs.remove(pendingDeleteKey);
          await deleteAccountAndLocalData(authGateway, null);
          refreshAfterSignOut();
          openPage.value = 'signedin';
          return;
        }
        // The new build has no profile picker and no username step: the shell
        // is already behind this route, so the session just refreshes.
        await refreshAfterAuth();
        openPage.value = 'signedin';
      }
      if (!supabase.signedIn) openPage.value = 'autherror';
    } catch (_) {
      // A failed return must say so instead of silently showing signup.
      if (!supabase.signedIn) openPage.value = 'autherror';
    }
  }

  String get _font => _locale.languageCode == 'ar' ? 'ThmanyahSans' : 'Inter';

  @override
  Widget build(BuildContext context) {
    // The reference screens resolve their colours through the
    // palette (see anivio_palette.dart); publish the resolved
    // appearance before any child builds. Default stays dark.
    anivioLightMode = switch (themeModeN.value) {
      ThemeMode.light => true,
      ThemeMode.dark => false,
      ThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.light,
    };
    // Fonts: Thmanyah Sans (AR, embedded, loaded in main) and Inter (EN,
    // bundled asset); system fallback covers glyphs neither carries.
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      scrollBehavior: const MaterialScrollBehavior().copyWith(
        physics: const BouncingScrollPhysics(
          parent: AlwaysScrollableScrollPhysics(),
        ),
      ),
      title: 'Anivio',
      locale: _locale,
      supportedLocales: const [Locale('ar'), Locale('en')],
      // Without these a TextField has no MaterialLocalizations and renders as
      // a grey error box: the sync page's sign-in fields were the first ones
      // to hit it.
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      themeMode: themeModeN.value,
      theme: _withTransitions(AppTheme.light(_font)),
      darkTheme: _withTransitions(AppTheme.dark(_font)),
      // Text scaling is honoured up to 2.0x (raised from 1.6x:
      // with the real Thmanyah metrics, 13 probed screens — home,
      // season, search, library, community, Mia, profile, settings
      // subscreens, tab bar — lay out clean at 2.0, see
      // test/text_scale_test.dart). Beyond 2.0 the approved
      // fixed-height geometry (capsule bar, 50px buttons, chips)
      // and unprobed surfaces (player, reader, sheets, scrolled
      // real-data content) are not verified, so scaling clamps
      // there until a device pass at AX sizes says otherwise.
      // Grids size their cells from the scaler within this range.
      builder: (context, child) => MediaQuery.withClampedTextScaling(
        minScaleFactor: 0.85,
        maxScaleFactor: 2.0,
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
          child: ColoredBox(
            color: anivioLightMode
                ? const Color(0xFFF6F3EE)
                : const Color(0xFF050505),
            child: Directionality(
              textDirection: _locale.languageCode == 'ar'
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              child: NativeScrollGate(child: child!),
            ),
          ),
        ),
      ),
      home: LaunchGate(
        // A returning user gets the splash and then the home; a new install
        // opens on the walkthrough instead, so no splash is put over it.
        splash: FirstRun.done,
        child: NewShell(
          // Arabic only until a real English translation exists:
          // no path may flip the app into a fake LTR interface.
          onToggleLocale: () {
            setState(() => _locale = const Locale('ar'));
            Prefs.saveLocale('ar');
          },
          onLocaleChanged: (code) {
            setState(() => _locale = const Locale('ar'));
            Prefs.saveLocale('ar');
          },
          onToggleTheme: () {
            final m = themeModeN.value;
            final dark =
                m == ThemeMode.dark ||
                (m == ThemeMode.system &&
                    WidgetsBinding
                            .instance
                            .platformDispatcher
                            .platformBrightness ==
                        Brightness.dark);
            themeModeN.value = dark ? ThemeMode.light : ThemeMode.dark;
          },
        ),
      ),
    );
  }
}

/// One simple motion everywhere: pushed pages slide (with iOS swipe-back)
/// instead of appearing instantly, on every platform. Sheets keep the
/// platform's own slide-up entrance. The shell's routes set their own
/// 300ms duration; this covers any route pushed outside it.
ThemeData _withTransitions(ThemeData theme) => theme.copyWith(
  pageTransitionsTheme: const PageTransitionsTheme(
    builders: {
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.android: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
    },
  ),
);

/// Restores the saved sign-in after the first frame, then loads the user's data.
/// A restored session is announced in the account area; a refresh rejected
/// here already sets [authNotice] through SupabaseClient.onRefreshRejected.
Future<void> _restoreSession() async {
  if (useMock || !supabase.configured) return;
  if (supabase.signedIn) {
    // Fresh profile on startup: updates the persisted display-name
    // cache before screens are told to re-read it (userTick below),
    // so a renamed account never shows the old name after a restart.
    try {
      await supabase.currentUser();
    } catch (_) {}
    await loadProfiles();
    dataTick.value++;
    authNotice.value = 'restored';
    // The account's saved avatar wins over the device copy once signed in.
    try {
      final saved = await profileRepo.avatar();
      // A local cropped avatar whose upload has not succeeded yet
      // must not be overwritten by the account's older value.
      final localPending = historyStore.avatarUrl?.startsWith('file:') ?? false;
      if (!localPending && saved != null && saved.isNotEmpty) {
        if (saved.startsWith('anivio-avatar:')) {
          final index = int.tryParse(saved.substring('anivio-avatar:'.length));
          if (index != null) await historyStore.setAvatar(index: index);
        } else if (resolveAvatarReference(saved) != null) {
          await historyStore.setAvatar(
            index: historyStore.avatarIndex,
            url: saved,
          );
        }
      }
    } catch (_) {}
  }
  userTick.value++;
}
