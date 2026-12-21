// The app shell for the new build: five tabs over the shared glass layer,
// the approved floating capsule bar, Mia floating above it, and a real
// Navigator for every screen that is not a tab.
//
// The bar's five slots are his file's: الرئيسية، الموسم، المجتمع، مكتبتي،
// المزيد. الموسم is the season screen; the home header's search button pushes
// the full search screen, and a home section's المزيد pushes that
// section's endless category page (not a bar slot, so the lens stays
// on home while it shows).
//
// المزيد is the account screen: a tab, not a pushed page, so the bar stays
// and the lens sits on it. Its rows push the settings screens.
//
// Pushed screens are real routes (AnivioPageRoute: 300ms slide + iOS
// edge swipe-back): details can push the player, account settings can push
// the delete flow, and back — button or swipe — returns to whatever pushed
// the screen. The capsule bar and Mia are shell chrome over the Navigator:
// they stay visible and functional on pushed routes (tapping a tab pops
// back to it) except player, reader, AI, auth and onboarding, per the
// approved states preview. Scrolling down hides them; scrolling up or
// reaching the top brings them back. An open bottom sheet hides them
// too (AnivioSheetChromeGate): sheets are built inside their screens,
// under this chrome, so without that their lower options would sit
// hidden behind the capsule and Mia.
//
// Every screen is wrapped at this level in a top SafeArea, so no header or
// back button sits under the notch and no scroll view slides under the
// clock. Screens with their own SafeArea are unaffected (the outer one
// consumes the inset). Player and reader stay full-bleed.
import 'dart:async';

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../data/app_state.dart'
    show
        anilistSource,
        authGateway,
        openPage,
        refreshAfterSignOut,
        deleteAccountAndLocalData;
import '../data/arabic_source.dart';
import '../data/auth_gateway.dart';
import '../data/first_run.dart';
import '../data/import/import_service.dart';
import '../data/models.dart';
import '../data/repositories/comments_repository.dart';
import '../data/repositories/community_repository.dart';
import '../data/sources/anilist_source.dart' show BrowseSource, SeasonSource;
import '../data/typed_models.dart' show ChapterPage;
import '../player/player_backend.dart' show PlayerBackend;
import '../player/stream_source.dart' show StreamSource;
import '../design/anivio_design_system.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/mia_assistant_icon.dart';
import '../glass/app_glass.dart';
import '../glass/glass_tab_bar.dart';
import 'about_reference.dart';
import 'support_reference.dart';
import 'account_reference.dart';
import 'bug_report_reference.dart';
import 'category_reference.dart';
import 'mia_reference.dart';
import 'account_settings_reference.dart';
import 'appearance_reference.dart';
import 'avatar_reference.dart';
import 'community_reference.dart';
import 'delete_account_reference.dart';
import 'downloads_settings_reference.dart';
import 'language_reference.dart';
import 'nav_args.dart';
import 'notification_settings_reference.dart';
import 'storage_reference.dart';
import 'playback_quality_reference.dart';
import 'details_reference.dart';
import 'discover_reference.dart';
import 'downloads_reference.dart';
import 'email_confirm_reference.dart';
import 'first_run_reference.dart';
import 'home_reference.dart';
import 'launch_splash.dart' show LaunchEntranceReveal;
import 'library_reference.dart';
import 'myprofile_reference.dart';
import 'notifications_reference.dart';
import 'player_reference.dart';
import 'profile_reference.dart';
import 'reader_reference.dart';
import 'search_reference.dart';
import 'season_reference.dart';
import 'sync_reference.dart';

/// Pushes a route, optionally with its arguments (see nav_args.dart).
typedef OpenRoute = void Function(String route, [Object? args]);

/// Routes where the capsule bar and Mia hide: player, reader, AI, auth and
/// onboarding (the approved states preview). Everywhere else the real bar
/// stays over the pushed screen and its tabs pop back to the tabs.
const Set<String> _chromeHiddenRoutes = {
  'player',
  'trailer',
  'reader',
  'ai',
  'login',
  'emailconfirm',
  'firstrun',
};

/// The tab the lens sits on while a pushed route shows. Settings and the
/// account screens belong to المزيد; discover/category belong to
/// الرئيسية. Routes
/// not listed keep the current tab's lens.
const Map<String, int> _routeLens = {
  'discover': 0,
  'category': 0,
  'appearance': 4,
  'avatar': 4,
  'myprofile': 4,
  'sync': 4,
  'downloads': 4,
  'accountsettings': 4,
  'deleteaccount': 4,
  'playbackquality': 4,
  'notificationsettings': 4,
  'languagesettings': 4,
  'storagesettings': 4,
  'downloadssettings': 4,
  'bugreport': 4,
  'about': 4,
  'support': 4,
};

/// Every screen the new build has that is not a tab, by route name.
///
/// [back] returns: null pops one screen, '' clears the stack back to the
/// tabs, and a route name pops back to that screen if it is in the stack
/// (avatar → myprofile) or replaces the top screen with it otherwise
/// (account settings → login). [open] pushes another route with its
/// arguments. [args] is the current top screen's arguments.
/// [accountInitial] is the state the login route opens in (the recovery
/// link opens it on the new-password step); [confirmEmail] is the address
/// the email-confirmation route is about (a sign-up that must confirm
/// first).
///
/// The returning-next-day simulation screen is deliberately not a route:
/// it is an entry preview, not a screen a user navigates to, so it stays
/// unregistered rather than reachable-from-nowhere.
Map<String, WidgetBuilder> newRoutes(
  void Function(String?) back, {
  OpenRoute? open,
  Object? args,
  AccountScreenState accountInitial = AccountScreenState.login,
  String? confirmEmail,
  void Function(String email)? onEmailConfirmPending,
  VoidCallback? onOpenCommunity,
  BrowseSource? browseSource,
  ArabicSource? arabicSource,
  CommentsSource? commentsSource,
  CommunitySource? communitySource,
  SyncImporter? importer,
  AuthGateway? auth,
  Future<List<AiredEpisode>> Function()? airedLoader,
  StreamSource? playerSource,
  PlayerBackend? playerBackend,
  Future<List<Chapter>> Function(String title)? readerChapters,
  Future<List<ChapterPage>> Function(Chapter chapter)? readerPages,
}) {
  void push(String route, [Object? a]) => open?.call(route, a);
  return {
    'ai': (_) => ReferenceMiaScreen(
      onBack: () => back(null),
      onOpenDetails: (a) => push('details', a),
      onOpenLogin: () => push('login'),
      auth: auth,
    ),
    // A home section's المزيد: that section's full, endless
    // category page (its own query, paged), lens on الرئيسية and
    // the capsule/Mia chrome over it like every pushed screen.
    'category': (_) => ReferenceCategoryScreen(
      args: args is HomeCategoryArgs
          ? args
          : const HomeCategoryArgs(
              title: 'رائج الآن',
              icon: 'flame',
              subtitle: 'أنمي',
              sort: 'TRENDING_DESC',
            ),
      onBack: () => back(null),
      onOpenDetails: (a) => push('details', a),
      onOpenPlayer: (a) => push('player', a),
      source: browseSource,
    ),
    // Discover is pushed from home's discover entries; the shell
    // adds its back button (the screen itself has none).
    'discover': (_) => ReferenceDiscoverScreen(
      onOpenAi: () => push('ai'),
      onOpenSearch: () => push('search'),
      onOpenDetails: (a) => push('details', a),
      source: browseSource,
    ),
    // The delete flow is pushed from account settings, not a tab: it ends
    // on sign-in, which is the account route. onDelete verifies the
    // password when supplied and calls the versioned delete_account_now RPC.
    // The server enforces a recently created session for every provider.
    'playbackquality': (_) =>
        ReferencePlaybackQualityScreen(onBack: () => back(null)),
    'notificationsettings': (_) =>
        ReferenceNotificationSettingsScreen(onBack: () => back(null)),
    'languagesettings': (_) =>
        ReferenceLanguageScreen(onBack: () => back(null)),
    'storagesettings': (_) => ReferenceStorageScreen(onBack: () => back(null)),
    'accountsettings': (_) => ReferenceAccountSettingsScreen(
      onBack: () => back(null),
      onLogin: () => back('login'),
      onDeleteAccount: () => push('deleteaccount'),
    ),
    'bugreport': (_) => ReferenceBugReportScreen(
      onBack: () => back(null),
      screenContext: args is BugReportArgs ? args.screenContext : 'المزيد',
    ),
    'about': (_) => ReferenceAboutScreen(onBack: () => back(null)),
    'support': (_) => ReferenceSupportScreen(onBack: () => back(null)),
    'downloadssettings': (_) =>
        ReferenceDownloadsSettingsScreen(onBack: () => back(null)),
    'deleteaccount': (_) => ReferenceDeleteAccountScreen(
      onBack: () => back(null),
      onDelete: (password) =>
          deleteAccountAndLocalData(auth ?? authGateway, password),
      onDeleted: refreshAfterSignOut,
      onSignedIn: (_, _) => back('login'),
    ),
    'appearance': (_) => ReferenceAppearanceScreen(onBack: () => back(null)),
    'avatar': (_) => ReferenceAvatarScreen(
      onBack: () => back('myprofile'),
      onSave: (_) => back('myprofile'),
      auth: auth,
    ),
    'details': (_) => ReferenceDetailsScreen(
      args: args is DetailsArgs ? args : null,
      onBack: () => back(null),
      onOpenPlayer: (a) => push('player', a),
      onOpenReader: (a) => push('reader', a),
      onOpenDetails: (a) => push('details', a),
      onOpenLogin: () => push('login'),
      source: browseSource,
      arabic: arabicSource,
      comments: commentsSource,
    ),
    'downloads': (_) => ReferenceDownloadsScreen(
      onBack: () => back(null),
      onOpenPlayer: (a) => push('player', a),
      onOpenReader: (a) => push('reader', a),
      onExplore: () => push('search'),
    ),
    'emailconfirm': (_) => ReferenceEmailConfirmScreen(
      email: confirmEmail ?? (auth ?? authGateway).email ?? '',
      onBack: () => back('login'),
      onDone: () => back(''),
    ),
    // The walkthrough runs once per install: finishing it records that on
    // the device, so the next launch opens on the tabs instead.
    'firstrun': (_) => ReferenceFirstRunScreen(
      onDone: () {
        FirstRun.markDone();
        back('');
        if (!(auth ?? authGateway).signedIn) push('login');
      },
    ),
    // His account screen is the app's sign-in path: login, sign-up and the
    // password recovery steps all live in it.
    'login': (_) => ReferenceAccountScreen(
      initialState: accountInitial,
      onDone: () => back(''),
      onEmailConfirmPending: onEmailConfirmPending,
    ),
    'myprofile': (_) => ReferenceMyProfileScreen(
      onBack: () => back(null),
      onOpenAvatar: () => push('avatar'),
      auth: auth,
    ),
    'notifications': (_) => ReferenceNotificationsScreen(
      onBack: () => back(null),
      source: communitySource,
      airedLoader: airedLoader,
      onOpenPlayer: (a) => push('player', a),
      onOpenCommunity: onOpenCommunity,
    ),
    'player': (_) => ReferencePlayerScreen(
      args: args is PlayerArgs ? args : null,
      onBack: () => back(null),
      source: playerSource,
      backend: playerBackend,
      comments: commentsSource,
      onOpenReader: (a) => push('reader', a),
      onOpenDetails: (a) => push('details', a),
    ),
    'reader': (_) => ReferenceReaderScreen(
      args: args is ReaderArgs ? args : null,
      onBack: () => back(null),
      chaptersLoader: readerChapters,
      pagesLoader: readerPages,
    ),
    'search': (_) => ReferenceSearchScreen(
      initialGenre: args is String ? args : null,
      onBack: () => back(null),
      onOpenPlayer: (a) => push('player', a),
      onOpenReader: (a) => push('reader', a),
      onOpenDetails: (a) => push('details', a),
      source: browseSource,
      arabic: arabicSource,
    ),
    'sync': (_) =>
        ReferenceSyncScreen(onBack: () => back(null), importer: importer),
  };
}

class NewShell extends StatefulWidget {
  const NewShell({
    super.key,
    required this.onToggleLocale,
    required this.onToggleTheme,
    this.barLabels = true,
    this.seasonSource,
    this.browseSource,
    this.arabicSource,
    this.commentsSource,
    this.communitySource,
    this.importer,
    this.auth,
    this.airedLoader,
    this.playerSource,
    this.playerBackend,
    this.readerChapters,
    this.readerPages,
  });
  final VoidCallback onToggleLocale;
  final VoidCallback onToggleTheme;

  /// Draw the bar's labels, as his bar does. Off: icons only.
  final bool barLabels;

  /// Season-tab data. Null uses the shared AniList source; tests inject
  /// a fake so the tab never touches the network.
  final SeasonSource? seasonSource;

  /// Real-data sources for the Phase 3 screens. Null uses the shared
  /// live sources; tests inject fakes so no network is touched.
  final BrowseSource? browseSource;
  final ArabicSource? arabicSource;
  final CommentsSource? commentsSource;
  final CommunitySource? communitySource;
  final SyncImporter? importer;
  final AuthGateway? auth;
  final Future<List<AiredEpisode>> Function()? airedLoader;

  /// Player/reader data seams. Null uses the live backend sources;
  /// tests inject fakes so no network or engine is touched.
  final StreamSource? playerSource;
  final PlayerBackend? playerBackend;
  final Future<List<Chapter>> Function(String title)? readerChapters;
  final Future<List<ChapterPage>> Function(Chapter chapter)? readerPages;

  @override
  State<NewShell> createState() => _NewShellState();
}

/// Tracks the Navigator's route names so the shell knows which screen is on
/// top (bar visibility, lens) without a manual stack.
class _ShellObserver extends NavigatorObserver {
  _ShellObserver(this.onChanged);
  final VoidCallback onChanged;
  final List<String?> names = [];

  String? get top => names.isEmpty ? null : names.last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    names.add(route.settings.name);
    onChanged();
  }

  void _drop(Route<dynamic> route) {
    final at = names.lastIndexOf(route.settings.name);
    if (at >= 0) names.removeAt(at);
    onChanged();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _drop(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _drop(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final at = names.indexOf(oldRoute?.settings.name);
    if (at >= 0) {
      names[at] = newRoute?.settings.name;
    } else {
      names.add(newRoute?.settings.name);
    }
    onChanged();
  }
}

class _NewShellState extends State<NewShell> {
  /// The tab the body is showing: 0 home, 1 season, 2 community,
  /// 3 library, 4 more (the account screen).
  int _tab = 0;

  /// Tabs are built on first visit, not all at launch (the season
  /// tab's original pattern, now every tab): home is the launch tab,
  /// the rest mount when first opened and then stay alive in the
  /// stack, state and scroll preserved exactly as before.
  final Set<int> _visitedTabs = {0};

  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  late final _ShellObserver _observer = _ShellObserver(_onRouteChanged);

  /// False until the first frame is done: the Navigator reports its initial
  /// route while the shell is still building, and setState then would throw.
  bool _built = false;

  /// The capsule bar and Mia, hidden while scrolling down (approved
  /// scroll-hide option 1, 2026-12-15), back together on scroll up,
  /// at the top, or shortly after scrolling stops.
  bool _chromeVisible = true;

  /// Brings the bar and Mia back once scrolling settles.
  Timer? _chromeReturnTimer;

  /// True while any bottom sheet is open: the capsule and Mia slide
  /// away so the sheet (built inside its screen, under this chrome)
  /// is fully visible and every option reachable.
  bool _sheetOpen = false;

  /// The state the login route opens in; a recovery link sets it to the
  /// new-password step through openPage ('newpass' from main).
  AccountScreenState _accountInitial = AccountScreenState.login;

  /// The address a sign-up must confirm, for the emailconfirm route.
  String? _confirmEmail;

  NavigatorState? get _nav => _navKey.currentState;

  @override
  void initState() {
    super.initState();
    openPage.addListener(_onOpenPage);
    anivioOpenSheetCount.addListener(_onSheetCount);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _built = true;
      if (!mounted) return;
      // A new install opens on the walkthrough; every later launch goes
      // straight to the tabs. The flag was read before the app was built,
      // so the shell opens on the right screen with no flash of the other.
      if (!FirstRun.done) {
        _open('firstrun');
      } else if (!(widget.auth ?? authGateway).signedIn) {
        _open('login'); // registration mandatory, no guest entry
      }
    });
  }

  @override
  void dispose() {
    _chromeReturnTimer?.cancel();
    openPage.removeListener(_onOpenPage);
    anivioOpenSheetCount.removeListener(_onSheetCount);
    super.dispose();
  }

  void _onSheetCount() {
    if (!mounted) return;
    final open = anivioOpenSheetCount.value > 0;
    if (open == _sheetOpen) return;
    setState(() {
      _sheetOpen = open;
      // Closing a sheet brings the chrome back even if the page
      // behind it was scrolled down when the sheet opened.
      if (!open) _chromeVisible = true;
    });
  }

  void _onRouteChanged() {
    if (!_built || !mounted) return;
    setState(() => _chromeVisible = true);
  }

  /// Deep-link and cross-screen requests that arrive through openPage:
  /// 'newpass' (recovery link), 'login' (a screen asking for sign-in),
  /// 'signedin' (OAuth/email-link return completed in main).
  void _onOpenPage() {
    final page = openPage.value;
    if (page == null) return;
    if (_nav == null) {
      // Deep link before the Navigator mounted: retry next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) => _onOpenPage());
      return;
    }
    openPage.value = null;
    if (!mounted) return;
    switch (page) {
      case 'newpass':
        _accountInitial = AccountScreenState.recoveryNewPassword;
        _nav?.popUntil((r) => r.isFirst);
        _open('login');
      case 'login':
        _accountInitial = AccountScreenState.login;
        _nav?.popUntil((r) => r.isFirst);
        _open('login');
      case 'signedin':
        _nav?.popUntil((r) => r.isFirst);
      case 'autherror':
        // Google/email return reached the app but did not sign in: say so
        // in plain Arabic instead of silently showing signup again.
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'ما كملش تسجيل الدخول، حاول مرة ثانية',
              textDirection: TextDirection.rtl,
            ),
          ),
        );
    }
  }

  /// A bar tap: from a pushed route it pops back to that tab; on the tabs
  /// it just switches.
  void _onTab(int i) {
    _nav?.popUntil((r) => r.isFirst);
    setState(() {
      _tab = i;
      _chromeVisible = true;
      _visitedTabs.add(i);
    });
  }

  Map<String, WidgetBuilder> _routes(Object? args) => newRoutes(
    _back,
    open: _open,
    args: args,
    accountInitial: _accountInitial,
    confirmEmail: _confirmEmail,
    onEmailConfirmPending: (email) {
      _confirmEmail = email;
      _open('emailconfirm');
    },
    onOpenCommunity: () => _onTab(2),
    browseSource: widget.browseSource,
    arabicSource: widget.arabicSource,
    commentsSource: widget.commentsSource,
    communitySource: widget.communitySource,
    importer: widget.importer,
    auth: widget.auth,
    airedLoader: widget.airedLoader,
    playerSource: widget.playerSource,
    playerBackend: widget.playerBackend,
    readerChapters: widget.readerChapters,
    readerPages: widget.readerPages,
  );

  AnivioPageRoute<void> _route(String route, Object? args) {
    return AnivioPageRoute<void>(
      settings: RouteSettings(name: route, arguments: args),
      builder: (context) {
        final screen = _routes(args)[route]!.call(context);
        return _wrapRoute(route, screen);
      },
    );
  }

  void _open(String route, [Object? args]) {
    _nav?.push(_route(route, args));
  }

  /// See [newRoutes] for the three return shapes.
  void _back(String? to) {
    final nav = _nav;
    if (nav == null) return;
    if (to == null) {
      nav.maybePop();
    } else if (to.isEmpty) {
      nav.popUntil((r) => r.isFirst);
    } else if (_observer.names.contains(to)) {
      nav.popUntil((r) => r.settings.name == to);
    } else {
      nav.pushReplacement(_route(to, null));
    }
    if (to != 'login') _accountInitial = AccountScreenState.login;
  }

  /// Shell-level safe area: every pushed screen's header and back button
  /// clear the notch, and its scroll view never slides under the clock.
  /// Player and reader are full-bleed. Discover gets the back button its
  /// screen lacks, in the approved 44px circle style.
  Widget _wrapRoute(String route, Widget screen) {
    if (route == 'player' || route == 'reader') return screen;
    // Opaque background under every pushed screen: no previous-page
    // header ghosting through transparent strips during the slide.
    // Material fills the whole route incl. status-bar strip;
    // SafeArea inside it, else the top inset stayed window-white.
    screen = Material(
      color: AnivioColour.bg,
      child: SafeArea(bottom: false, child: screen),
    );
    if (route == 'discover') {
      return SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 18, 0),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: AnivioPressable(
                  key: const ValueKey('discover-back'),
                  onTap: () => _back(null),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: anivioTone(0xFF141418),
                      shape: BoxShape.circle,
                      border: Border.all(color: anivioTone(0xFF26262E)),
                    ),
                    child: Center(
                      child: AnivioIcon(
                        'chevron-right',
                        size: 20,
                        color: anivioWhiteInDark,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(child: screen),
          ],
        ),
      );
    }
    return screen;
  }

  bool _onScroll(ScrollNotification n) {
    // A sheet's own scrolling must not toggle the chrome behind it.
    if (_sheetOpen) return false;
    if (n.metrics.axis != Axis.vertical) return false;
    if (n is UserScrollNotification && n.direction != ScrollDirection.idle) {
      // reverse = finger up, moving deeper into the list (scrolling
      // down). Checked before pixels<=0: the first notification of a
      // drag from the top still reports pixels 0 and must hide chrome.
      _chromeReturnTimer?.cancel();
      _setChrome(n.direction == ScrollDirection.forward);
    } else if (n.metrics.pixels <= 0) {
      _chromeReturnTimer?.cancel();
      _setChrome(true);
    } else if (n is ScrollEndNotification) {
      // Scrolling stopped: bar and Mia return together after a beat.
      _chromeReturnTimer?.cancel();
      _chromeReturnTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted && !_sheetOpen) _setChrome(true);
      });
    }
    return false;
  }

  void _setChrome(bool visible) {
    if (_chromeVisible == visible || !mounted) return;
    setState(() => _chromeVisible = visible);
  }

  Widget _tabs(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: AnivioTabTransition(
        tab: _tab,
        child: IndexedStack(
          index: _tab,
          children: [
            // Unvisited tabs are placeholders: no build, no data
            // load, no tickers until first opened. Visited tabs stay
            // mounted (state/scroll kept); TickerMode mutes a hidden
            // tab's animations (hero, Mia) while it is off-screen.
            _tabSlot(
              0,
              ReferenceHomeScreen(
                onOpenAi: () => _open('ai'),
                onSearch: () => _open('search'),
                // The hint card's اكتشف الأعمال opens the one Search
                // screen (discover layer removed, user 2026-12-15).
                onDiscover: () => _open('search'),
                // A section's المزيد opens that section's endless
                // category page, not Search; أكمل المشاهدة's الكل
                // opens the library tab.
                onOpenCategory: (a) => _open('category', a),
                onOpenLibrary: () => _onTab(3),
                onNotifications: () => _open('notifications'),
                onOpenSupport: () => _open('support'),
                onOpenDetails: (a) => _open('details', a),
                onOpenPlayer: (a) => _open('player', a),
                onOpenReader: (a) => _open('reader', a),
                source: widget.browseSource,
                auth: widget.auth,
                communitySource: widget.communitySource,
              ),
            ),
            _tabSlot(
              1,
              ReferenceSeasonScreen(
                source: widget.seasonSource ?? anilistSource,
                onOpenDetails: (a) => _open('details', a),
              ),
            ),
            _tabSlot(
              2,
              ReferenceCommunityScreen(
                source: widget.communitySource,
                onOpenLogin: () => _open('login'),
                onOpenNotifications: () => _open('notifications'),
                onOpenPlayer: (a) => _open('player', a),
              ),
            ),
            _tabSlot(
              3,
              ReferenceLibraryScreen(
                onOpenSync: () => _open('sync'),
                onOpenDetails: (a) => _open('details', a),
                onOpenPlayer: (a) => _open('player', a),
                onOpenReader: (a) => _open('reader', a),
              ),
            ),
            _tabSlot(
              4,
              ReferenceProfileScreen(
                onOpenProfile: () => _open('myprofile'),
                onOpenSync: () => _open('sync'),
                onOpenLogin: () => _open('login'),
                onOpenRoute: (r) => _open(r),
                auth: widget.auth,
                importer: widget.importer,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One tab slot: placeholder until first visit, then the real
  /// screen kept alive in the stack, its tickers muted while another
  /// tab — or a pushed route covering the tabs — is showing. The
  /// screen widget object itself is cheap to construct; mounting it
  /// (initState, data loads, tickers) is what waits for first visit.
  Widget _tabSlot(int i, Widget screen) {
    if (!_visitedTabs.contains(i)) return const SizedBox.shrink();
    final tabsShowing = _observer.top == null || _observer.top == '/';
    return TickerMode(enabled: _tab == i && tabsShowing, child: screen);
  }

  /// Scroll-hide wrapper: a simple 300ms slide + fade, no pulse or grow.
  Widget _chrome(Widget child) {
    final hidden = !_chromeVisible || _sheetOpen;
    return IgnorePointer(
      ignoring: hidden,
      child: AnimatedSlide(
        offset: hidden ? const Offset(0, 2.5) : Offset.zero,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: hidden ? 0 : 1,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          child: child,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final top = _observer.top;
    final showChrome = !_chromeHiddenRoutes.contains(top);
    final lens = _routeLens[top] ?? _tab;
    // Approved capsule geometry: bottom 14, inset-inline 16.
    final barBottom =
        AnivioCapsule.bottomInset + MediaQuery.paddingOf(context).bottom;

    return Directionality(
      textDirection: Directionality.of(context),
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Material(
          color: dark ? AnivioColour.bg : anivioTone(0xFFF7F5F6),
          child: AppGlassLayer(
            child: Stack(
              children: [
                Positioned.fill(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _onScroll,
                    child: Navigator(
                      key: _navKey,
                      observers: [_observer],
                      onGenerateRoute: (settings) => AnivioPageRoute<void>(
                        settings: const RouteSettings(name: '/'),
                        builder: _tabs,
                      ),
                    ),
                  ),
                ),
                if (showChrome) ...[
                  // Mia floats separately above the capsule, clear of the
                  // bar (14 + 70 + 12 gap) and inset from the end edge so
                  // she does not cover the content's last rows. Idle by
                  // default; her tap reaction plays inside the widget.
                  // Listening/thinking/speaking live inside the AI screen
                  // and are not reachable from the shell.
                  // Cold-start entrance (approved opening preview):
                  // home settles first, the capsule rises at .5s and
                  // Mia at .68s, last. Without a LaunchGate (tests,
                  // first run) both are simply there.
                  PositionedDirectional(
                    end: 18,
                    bottom: barBottom + 82,
                    child: LaunchEntranceReveal(
                      delay: const Duration(milliseconds: 680),
                      dy: 16,
                      child: _chrome(
                        MiaAssistantIcon(
                          key: const ValueKey('ai-fab'),
                          state: MiaState.idle,
                          size: AnivioSizes.miaFloating,
                          onTap: () => _open('ai'),
                        ),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    start: AnivioCapsule.inlineInset,
                    end: AnivioCapsule.inlineInset,
                    bottom: barBottom,
                    child: LaunchEntranceReveal(
                      delay: const Duration(milliseconds: 500),
                      dy: 26,
                      child: _chrome(
                        RepaintBoundary(
                          child: GlassTabBar(
                            index: lens,
                            onChanged: _onTab,
                            showLabels: widget.barLabels,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
