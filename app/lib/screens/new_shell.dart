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
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart'
    show MethodChannel, SystemNavigator, SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../data/app_state.dart'
    show
        anilistSource,
        authGateway,
        openPage,
        refreshAfterSignOut,
        tabRetapTick,
        userTick,
        deleteAccountAndLocalData;
import '../data/arabic_source.dart';
import '../data/assistant_name.dart';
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
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/mia_assistant_icon.dart';
import '../glass/app_glass.dart';
import '../glass/glass_tab_bar.dart';
import '../glass/native_glass.dart';
import 'about_reference.dart';
import 'achievements_reference.dart';
import 'assistant_look_reference.dart';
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
import 'downloads_reference.dart';
import 'email_confirm_reference.dart';
import 'first_run_reference.dart';
import 'home_reference.dart';
import 'launch_splash.dart'
    show LaunchEntranceReveal, LaunchEntranceScope, LaunchEnterStyle;
import 'library_reference.dart';
import 'myprofile_reference.dart';
import 'notifications_reference.dart';
import 'player_reference.dart';
import 'profile_reference.dart';
import 'reader_reference.dart';
import 'search_reference.dart';
import 'season_reference.dart';
import 'store_reference.dart';
import 'mia_daily_reference.dart';
import 'mia_first_reference.dart';
import 'sync_reference.dart';
import '../data/rewards.dart'
    show
        RewardCategory,
        RewardsRepository,
        RewardsState,
        companionOverride,
        rewardsState,
        rewardItemById,
        rewardsToast;
import '../data/mia_daily.dart' show MiaDailyRepository, miaDailyLocalStatus;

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
  'miafirst',
};

/// The tab the lens sits on while a pushed route shows. Settings and the
/// account screens belong to المزيد; category belongs to
/// الرئيسية. Routes
/// not listed keep the current tab's lens.
const Map<String, int> _routeLens = {
  'category': 0,
  'miadaily': 0,
  'miaweek': 0,
  'miastreak': 0,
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
  'achievements': 4,
  'assistantlook': 4,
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
Map<String, WidgetBuilder> newRoutes(
  void Function(String?) back, {
  OpenRoute? open,
  Object? args,
  AccountScreenState accountInitial = AccountScreenState.login,
  String? confirmEmail,
  void Function(String email)? onEmailConfirmPending,
  ValueChanged<String>? onLocaleChanged,
  VoidCallback? onOpenCommunity,
  ValueChanged<String>? onOpenCommunityPost,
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
    // The delete flow is pushed from account settings, not a tab: it ends
    // on sign-in, which is the account route. onDelete verifies the
    // password when supplied and calls the versioned delete_account_now RPC.
    // The server enforces a recently created session for every provider.
    'playbackquality': (_) =>
        ReferencePlaybackQualityScreen(onBack: () => back(null)),
    'notificationsettings': (_) =>
        ReferenceNotificationSettingsScreen(onBack: () => back(null)),
    'languagesettings': (_) => ReferenceLanguageScreen(
      onBack: () => back(null),
      onLocaleChanged: onLocaleChanged,
    ),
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
      onSignedIn: (_, _) => openPage.value = 'login',
      requiresPassword: () async {
        final user = await (auth ?? authGateway).currentUser();
        return !(user?.passwordlessOnly ?? false);
      },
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
      onEditProfile: () => push('accountsettings'),
      onOpenStore: (category) => push('store', category),
      onOpenTitles: () => push('achievements'),
      onOpenAssistantLook: () => push('assistantlook'),
      auth: auth,
    ),
    'notifications': (_) => ReferenceNotificationsScreen(
      onBack: () => back(null),
      source: communitySource,
      airedLoader: airedLoader,
      onOpenPlayer: (a) => push('player', a),
      onOpenCommunity: onOpenCommunity,
      onOpenCommunityPost: onOpenCommunityPost,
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
      onOpenPlayer: (a) => push('player', a),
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
    // بتلات ساكورا: store + titles live in المزيد and the profile,
    // no sixth tab (approved preview placement map).
    'store': (_) => ReferenceStoreScreen(
      onBack: () => back(null),
      initialCategory: switch (args) {
        'companions' => RewardCategory.companion,
        'mia' => RewardCategory.miaMotion,
        _ => RewardCategory.frame,
      },
    ),
    // الإنجازات: titles, companions and the assistant's look live
    // on one screen now (More row); 'titles' stays as its alias so
    // the profile/home entries land in the same place.
    'achievements': (_) =>
        ReferenceAchievementsScreen(onBack: () => back(null)),
    'titles': (_) => ReferenceAchievementsScreen(onBack: () => back(null)),
    'assistantlook': (_) =>
        ReferenceAssistantLookScreen(onBack: () => back(null)),
    // باب ميا اليومي: no new tab — Home strip entry, chrome stays
    // visible (preview), lens on Home.
    'miadaily': (_) => ReferenceMiaDailyScreen(
      onBack: () => back(null),
      onOpenWeek: () => push('miaweek'),
      onOpenStreak: () => push('miastreak'),
      onExplore: () => push('search'),
      onOpenPlayer: (a) => push('player', a),
      onOpenReader: (a) => push('reader', a),
      onOpenDetails: (a) => push('details', a),
      auth: auth,
    ),
    'miaweek': (_) => ReferenceMiaWeekScreen(
      onBack: () => back(null),
      onOpenDoor: () => push('miadaily'),
    ),
    'miastreak': (_) => ReferenceMiaStreakScreen(onBack: () => back(null)),
    // أول ٣٠ ثانية: once per account after sign-in (empty library),
    // never fighting firstrun/splash/login.
    'miafirst': (_) => ReferenceMiaFirstScreen(
      onDone: () => back(''),
      onOpenPlayer: (a) => push('player', a),
      onExplore: () => push('search'),
    ),
  };
}

class NewShell extends StatefulWidget {
  const NewShell({
    super.key,
    required this.onToggleLocale,
    required this.onToggleTheme,
    this.onLocaleChanged,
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

  /// Sets the interface language to the given code ('ar'/'en').
  final ValueChanged<String>? onLocaleChanged;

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

  /// Post a notification asked to open in the community tab.
  String? _focusPostId;
  int _focusPostEpoch = 0;

  /// Tabs are built on first visit, not all at launch (the season
  /// tab's original pattern, now every tab): home is the launch tab,
  /// the rest mount when first opened and then stay alive in the
  /// stack, state and scroll preserved exactly as before.
  final Set<int> _visitedTabs = {0};

  /// Cached tab screen widgets. IndexedStack updates every child on
  /// each shell rebuild (chrome hide/show, sheet count, route
  /// changes); handing it the identical widget object lets Flutter
  /// skip rebuilding that tab's whole subtree — hidden Home/More
  /// no longer rebuild on every shell setState. Community is the
  /// exception: it is rebuilt when a notification focus arrives.
  final Map<int, Widget> _tabCache = {};
  (String?, int)? _communityFocusKey;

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

  /// Multi-select active: Mia + bar hide (Hamza), panel owns bottom.
  bool _selectionMode = false;

  /// Set while floating Mia is being dragged past the jump
  /// threshold, so the release does not also count as her tap.
  bool _miaDragged = false;

  /// The state the login route opens in; a recovery link sets it to the
  /// new-password step through openPage ('newpass' from main).
  AccountScreenState _accountInitial = AccountScreenState.login;

  /// The address a sign-up must confirm, for the emailconfirm route.
  String? _confirmEmail;

  NavigatorState? get _nav => _navKey.currentState;

  /// Genuine native Apple tab shell (iOS 26+, Liquid Glass on): the
  /// system TabView owns the bar and its lens; this shell only syncs
  /// selection/visibility and receives taps. Glass off, older iOS and
  /// Android keep the drawn capsule exactly as approved.
  static const _nativeShellChannel = MethodChannel('anivio/native-tab-shell');
  String? _lastNativeShellState;

  /// The native bar is a system view above the Flutter canvas, so the
  /// opening splash (Flutter) cannot cover it: it must stay hidden
  /// until the opening hands over and the capsule would rise (500ms
  /// after home enters), never over the splash or the login gate
  /// (Hamza photo 2026-12-25: bar visible over the opening logo).
  bool _launchChromeReady = false;
  bool _launchEnteredSeen = false;
  Timer? _launchChromeTimer;

  void _onNativeShellChanged() {
    if (mounted) setState(() {});
  }

  void _syncNativeShell({
    required bool visible,
    required int index,
    required bool dark,
  }) {
    if (!nativeGlassSupportedN.value) return;
    final state = '$visible|$index|$dark';
    if (state == _lastNativeShellState) return;
    _lastNativeShellState = state;
    _nativeShellChannel
        .invokeMethod('setState', {
          'visible': visible,
          'index': index,
          'dark': dark,
        })
        .catchError((_) {});
  }

  /// Routes a signed-out user may sit on: the gate itself, the
  /// walkthrough, email confirmation, and the two end screens that
  /// report a logout/deletion before handing over to the gate.
  /// Everywhere else, being signed out means the login gate — there
  /// is no guest browsing (mandatory sign-in).
  static const _signedOutRoutes = {
    'login',
    'firstrun',
    'emailconfirm',
    'accountsettings',
    'deleteaccount',
  };

  bool get _signedIn => (widget.auth ?? authGateway).signedIn;

  /// Resets the stack to the tabs and pushes the login gate, so no
  /// pushed screen of the previous account survives sign-out.
  void _gateToLogin() {
    if (!mounted || _signedIn) return;
    _accountInitial = AccountScreenState.login;
    if (_tab != 0) setState(() => _tab = 0);
    _nav?.popUntil((r) => r.isFirst);
    if (_observer.top != 'login') _open('login');
  }

  String? _miaFirstCheckedFor;

  /// First-entry naming (Hamza): once per account, after sign-in,
  /// on the tabs with the chrome ready — never over the opening,
  /// login, player or reader (those are not the tabs). The user
  /// names the assistant or keeps ميا; either answer is saved as
  /// chosen, and dismissing the sheet counts as keeping ميا so it
  /// never nags. Renaming later lives on her name in the chat
  /// header.
  bool _nameSheetOpen = false;

  /// Checking or showing the naming sheet: أول ٣٠ ثانية waits for
  /// it instead of pushing over it.
  bool _nameSheetBusy = false;
  String? _nameSheetCheckedFor;
  String? _pendingAssistantName;
  final TextEditingController _nameDraft = TextEditingController(
    text: defaultAssistantName,
  );

  void _maybeShowNameSheet() {
    if (!_signedIn || !FirstRun.done || _nameSheetBusy) return;
    final me = (widget.auth ?? authGateway).email ?? 'signed-in';
    if (_nameSheetCheckedFor == me) return;
    _nameSheetBusy = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      bool ready() =>
          mounted &&
          _signedIn &&
          FirstRun.done &&
          _launchChromeReady &&
          !_sheetOpen &&
          (_observer.top == null || _observer.top == '/');
      if (!ready()) {
        // Opening/login/player/reader or another sheet: retry when
        // the stack returns to the tabs or the chrome readies.
        _nameSheetBusy = false;
        return;
      }
      await loadAssistantName();
      if (!ready() ||
          ((widget.auth ?? authGateway).email ?? 'signed-in') != me) {
        _nameSheetBusy = false;
        return;
      }
      _nameSheetCheckedFor = me;
      if (assistantNameChosen.value) {
        _nameSheetBusy = false;
        _maybeShowMiaFirst();
        return;
      }
      _pendingAssistantName = null;
      _nameDraft.text = defaultAssistantName;
      setState(() => _nameSheetOpen = true);
    });
  }

  void _onNameSheetDismissed() {
    if (!mounted) return;
    setState(() => _nameSheetOpen = false);
    _nameSheetBusy = false;
    // Either button, a drag or the scrim: the answer is saved as
    // chosen (default ميا when nothing was picked), once.
    if (_signedIn) {
      unawaited(
        saveAssistantName(_pendingAssistantName ?? defaultAssistantName),
      );
    }
    _pendingAssistantName = null;
    _maybeShowMiaFirst();
  }

  /// أول ٣٠ ثانية: once per account, after sign-in, on the tabs —
  /// only for a new/empty library. Retried when the stack returns
  /// to the tabs (sign-in pops there after userTick fires).
  void _maybeShowMiaFirst() {
    if (!_signedIn || !FirstRun.done || _nameSheetBusy) return;
    final me = (widget.auth ?? authGateway).email ?? 'signed-in';
    if (_miaFirstCheckedFor == me) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !_signedIn) return;
      final top = _observer.top;
      if (top != null && top != '/') return; // retry on route change
      _miaFirstCheckedFor = me;
      if (await MiaDailyRepository.instance.shouldShowFirst30()) {
        if (mounted && _signedIn) _open('miafirst');
      }
    });
  }

  /// A sign-out/delete/session-expiry anywhere (userTick) lands on
  /// the gate immediately, unless an end screen is reporting it —
  /// those hand over through their own button, and every escape
  /// route from them (tab tap, back, opening a screen) is gated.
  void _onUserTickGate() {
    // Petals belong to the account: clear on sign-out, reload and
    // claim the daily login on sign-in / account switch.
    if (_signedIn) {
      unawaited(loadAssistantName());
      unawaited(RewardsRepository.instance.load());
      unawaited(RewardsRepository.instance.dailyLogin());
      unawaited(MiaDailyRepository.instance.load(force: true));
      _maybeShowNameSheet();
      _maybeShowMiaFirst();
    } else {
      RewardsRepository.instance.clearForSignOut();
      MiaDailyRepository.instance.clearForSignOut();
      clearAssistantNameForSignOut();
      _miaFirstCheckedFor = null;
      _nameSheetCheckedFor = null;
      _nameSheetBusy = false;
      if (_nameSheetOpen && mounted) {
        setState(() => _nameSheetOpen = false);
      }
    }
    if (_signedIn || !FirstRun.done) return;
    final top = _observer.top;
    if (top == null || top == '/' || !_signedOutRoutes.contains(top)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _gateToLogin());
    }
  }

  @override
  void initState() {
    super.initState();
    openPage.addListener(_onOpenPage);
    userTick.addListener(_onUserTickGate);
    anivioOpenSheetCount.addListener(_onSheetCount);
    anivioSelectionMode.addListener(_onSelectionMode);
    ensureNativeGlassSupport();
    nativeGlassSupportedN.addListener(_onNativeShellChanged);
    liquidGlassN.addListener(_onNativeShellChanged);
    _nativeShellChannel.setMethodCallHandler((call) async {
      // A genuine system-bar tap: same path as a capsule tap, so
      // pushed routes pop back to the tab and sign-out gates to login.
      if (call.method == 'onSelect' && call.arguments is int) {
        _onTab(call.arguments as int);
      }
    });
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
      } else {
        unawaited(loadAssistantName());
        unawaited(RewardsRepository.instance.load());
        unawaited(MiaDailyRepository.instance.load());
        _maybeShowNameSheet();
        _maybeShowMiaFirst();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = LaunchEntranceScope.maybeOf(context);
    if (scope == null || scope.style == LaunchEnterStyle.instant) {
      _launchChromeReady = true;
      _maybeShowNameSheet();
      return;
    }
    if (!scope.entered || _launchEnteredSeen) return;
    _launchEnteredSeen = true;
    if (scope.style == LaunchEnterStyle.plain) {
      _launchChromeReady = true;
      _maybeShowNameSheet();
    } else {
      // Same beat as the drawn capsule's LaunchEntranceReveal delay.
      _launchChromeTimer = Timer(const Duration(milliseconds: 500), () {
        if (mounted) {
          setState(() => _launchChromeReady = true);
          _maybeShowNameSheet();
        }
      });
    }
  }

  @override
  void didUpdateWidget(NewShell old) {
    super.didUpdateWidget(old);
    if (old.auth != widget.auth ||
        old.browseSource != widget.browseSource ||
        old.seasonSource != widget.seasonSource ||
        old.communitySource != widget.communitySource ||
        old.importer != widget.importer) {
      _tabCache.clear();
      _communityFocusKey = null;
    }
  }

  @override
  void dispose() {
    _chromeReturnTimer?.cancel();
    _launchChromeTimer?.cancel();
    _nameDraft.dispose();
    openPage.removeListener(_onOpenPage);
    userTick.removeListener(_onUserTickGate);
    anivioOpenSheetCount.removeListener(_onSheetCount);
    anivioSelectionMode.removeListener(_onSelectionMode);
    nativeGlassSupportedN.removeListener(_onNativeShellChanged);
    liquidGlassN.removeListener(_onNativeShellChanged);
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

  void _onSelectionMode() {
    if (!mounted) return;
    final active = anivioSelectionMode.value;
    if (active == _selectionMode) return;
    setState(() {
      _selectionMode = active;
      if (!active) _chromeVisible = true;
    });
  }

  void _onRouteChanged() {
    if (!_built || !mounted) return;
    setState(() => _chromeVisible = true);
    if (_observer.top == null || _observer.top == '/') {
      _maybeShowNameSheet();
      _maybeShowMiaFirst();
    }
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

  /// Floating Mia/companion tap opens the assistant chat. A drag
  /// that jumped her must not also open her: the tap recognizer can
  /// still fire on release (device/test).
  void _onFloatingTap() {
    if (_miaDragged) {
      _miaDragged = false;
      return;
    }
    _open('ai');
  }

  /// A bar tap: from a pushed route it pops back to that tab; on the tabs
  /// it just switches.
  void _onTab(int i) {
    if (!_signedIn && FirstRun.done) {
      _gateToLogin();
      return;
    }
    // Re-tapping the current tab (already on the tabs) scrolls it
    // back to the top instead of doing nothing.
    final onTabs = _observer.top == null || _observer.top == '/';
    if (i == _tab && onTabs) {
      tabRetapTick.value = (tab: i, epoch: tabRetapTick.value.epoch + 1);
      setState(() => _chromeVisible = true);
      return;
    }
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
    onOpenCommunityPost: (postId) {
      setState(() {
        _focusPostId = postId;
        _focusPostEpoch++;
      });
      _onTab(2);
    },
    onLocaleChanged: widget.onLocaleChanged,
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
        // Unknown route: safe empty screen, never a crash.
        final builder = _routes(args)[route];
        if (builder == null) return const SizedBox.shrink();
        return _wrapRoute(route, builder.call(context));
      },
    );
  }

  String? _lastOpenRoute;
  Object? _lastOpenArgs;
  DateTime? _lastOpenAt;

  void _open(String route, [Object? args]) {
    // Unknown routes are ignored, never pushed to crash later.
    if (!_routes(null).containsKey(route)) return;
    // Double-tap guard: the same route with the same arguments
    // inside a beat is one navigation, not a stacked duplicate.
    // Details -> details with different arguments still works.
    final now = DateTime.now();
    if (_lastOpenRoute == route &&
        identical(_lastOpenArgs, args) &&
        _lastOpenAt != null &&
        now.difference(_lastOpenAt!) < const Duration(milliseconds: 700)) {
      return;
    }
    _lastOpenRoute = route;
    _lastOpenArgs = args;
    _lastOpenAt = now;
    if (!_signedIn &&
        FirstRun.done &&
        route != 'login' &&
        route != 'firstrun' &&
        route != 'emailconfirm') {
      _gateToLogin();
      return;
    }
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
  /// Player and reader are full-bleed.
  Widget _wrapRoute(String route, Widget screen) {
    if (route == 'player' || route == 'reader') return screen;
    // Opaque background under every pushed screen: no previous-page
    // header ghosting through transparent strips during the slide.
    // Material fills the whole route incl. status-bar strip;
    // SafeArea inside it, else the top inset stayed window-white.
    screen = Material(
      color: const Color(0x00000000),
      child: SafeArea(bottom: false, child: screen),
    );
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
          children: [for (var i = 0; i < 5; i++) _tabSlot(i)],
        ),
      ),
    );
  }

  /// One tab slot: placeholder until first visit, then the real
  /// screen kept alive in the stack, its tickers muted while another
  /// tab — or a pushed route covering the tabs — is showing. The
  /// screen widget is cached (see [_tabCache]) so shell rebuilds do
  /// not rebuild hidden tabs; mounting it (initState, data loads,
  /// tickers) is what waits for first visit.
  Widget _tabSlot(int i) {
    if (!_visitedTabs.contains(i)) return const SizedBox.shrink();
    final tabsShowing = _observer.top == null || _observer.top == '/';
    return TickerMode(enabled: _tab == i && tabsShowing, child: _tabScreen(i));
  }

  Widget _tabScreen(int i) {
    if (i == 2) {
      final key = (_focusPostId, _focusPostEpoch);
      if (_communityFocusKey != key) {
        _communityFocusKey = key;
        _tabCache.remove(2);
      }
    }
    return _tabCache.putIfAbsent(i, () => _buildTabScreen(i));
  }

  Widget _buildTabScreen(int i) => switch (i) {
    0 => ReferenceHomeScreen(
      onOpenAi: () => _open('ai'),
      onSearch: () => _open('search'),
      // A section's المزيد opens that section's endless
      // category page, not Search; أكمل المشاهدة's الكل
      // opens the library tab.
      onOpenCategory: (a) => _open('category', a),
      onOpenLibrary: () => _onTab(3),
      onNotifications: () => _open('notifications'),
      onOpenSupport: () => _open('support'),
      onOpenStore: () => _open('store'),
      onOpenTitles: () => _open('titles'),
      onOpenMiaDaily: () => _open('miadaily'),
      onOpenDetails: (a) => _open('details', a),
      onOpenPlayer: (a) => _open('player', a),
      onOpenReader: (a) => _open('reader', a),
      source: widget.browseSource,
      auth: widget.auth,
      communitySource: widget.communitySource,
    ),
    1 => ReferenceSeasonScreen(
      source: widget.seasonSource ?? anilistSource,
      onOpenDetails: (a) => _open('details', a),
    ),
    2 => ReferenceCommunityScreen(
      focusPostId: _focusPostId,
      focusEpoch: _focusPostEpoch,
      source: widget.communitySource,
      onOpenLogin: () => _open('login'),
      onOpenNotifications: () => _open('notifications'),
      onOpenPlayer: (a) => _open('player', a),
    ),
    3 => ReferenceLibraryScreen(
      onOpenSync: () => _open('sync'),
      onOpenDetails: (a) => _open('details', a),
      onOpenPlayer: (a) => _open('player', a),
      onOpenReader: (a) => _open('reader', a),
    ),
    _ => ReferenceProfileScreen(
      onOpenProfile: () => _open('myprofile'),
      onOpenSync: () => _open('sync'),
      onOpenLogin: () => _open('login'),
      onOpenRoute: (r) => r == 'home' ? _onTab(0) : _open(r),
      auth: widget.auth,
      importer: widget.importer,
    ),
  };

  /// Android back, one step at a time. The shell's Navigator is
  /// nested inside the app's root Navigator, so without this the
  /// system back gesture reached the root — a single route — and
  /// exited the app from anywhere. Order: close the top sheet,
  /// else pop one inner route (its own PopScope still decides:
  /// trailer/reader restore portrait/UI first), else return to
  /// the home tab, and only at root home let back exit.
  void _onSystemBack() {
    if (anivioDismissTopSheet()) return;
    // Mandatory sign-in: back from the login/walkthrough gate exits
    // instead of popping through to the tabs unauthenticated.
    final top = _observer.top;
    if ((top == 'login' || top == 'firstrun') && !_signedIn) {
      SystemNavigator.pop();
      return;
    }
    // Back from a logout/deletion end screen (or anywhere else
    // signed out) goes to the gate, never through to the tabs.
    if (!_signedIn && FirstRun.done && top != 'emailconfirm') {
      _gateToLogin();
      return;
    }
    final nav = _nav;
    if (nav != null && nav.canPop()) {
      nav.maybePop();
      return;
    }
    if (_tab != 0) {
      _onTab(0);
      return;
    }
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final top = _observer.top;
    final showChrome = !_chromeHiddenRoutes.contains(top);
    // Floating assistant hidden on the profile (Hamza): she
    // covered the statistics there. Bar stays.
    final showFloatingAssistant = showChrome && top != 'myprofile';
    final lens = _routeLens[top] ?? _tab;
    // Approved capsule geometry: bottom 14, inset-inline 16.
    final barBottom =
        AnivioCapsule.bottomInset + MediaQuery.paddingOf(context).bottom;
    // Native shell active: the system bar replaces the drawn capsule.
    // Sync after this frame so route/scroll/sheet/theme changes reach
    // it without a side effect inside build.
    final nativeShell = nativeGlassActive;
    _syncNativeShell(
      visible:
          nativeShell &&
          _launchChromeReady &&
          _signedIn &&
          FirstRun.done &&
          showChrome &&
          _chromeVisible &&
          !_sheetOpen &&
          !_selectionMode,
      index: lens,
      dark: dark,
    );

    return PopScope(
      // The shell handles every system back itself, stepwise (see
      // _onSystemBack); the root route never pops directly. iOS has
      // no system back and its edge swipe is the inner routes' own
      // gesture, untouched by this.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onSystemBack();
      },
      child: Directionality(
        textDirection: Directionality.of(context),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          child: Material(
            color: dark ? AnivioColour.bg : anivioTone(0xFFF7F5F6),
            // Floating Mia is a sibling AFTER AppGlassLayer, never
            // inside it: inside the glass backdrop layer she
            // composited under the hero poster/native buttons on
            // iOS (Hamza, three times). Painted last = topmost.
            child: Stack(
              children: [
                AppGlassLayer(
                  child: Stack(
                    children: [
                      // Living ambient is painted per-route by
                      // AnivioPageRoute over an opaque background, so
                      // page transitions never ghost (2026-12-23).
                      Positioned.fill(
                        child: NotificationListener<ScrollNotification>(
                          onNotification: _onScroll,
                          child: AnivioKeyboardReveal(
                            child: Navigator(
                              key: _navKey,
                              observers: [_observer],
                              onGenerateRoute: (settings) =>
                                  AnivioPageRoute<void>(
                                    settings: const RouteSettings(name: '/'),
                                    builder: _tabs,
                                  ),
                            ),
                          ),
                        ),
                      ),
                      // Bottom fade: scrolling text must not bleed
                      // readable under the glass bar (Hamza).
                      if (showChrome && _chromeVisible && !_sheetOpen)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: 118,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    (dark
                                            ? AnivioColour.bg
                                            : anivioTone(0xFFF7F5F6))
                                        .withValues(alpha: 0),
                                    (dark
                                            ? AnivioColour.bg
                                            : anivioTone(0xFFF7F5F6))
                                        .withValues(alpha: 0.92),
                                  ],
                                  stops: const [0, 0.72],
                                ),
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
                        // Bar hide/show animates real layout (bottom), never a
                        // transform/opacity: the native glass platform view
                        // lags Flutter transforms and returned squashed with
                        // clipped icons (Hamza video). Layout moves it whole.
                        // بتلات ساكورا toast: earn/unlock lines show
                        // outside player/reader (chrome hidden there),
                        // so earning stays silent while watching.
                        PositionedDirectional(
                          start: 18,
                          end: 18,
                          bottom: barBottom + 150,
                          child: _RewardsToast(),
                        ),
                        if (!nativeShell)
                          AnimatedPositionedDirectional(
                            duration: const Duration(milliseconds: 380),
                            curve: Curves.easeOutCubic,
                            start: AnivioCapsule.inlineInset,
                            end: AnivioCapsule.inlineInset,
                            bottom:
                                (_chromeVisible &&
                                    !_sheetOpen &&
                                    !_selectionMode)
                                ? barBottom
                                : -(70 + barBottom + 24),
                            child: LaunchEntranceReveal(
                              delay: const Duration(milliseconds: 500),
                              dy: 26,
                              child: IgnorePointer(
                                ignoring:
                                    !_chromeVisible ||
                                    _sheetOpen ||
                                    _selectionMode,
                                child: RepaintBoundary(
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
                      // First-entry naming sheet, above the chrome
                      // (its gate slides the chrome away like every
                      // sheet). Only ever opened on the tabs.
                      if (_nameSheetOpen) _nameSheet(),
                    ],
                  ),
                ),
                if (showFloatingAssistant)
                  ValueListenableBuilder<double>(
                    valueListenable: anivioMiaLift,
                    builder: (context, lift, child) => _FloatingMia(
                      bottom: (nativeShell ? 96 : barBottom + 82) + lift,
                      hidden: !_chromeVisible || _sheetOpen || _selectionMode,
                      onDragged: () => _miaDragged = true,
                      child: child!,
                    ),
                    child: LaunchEntranceReveal(
                      delay: const Duration(milliseconds: 680),
                      dy: 16,
                      // No opacity/transform wrapper: a
                      // compositing layer composites UNDER native
                      // Apple glass platform views on iOS and she
                      // vanished behind the hero poster buttons
                      // (Hamza, twice). AnivioBob's permanent
                      // Transform was the remaining layer; her
                      // idle motion is _MiaMotion (layout-only
                      // under native glass). Hide is layout too.
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          // Earned + selected companion replaces
                          // floating Mia (Hamza): same spot,
                          // drag-jump and tap-to-chat, door dot
                          // kept. No companion (or none earned)
                          // is Mia exactly as before.
                          ValueListenableBuilder<RewardsState?>(
                            valueListenable: rewardsState,
                            builder: (context, state, _) =>
                                ValueListenableBuilder<String?>(
                                  valueListenable: companionOverride,
                                  builder: (context, _, _) {
                                    final companion = state?.effectiveCompanion;
                                    final asset = companion?.asset;
                                    if (companion != null && asset != null) {
                                      return AnivioPressable(
                                        key: const ValueKey('ai-fab'),
                                        onTap: _onFloatingTap,
                                        semanticLabel: companion.name,
                                        child: SizedBox(
                                          width: AnivioSizes.miaFloating,
                                          height: 64,
                                          child: Image.asset(
                                            asset,
                                            height: 64,
                                            fit: BoxFit.contain,
                                            alignment: Alignment.bottomCenter,
                                          ),
                                        ),
                                      );
                                    }
                                    final outfit = rewardItemById(
                                      state?.equipped.miaOutfit,
                                    );
                                    if (outfit?.asset != null) {
                                      return AnivioPressable(
                                        key: const ValueKey('ai-fab'),
                                        onTap: _onFloatingTap,
                                        semanticLabel: assistantName.value,
                                        child: SizedBox(
                                          width: AnivioSizes.miaFloating,
                                          height: 64,
                                          child: Image.asset(
                                            outfit!.asset!,
                                            height: 64,
                                            fit: BoxFit.contain,
                                            alignment: Alignment.bottomCenter,
                                          ),
                                        ),
                                      );
                                    }
                                    return ValueListenableBuilder<String>(
                                      valueListenable: assistantName,
                                      builder: (context, name, _) =>
                                          MiaAssistantIcon(
                                            key: const ValueKey('ai-fab'),
                                            state: MiaState.idle,
                                            size: AnivioSizes.miaFloating,
                                            onTap: _onFloatingTap,
                                            semanticLabel:
                                                '$name، مساعدة Anivio',
                                          ),
                                    );
                                  },
                                ),
                          ),
                          // Red dot while today's door is
                          // unopened; tap still opens Mia.
                          PositionedDirectional(
                            top: 2,
                            end: 2,
                            child: ValueListenableBuilder<String>(
                              valueListenable: miaDailyLocalStatus,
                              builder: (context, status, _) =>
                                  status == 'unopened' && _signedIn
                                  ? Container(
                                      key: const ValueKey('miaDoorDot'),
                                      width: 12,
                                      height: 12,
                                      decoration: const BoxDecoration(
                                        color: Color(0xFFE11D48),
                                        shape: BoxShape.circle,
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// شن تبي تسمي مساعدتك؟ — the one-time naming sheet, in the
  /// app's sheet style (handle, hairlines, no card). Either button
  /// saves the answer as chosen; dismissing keeps ميا.
  Widget _nameSheet() {
    TextStyle ar(double size, FontWeight weight, Color colour) => TextStyle(
      fontFamily: AnivioType.arabicFace,
      fontSize: size,
      fontWeight: weight,
      height: 1.6,
      color: colour,
    );
    Widget button(
      String label, {
      required bool primary,
      required VoidCallback onTap,
      Key? key,
    }) => AnivioPressable(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: primary ? AnivioColour.accent : AnivioColour.panel2,
          borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          border: Border.all(
            color: primary ? AnivioColour.accent : AnivioColour.line,
          ),
        ),
        child: Center(
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: ar(
              14.5,
              FontWeight.w700,
              primary ? const Color(0xFFFFFFFF) : AnivioColour.ink,
            ),
          ),
        ),
      ),
    );
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: _onNameSheetDismissed,
        scrimColor: anivioTone(0x9E000000),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.88,
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: anivioSheetFill(anivioTone(0xF716161B)),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AnivioShape.r_card + 6),
            ),
            border: Border(top: BorderSide(color: anivioTone(0x1AFFFFFF))),
          ),
          child: SingleChildScrollView(
            child: Builder(
              builder: (sheetContext) {
                Future<void> choose(String name) async {
                  _pendingAssistantName = name;
                  if (!await anivioCloseSheet(sheetContext)) {
                    _onNameSheetDismissed();
                  }
                }

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 5,
                        decoration: BoxDecoration(
                          color: anivioTone(0xFF3A3A42),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'شن تبي تسمي مساعدتك؟',
                      style: ar(18, FontWeight.w900, AnivioColour.ink),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 16),
                      child: Text(
                        'هي مساعدتك في الأنمي والمانغا، واسمها الافتراضي '
                        'ميا. سمّيها زي ما تحب، والاسم بيظهر في كل مكان — '
                        'وتقدر تغيّره بعدين من اسمها في شاشة المحادثة.',
                        style: ar(13.5, FontWeight.w400, AnivioColour.muted),
                      ),
                    ),
                    Container(
                      constraints: const BoxConstraints(minHeight: 52),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: AnivioColour.panel,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: AnivioColour.line),
                      ),
                      child: TextField(
                        key: const ValueKey('assistantNameField'),
                        controller: _nameDraft,
                        maxLength: assistantNameMaxLength,
                        buildCounter: (
                          _, {
                          required currentLength,
                          required isFocused,
                          maxLength,
                        }) => null,
                        textInputAction: TextInputAction.done,
                        onSubmitted: (value) => unawaited(
                          choose(
                            value.trim().isEmpty ? defaultAssistantName : value,
                          ),
                        ),
                        cursorColor: AnivioColour.accent,
                        style: ar(16, FontWeight.w700, AnivioColour.ink),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                          hintText: defaultAssistantName,
                          hintStyle: ar(
                            15,
                            FontWeight.w500,
                            AnivioColour.faint,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: button(
                            'خليها ميا',
                            primary: false,
                            onTap: () =>
                                unawaited(choose(defaultAssistantName)),
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: button(
                            'حفظ الاسم',
                            key: const ValueKey('assistantNameSave'),
                            primary: true,
                            onTap: () => unawaited(
                              choose(
                                _nameDraft.text.trim().isEmpty
                                    ? defaultAssistantName
                                    : _nameDraft.text,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// Petal toast pill: shows the latest earn/unlock line briefly.
class _RewardsToast extends StatefulWidget {
  @override
  State<_RewardsToast> createState() => _RewardsToastState();
}

class _RewardsToastState extends State<_RewardsToast> {
  String? _line;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    rewardsToast.addListener(_onToast);
  }

  @override
  void dispose() {
    rewardsToast.removeListener(_onToast);
    _timer?.cancel();
    super.dispose();
  }

  void _onToast() {
    final line = rewardsToast.value;
    if (line == null || !mounted) return;
    setState(() => _line = line);
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 3200), () {
      if (mounted) setState(() => _line = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _line == null ? 0 : 1,
        duration: const Duration(milliseconds: 300),
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: anivioTone(0xFF1D1D23),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: const Color(0xFFE11D48).withValues(alpha: 0.55),
              ),
            ),
            child: Text(
              _line ?? '',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: AnivioColour.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Floating Mia's approved dodge (option 3, Hamza 2026-12-27):
/// she covers bottom actions (details episode eye/comment first
/// reported) on every screen the shell chrome floats over, so the
/// dodge lives here in the shell and covers them all — home,
/// season, community, library, more, details, category, search,
/// notifications, settings and every pushed route. Player, reader,
/// AI, auth, sheets and multi-select already hide her.
///
/// Tap still opens Mia (her own tap recognizer inside [child]).
/// A horizontal drag/flick past a short threshold makes her jump
/// in an arc to the other side; a shorter drag springs back. She
/// follows the finger while dragging so the gesture reads as
/// pushing her aside. Long-press jumps too, as the accessible
/// alternative to dragging. Reduced motion: instant side switch,
/// no arc. Her resting spot, size and overlap are unchanged
/// (end inset 18, above the capsule) until Hamza moves her.
class _FloatingMia extends StatefulWidget {
  const _FloatingMia({
    required this.bottom,
    required this.hidden,
    required this.onDragged,
    required this.child,
  });

  /// Scroll/sheet/selection hide: slides below the bar by layout
  /// only — never opacity/transform, which composite under native
  /// Apple glass platform views on iOS.
  final bool hidden;

  /// Resting bottom offset (capsule clearance + any Mia lift).
  final double bottom;

  /// Called once a drag passes the jump threshold, before release,
  /// so the shell can swallow the tap that release may still fire.
  final VoidCallback onDragged;
  final Widget child;

  @override
  State<_FloatingMia> createState() => _FloatingMiaState();
}

class _FloatingMiaState extends State<_FloatingMia>
    with SingleTickerProviderStateMixin {
  static const _inset = 18.0;
  static const _dragThreshold = 36.0;
  static const _flickVelocity = 350.0;
  static const _arcHeight = 72.0;

  late final AnimationController _jump = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  /// 0 = her approved resting side (end), 1 = the other side.
  double _side = 0;
  double _from = 0;
  double _to = 0;

  /// Finger-follow offset while dragging; 0 at rest.
  double _dragDx = 0;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _jump.addStatusListener((status) {
      if (status == AnimationStatus.completed && mounted) {
        setState(() {
          _side = _to;
          _jump.value = 0;
        });
      }
    });
  }

  @override
  void dispose() {
    _jump.dispose();
    super.dispose();
  }

  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  void _jumpToOtherSide() {
    _from = _side;
    _to = _side < 0.5 ? 1 : 0;
    _dragDx = 0;
    _dragging = false;
    if (_reduced) {
      setState(() => _side = _to);
      return;
    }
    _jump.forward(from: 0);
  }

  void _onDragUpdate(DragUpdateDetails d) {
    if (_jump.isAnimating) return;
    setState(() {
      _dragging = true;
      _dragDx += d.delta.dx;
    });
    if (_dragDx.abs() >= _dragThreshold) widget.onDragged();
  }

  void _onDragEnd(DragEndDetails d) {
    if (_jump.isAnimating) return;
    final velocity = d.primaryVelocity ?? 0;
    if (_dragDx.abs() >= _dragThreshold || velocity.abs() >= _flickVelocity) {
      widget.onDragged();
      _jumpToOtherSide();
    } else {
      setState(() {
        _dragging = false;
        _dragDx = 0;
      });
    }
  }

  void _onDragCancel() {
    if (_jump.isAnimating) return;
    setState(() {
      _dragging = false;
      _dragDx = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Physical x of her resting (end) and dodged (start) spots.
    final endX = rtl ? _inset : width - _inset - AnivioSizes.miaFloating;
    final startX = rtl ? width - _inset - AnivioSizes.miaFloating : _inset;
    return AnimatedBuilder(
      animation: _jump,
      builder: (context, child) {
        final t = Curves.easeInOutCubic.transform(_jump.value);
        final side = _jump.isAnimating || _jump.value > 0
            ? _from + (_to - _from) * t
            : _side;
        final arc = _jump.isAnimating
            ? math.sin(math.pi * _jump.value) * _arcHeight
            : 0.0;
        final x = (endX + (startX - endX) * side + _dragDx)
            .clamp(8.0, math.max(8.0, width - AnivioSizes.miaFloating - 8))
            .toDouble();
        // Hide offset animates alone; drag/jump position stays
        // instant (AnimatedPositioned lagged her finger).
        return TweenAnimationBuilder<double>(
          tween: Tween(end: widget.hidden ? -220.0 : 0.0),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          builder: (context, hideOffset, child) => Positioned(
            left: x,
            bottom: widget.bottom + arc + (_dragging ? 6 : 0) + hideOffset,
            child: child!,
          ),
          child: IgnorePointer(
            ignoring: widget.hidden,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragUpdate: _onDragUpdate,
              onHorizontalDragEnd: _onDragEnd,
              onHorizontalDragCancel: _onDragCancel,
              onLongPress: _jumpToOtherSide,
              child: child,
            ),
          ),
        );
      },
      child: _MiaMotion(child: widget.child),
    );
  }
}

/// Equipped Mia motion from the petal store (preview timings):
/// التمايل الهادي bob 3.4s, قفزة الفرح jump 1.15s,
/// دوّارة البتلات spin 2.6s, غفوة ميا slow bob 5.5s.
/// Reduced motion renders her still.
class _MiaMotion extends StatefulWidget {
  const _MiaMotion({required this.child});
  final Widget child;

  @override
  State<_MiaMotion> createState() => _MiaMotionState();
}

class _MiaMotionState extends State<_MiaMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
  )..repeat(reverse: true);
  String _motion = 'mia_calm';

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _sync(String motion) {
    if (motion == _motion) return;
    _motion = motion;
    _c.duration = switch (motion) {
      'mia_jump' => const Duration(milliseconds: 1150),
      'mia_spin' => const Duration(milliseconds: 2600),
      'mia_sleepy' => const Duration(milliseconds: 5500),
      _ => const Duration(milliseconds: 3400),
    };
    if (motion == 'mia_spin') {
      _c.repeat();
    } else {
      _c.repeat(reverse: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.child;
    return ValueListenableBuilder(
      valueListenable: rewardsState,
      builder: (context, state, _) {
        _sync(state?.equipped.miaMotion ?? 'mia_calm');
        return AnimatedBuilder(
          animation: _c,
          builder: (context, child) {
            final t = Curves.easeInOut.transform(_c.value);
            if (nativeGlassActive) {
              // Layout-only motion: a Transform layer composites
              // under native Apple glass platform views, so she
              // slid behind the hero poster button (Hamza).
              // Padding moves her in layout — no layer, topmost.
              // Spin/sleepy tilt degrade to the same bob here;
              // drawn-glass platforms keep the exact motions.
              final dy = switch (_motion) {
                'mia_jump' => -14 * math.sin(math.pi * t),
                'mia_sleepy' => 3 * t,
                'mia_spin' => -5 * math.sin(math.pi * _c.value),
                _ => -5 * t,
              };
              return Padding(
                padding: EdgeInsets.only(
                  top: dy > 0 ? dy : 0,
                  bottom: dy < 0 ? -dy : 0,
                ),
                child: child,
              );
            }
            return switch (_motion) {
              'mia_jump' => Transform.translate(
                offset: Offset(0, -14 * math.sin(math.pi * t)),
                child: child,
              ),
              'mia_spin' => Transform.rotate(
                angle: _c.value * 2 * math.pi,
                child: child,
              ),
              'mia_sleepy' => Transform.translate(
                offset: Offset(0, 3 * t),
                child: Transform.rotate(angle: 0.04 * (t - 0.5), child: child),
              ),
              _ => Transform.translate(offset: Offset(0, -5 * t), child: child),
            };
          },
          child: widget.child,
        );
      },
    );
  }
}
