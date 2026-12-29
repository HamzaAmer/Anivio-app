// Home, rebuilt from the design reference.
//
// Reference: docs/anivio-full-redesign-preview.html, <section data-screen="home">
// (rendered target: out/renders/402x874/home.png).
// Tokens: docs/design/theme/anivio_tokens.dart. Every colour, radius, size and
// weight below comes from it, except the three values the reference states and
// the extractor does not carry, each marked "from the reference CSS".
//
// Scope: this file is the home section only. The floating bottom navigation and
// the AI button are siblings of the sections in the reference (nav.bottomnav and
// button.ai-fab), not part of home, so they are shell chrome and are not built
// here. The section's own bottom padding (108) is kept so the rhythm matches.
//
// Icons: the reference draws Lucide icons injected at runtime by its inlined
// Lucide script. The app's own icon set (assets/hero) is used instead, which is
// the app's existing convention; it is not the reference's Lucide path data.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/app_state.dart';
import '../data/repositories/community_repository.dart';
import '../data/account_scope.dart';
import '../data/assistant_name.dart';
import '../data/auth_gateway.dart';
import '../data/history_store.dart';
import '../data/notification_preferences.dart';
import '../data/episode_reminder.dart';
import '../data/my_list.dart';
import '../data/reading_progress.dart';
import '../data/sources/anilist_source.dart' show BrowseSource;
import '../design/anivio_icons.dart';
import '../glass/native_glass.dart';
import '../glass/glass_segmented.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_material.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_design_system.dart';
import '../design/mia_character.dart';
import '../design/sakura_loading.dart';
import '../design/sakura_refresh.dart';
import '../data/rewards.dart' show RewardsRepository;
import 'nav_args.dart';
import 'real_data_widgets.dart';
import 'rewards_widgets.dart' show RewardsHomeStrip;
import '../data/mia_daily.dart' show MiaDailyRepository;
import 'mia_daily_reference.dart' show MiaDailyHomeStrip;

class ReferenceHomeScreen extends StatefulWidget {
  const ReferenceHomeScreen({
    super.key,
    this.onSearch,
    this.onOpenCategory,
    this.onOpenLibrary,
    this.onNotifications,
    this.onOpenDetails,
    this.onOpenPlayer,
    this.onOpenReader,
    this.onOpenAi,
    this.onOpenSupport,
    this.onOpenStore,
    this.onOpenTitles,
    this.onOpenMiaDaily,
    this.source,
    this.auth,
    this.communitySource,
  });

  /// Browse calls the feeds do not cover (manga/manhwa top rated,
  /// movies, because-you-watched). Null uses the shared AniList source;
  /// tests inject a fake.
  final BrowseSource? source;

  /// For the greeting name and the bell dot. Null uses the real gateway.
  final AuthGateway? auth;

  /// Unread community notifications for the bell dot. Null uses the
  /// Supabase repository; tests inject a fake.
  final CommunitySource? communitySource;

  /// The header's search button opens the full search screen
  /// directly (user 2026-12-15: adopt the better search, first tap).
  final VoidCallback? onSearch;

  /// A section's المزيد opens that section's full category page,
  /// carrying the exact catalog query the row itself uses.
  final OpenCategory? onOpenCategory;

  /// أكمل المشاهدة's الكل opens the library tab, where every
  /// watching/reading work lives (home shows only the first three).
  final VoidCallback? onOpenLibrary;

  /// The header's bell opens the notifications center.
  final VoidCallback? onNotifications;

  /// Hero tap opens the hero work's details.
  final OpenDetails? onOpenDetails;

  /// Continue-watching anime card opens the player on that episode.
  final OpenPlayer? onOpenPlayer;

  /// Continue-reading card opens the reader on that chapter.
  final OpenReader? onOpenReader;

  /// Mia's greeting line opens her chat.
  final VoidCallback? onOpenAi;

  /// The one-time support card's button opens خيارات الدعم at the
  /// top of Settings (owner 2026-12-20).
  final VoidCallback? onOpenSupport;

  /// بتلات ساكورا chips: petals open the store, title opens titles.
  final VoidCallback? onOpenStore;
  final VoidCallback? onOpenTitles;

  /// باب ميا اليومي strip under the greeting.
  final VoidCallback? onOpenMiaDaily;

  @override
  State<ReferenceHomeScreen> createState() => _ReferenceHomeScreenState();
}

class _ReferenceHomeScreenState extends State<ReferenceHomeScreen> {
  int _chip = 0;

  static const _chips = ['الكل', 'أنمي', 'مانغا', 'مانهوا', 'أفلام'];

  BrowseSource get _source => widget.source ?? anilistSource;
  AuthGateway get _auth => widget.auth ?? authGateway;

  String? _name;
  bool _bellDot = false;
  // Episode-notification read/dismissed keys (same store the
  // notifications page writes): a read episode must not light
  // the bell (Hamza 2026-12-23: dot stayed after كل شيء مقروء).
  Set<String> _episodeReadKeys = {};
  Set<String> _episodeDismissedKeys = {};
  bool _episodesAllowed = true;
  bool _hintDismissed = true; // until prefs answer; no flash of the hint
  bool _supportCardDismissed = true; // same: never flash it at a returning user
  final Map<int, ReadingPosition?> _readPos = {};

  /// Browse-backed rows by key: null = loading, [] = loaded empty,
  /// and [_browseFailed] marks the error state with retry.
  final Map<String, List<Media>?> _browse = {};
  final Set<String> _browseFailed = {};

  /// Home never ends: the page scroll drives the endless
  /// latest-episodes rows at the bottom (see [_endlessAired]).
  final ScrollController _scroll = ScrollController();
  int _autoLoads = 0;

  /// How many aired episodes the mid-page أحدث الحلقات row shows —
  /// one fetched page. Everything older continues in the endless
  /// rows at the end, so no episode is drawn twice.
  static const int _airedFirstPage = 20;

  /// Endless catalog tail for the manga/manhwa/movie chips (the
  /// الكل/أنمي chips already never end via the aired-episodes tail).
  /// Page 1 is what the chip's first rows already show, so the tail
  /// starts at page 2 and dedupes against everything on screen.
  final Map<int, List<Media>> _tailItems = {};
  final Map<int, int> _tailPage = {};
  final Set<int> _tailBusy = {};
  final Set<int> _tailFailed = {};
  final Set<int> _tailEnded = {};
  static const int _tailPer = 18;

  @override
  void initState() {
    super.initState();
    catalog.addListener(_onCatalogChanged);
    myList.addListener(_onLibraryChanged);
    lastEpisode.addListener(_rebuild);
    historyStore.addListener(_onHistoryChanged);
    userTick.addListener(_onUserTick);
    notificationsTick.addListener(_loadBell);
    tabRetapTick.addListener(_onTabRetap);
    airedFeed.items.addListener(_onAiredChanged);
    _scroll.addListener(_onScroll);
    topRatedFeed.items.addListener(_onTopRatedChanged);
    mangaFeed.items.addListener(_onComicFeedChanged);
    manhwaFeed.items.addListener(_onComicFeedChanged);
    assistantName.addListener(_rebuild);
    _loadName();
    _loadHint();
    _loadBell();
    // بتلات ساكورا: daily login +15 / streak, server-deduped by day.
    unawaited(RewardsRepository.instance.dailyLogin());
    // باب ميا اليومي: local cache first (strip/dot), then server.
    unawaited(MiaDailyRepository.instance.load());
    _ensureFeeds();
    _loadBecause();
    _loadReadPositions();
    _startHeroRotation();
  }

  void _onTabRetap() {
    if (tabRetapTick.value.tab != 0 || !_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    catalog.removeListener(_onCatalogChanged);
    myList.removeListener(_onLibraryChanged);
    lastEpisode.removeListener(_rebuild);
    historyStore.removeListener(_onHistoryChanged);
    userTick.removeListener(_onUserTick);
    tabRetapTick.removeListener(_onTabRetap);
    notificationsTick.removeListener(_loadBell);
    _becauseTimer?.cancel();
    airedFeed.items.removeListener(_onAiredChanged);
    topRatedFeed.items.removeListener(_onTopRatedChanged);
    mangaFeed.items.removeListener(_onComicFeedChanged);
    manhwaFeed.items.removeListener(_onComicFeedChanged);
    assistantName.removeListener(_rebuild);
    _scroll.removeListener(_onScroll);
    _heroTimer?.cancel();
    _heroIndex.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// Cache invalidation, split by what each source actually feeds:
  /// the continue list reads the library + dated history, the bell
  /// dot reads the aired feed + library + watched history, and the
  /// hero pool reads the catalog (trending) + the top-rated feed.
  /// Everything else rebuilds without dropping those caches, so a
  /// scroll-driven or feed-driven rebuild never re-sorts/re-scans.
  void _onCatalogChanged() {
    _heroPoolCache.clear();
    // A catalog (re)load must never leave a feed row empty with
    // nobody asking for it: re-ensure the visible chip's feeds.
    _ensureFeeds();
    _rebuild();
  }

  void _onTopRatedChanged() {
    _heroPoolCache.clear();
    _rebuild();
  }

  /// Manga/manhwa feeds feed the الكل/مانغا/مانهوا hero pools.
  void _onComicFeedChanged() {
    _heroPoolCache.clear();
    _rebuild();
  }

  Timer? _becauseTimer;

  /// Library/history-driven rows («لأنك شاهدت», continue reading
  /// positions) follow the library: a change schedules one
  /// debounced reload instead of leaving yesterday's row up.
  void _scheduleLibraryRows() {
    _becauseTimer?.cancel();
    _becauseTimer = Timer(const Duration(milliseconds: 800), () {
      if (!mounted) return;
      unawaited(_loadBecause());
      unawaited(_loadReadPositions());
    });
  }

  void _onLibraryChanged() {
    _continueCache = null;
    _hasNewCache = null;
    _scheduleLibraryRows();
    _rebuild();
  }

  void _onHistoryChanged() {
    _continueCache = null;
    _hasNewCache = null;
    _scheduleLibraryRows();
    _rebuild();
  }

  void _onAiredChanged() {
    _hasNewCache = null;
    _rebuild();
  }

  /// The greeting name is server state: re-read it when the user
  /// changes elsewhere (e.g. edit display name in account settings),
  /// not just rebuild with the stale cached name.
  void _onUserTick() {
    // Account switch swaps library/history under us.
    _readPos.clear();
    _name = null;
    _supportCardDismissed = true;
    _loadHint();
    _loadReadPositions();
    _continueCache = null;
    _hasNewCache = null;
    _heroPoolCache.clear();
    _rebuild();
    _loadName();
    unawaited(MiaDailyRepository.instance.load(force: true));
  }

  Future<void> _loadName() async {
    if (!_auth.signedIn) {
      if (mounted && _name != null) setState(() => _name = null);
      return;
    }
    final cached = _auth.cachedDisplayName;
    if (cached != null && cached != _name && mounted) {
      setState(() => _name = cached);
    }
    try {
      final user = await _auth.currentUser();
      if (mounted && user?.displayName != null) {
        setState(() => _name = user!.displayName);
        return;
      }
    } catch (_) {}
    try {
      final username = await _auth.username();
      if (mounted && _name == null) {
        setState(() => _name = username);
      }
    } catch (_) {
      // No display name and no username: greet without a name
      // rather than publishing the email's local part.
      if (mounted && _name == null) setState(() => _name = null);
    }
  }

  Future<void> _loadHint() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (mounted) {
        setState(() {
          _hintDismissed = prefs.getBool('home_hint_dismissed') ?? false;
          _supportCardDismissed =
              prefs.getBool(AccountScope.key('support_card_dismissed_v1')) ??
              false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _hintDismissed = false);
    }
  }

  Future<void> _dismissHint() async {
    setState(() => _hintDismissed = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('home_hint_dismissed', true);
    } catch (_) {}
  }

  /// The support card shows once: dismissing it, or tapping through
  /// to خيارات الدعم, retires it for good (local pref, like the hint).
  Future<void> _retireSupportCard() async {
    setState(() => _supportCardDismissed = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(AccountScope.key('support_card_dismissed_v1'), true);
    } catch (_) {}
  }

  void _openSupport() {
    _retireSupportCard();
    widget.onOpenSupport?.call();
  }

  Widget _supportCard() {
    // No-cards: a plain section on the background, hairlines only.
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.symmetric(vertical: 17),
      decoration: BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: rdSurfaceBorder),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AnivioColour.accent_soft,
              shape: BoxShape.circle,
            ),
            child: AnivioIcon('heart', size: 21, color: AnivioColour.accent2),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Anivio مجاني للجميع',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s16,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'لو حبيت تدعم تطويره، خيارات الدعم موجودة هنا',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13.5,
                    height: 1.5,
                    color: AnivioColour.muted,
                  ),
                ),
                const SizedBox(height: 13),
                GlassPillButton(
                  onTap: _openSupport,
                  title: 'خيارات الدعم',
                  prominent: true,
                  height: 48,
                  fontSize: 15,
                  fallback: AnivioPressable(
                    onTap: _openSupport,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      decoration: BoxDecoration(
                        color: AnivioColour.accent,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          'خيارات الدعم',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s15,
                            fontWeight: FontWeight.w900,
                            color: anivioTone(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Semantics(
            button: true,
            label: 'إخفاء بطاقة الدعم',
            child: GlassCircleButton(
              onTap: _retireSupportCard,
              symbol: 'xmark',
              label: 'إخفاء بطاقة الدعم',
              size: 36,
              fallback: AnivioPressable(
                onTap: _retireSupportCard,
                behavior: HitTestBehavior.opaque,
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: AnivioIcon('x', size: 17, color: AnivioColour.faint),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The bell dot: unread community notifications when signed in. New
  /// episodes for library titles also light it (computed in build).
  Future<void> _loadBell() async {
    // Episode read/dismissed state first: notificationsTick bumps
    // on every mark-read/delete in the notifications page, so the
    // dot follows unread-only both ways.
    try {
      final sp = await SharedPreferences.getInstance();
      _episodeReadKeys =
          (sp.getStringList(
                    AccountScope.key('notifications_episode_read_v1'),
                  ) ??
                  const [])
              .toSet();
      _episodeDismissedKeys =
          (sp.getStringList(AccountScope.key('notifications_dismissed_v1')) ??
                  const [])
              .toSet();
      final prefs = await NotificationPreferences.load();
      _episodesAllowed = prefs.allows('episodes');
      _hasNewCache = null;
      if (mounted) setState(() {});
      // Phone alerts for upcoming library episodes: re-planned on
      // launch/return, never prompting for permission here.
      unawaited(EpisodeReminder.instance.refresh(entries: myList.entries));
      if (!prefs.allows('community')) {
        if (mounted && _bellDot) setState(() => _bellDot = false);
        return;
      }
    } catch (_) {}
    final source = widget.communitySource ?? communityRepo;
    if (!source.signedIn) {
      if (mounted && _bellDot) setState(() => _bellDot = false);
      return;
    }
    try {
      final notes = await source.notifications();
      if (!mounted) return;
      final dot = notes.any((n) => !n.read);
      if (dot != _bellDot) setState(() => _bellDot = dot);
    } catch (_) {}
  }

  void _ensureFeeds() {
    if (topRatedFeed.items.value.isEmpty) unawaited(topRatedFeed.more());
    if (airedFeed.items.value.isEmpty) unawaited(airedFeed.more());
    // «الكل» carries manga + manhwa rows too, so its feeds load
    // there as well — الكل is not just أنمي under another name.
    if ((_chip == 0 || _chip == 2) && mangaFeed.items.value.isEmpty) {
      unawaited(mangaFeed.more());
    }
    if ((_chip == 0 || _chip == 3) && manhwaFeed.items.value.isEmpty) {
      unawaited(manhwaFeed.more());
    }
    if (_chip == 4) {
      // The أفلام hero reads the same browse rows the sections show;
      // start them here so the hero is a film from the first frame
      // the data lands, never an anime stand-in.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _chip != 4) return;
        unawaited(
          _loadBrowse(
            'movies',
            () => _source.browse(
              sort: 'POPULARITY_DESC',
              format: 'MOVIE',
              per: 18,
            ),
          ),
        );
        unawaited(
          _loadBrowse(
            'moviesTop',
            () => _source.browse(sort: 'SCORE_DESC', format: 'MOVIE', per: 18),
          ),
        );
      });
    }
  }

  bool get _nearBottom {
    if (!_scroll.hasClients) return false;
    final pos = _scroll.position;
    return pos.pixels >= pos.maxScrollExtent - 800;
  }

  void _onScroll() {
    if (!_nearBottom) {
      _autoLoads = 0;
      return;
    }
    if (_chip >= 2) {
      unawaited(_loadMoreTail(_chip));
    } else {
      unawaited(_loadMoreAired());
    }
  }

  /// Next catalog page for a manga/manhwa/movie chip: same AniList
  /// filters as the chip's own rows (manga type, manhwa = manga from
  /// KR, movies = MOVIE format), deduped, honest end/failure.
  Future<void> _loadMoreTail(int chip) async {
    if (_tailBusy.contains(chip) ||
        _tailEnded.contains(chip) ||
        _tailFailed.contains(chip)) {
      return;
    }
    _tailBusy.add(chip);
    if (mounted) setState(() {});
    final page = (_tailPage[chip] ?? 1) + 1;
    try {
      final items = await _source.browse(
        sort: 'POPULARITY_DESC',
        type: chip == 4 ? 'ANIME' : 'MANGA',
        country: chip == 3 ? 'KR' : null,
        format: chip == 4 ? 'MOVIE' : null,
        page: page,
        per: _tailPer,
      );
      _tailPage[chip] = page;
      if (items.length < _tailPer) _tailEnded.add(chip);
      // Only what this chip actually shows above the tail: excluding
      // another chip's row would silently skip works never displayed
      // here (e.g. manhwa-feed titles missing from the manga tail).
      final shown = <int?>{
        for (final m in _tailItems[chip] ?? const <Media>[]) m.id,
        if (chip == 2)
          for (final m in mangaFeed.items.value) m.id,
        if (chip == 2)
          for (final m in _browse['mangaTop'] ?? const <Media>[]) m.id,
        if (chip == 3)
          for (final m in manhwaFeed.items.value) m.id,
        if (chip == 3)
          for (final m in _browse['manhwaTop'] ?? const <Media>[]) m.id,
        if (chip == 4)
          for (final m in _browse['movies'] ?? const <Media>[]) m.id,
        if (chip == 4)
          for (final m in _browse['moviesTop'] ?? const <Media>[]) m.id,
      };
      final fresh = [
        for (final m in items)
          if (shown.add(m.id)) m,
      ];
      _tailItems[chip] = [...?_tailItems[chip], ...fresh];
      // A page that deduped to nothing still advances; keep going
      // while the user sits at the bottom (capped like the aired tail).
      if (fresh.isEmpty &&
          !_tailEnded.contains(chip) &&
          _chip == chip &&
          _nearBottom &&
          _autoLoads < 3) {
        _autoLoads++;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_loadMoreTail(chip));
        });
      } else if (_chip == chip && _nearBottom && _autoLoads < 3) {
        _autoLoads++;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_loadMoreTail(chip));
        });
      }
    } catch (_) {
      _tailFailed.add(chip);
    } finally {
      _tailBusy.remove(chip);
      if (mounted) setState(() {});
    }
  }

  void _retryTail(int chip) {
    _tailFailed.remove(chip);
    unawaited(_loadMoreTail(chip));
  }

  /// Fetch the next page of aired episodes for the endless rows.
  /// [EpisodeFeed.more] already dedupes by work+episode and marks
  /// failure/end honestly; here we only decide when to ask. If the
  /// new row still leaves the user near the bottom, ask once more
  /// (capped, so a page of duplicates cannot spin requests).
  Future<void> _loadMoreAired() async {
    if (_chip == 2 || _chip == 3 || _chip == 4) return;
    if (airedFeed.busy.value || airedFeed.ended.value) return;
    if (airedFeed.failed.value) return;
    await airedFeed.more();
    if (!mounted || airedFeed.failed.value || airedFeed.ended.value) {
      return;
    }
    if (_nearBottom && _autoLoads < 3) {
      _autoLoads++;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadMoreAired());
      });
    }
  }

  /// Pull-to-refresh: catalog, feeds and browse rows refetch; the
  /// current content stays on screen while they do.
  Future<void> _refresh() async {
    _browse.clear();
    _heroPoolCache.clear();
    _browseFailed.clear();
    _tailItems.clear();
    _tailPage.clear();
    _tailFailed.clear();
    _tailEnded.clear();
    await loadCatalog();
    topRatedFeed.reset();
    airedFeed.reset();
    mangaFeed.reset();
    manhwaFeed.reset();
    _ensureFeeds();
    await Future.wait([
      topRatedFeed.more(),
      airedFeed.more(),
      _loadBecause(),
      _loadBell(),
    ]);
    if (mounted) setState(() {});
  }

  final Map<String, int> _browseGen = {};

  Future<void> _loadBrowse(
    String key,
    Future<List<Media>> Function() fetch,
  ) async {
    if (_browse.containsKey(key) && !_browseFailed.contains(key)) return;
    final gen = (_browseGen[key] ?? 0) + 1;
    _browseGen[key] = gen;
    setState(() {
      _browse[key] = null;
      _browseFailed.remove(key);
    });
    try {
      final items = await fetch();
      // A refresh that started later owns this row now; a stale
      // answer must not overwrite it (or resurrect a cleared row
      // into eternal loading).
      if (mounted && _browseGen[key] == gen) {
        setState(() {
          _browse[key] = items;
          _heroPoolCache.clear();
        });
      }
    } catch (_) {
      if (mounted && _browseGen[key] == gen) {
        setState(() => _browseFailed.add(key));
      }
    }
  }

  /// "لأنك شاهدت X": real only when the dated history has a title with
  /// known genres; the row is same-genre works not already in the
  /// library. Any failure hides the section — home never errors for it.
  int _becauseGen = 0;

  Future<void> _loadBecause() async {
    final gen = ++_becauseGen;
    final latest = historyStore.latest;
    if (latest == null || latest.genres.isEmpty) {
      if (mounted && _browse.containsKey('because')) {
        setState(() => _browse.remove('because'));
      }
      return;
    }
    try {
      final items = await _source.browse(
        sort: 'POPULARITY_DESC',
        type: latest.manga ? 'MANGA' : 'ANIME',
        genre: latest.genres.first,
        per: 18,
      );
      final inLibrary = {for (final e in myList.entries) e.id};
      final filtered = [
        for (final m in items)
          if (m.id != latest.mediaId && !inLibrary.contains(m.id)) m,
      ].take(10).toList();
      if (!mounted || gen != _becauseGen) return;
      setState(() {
        if (filtered.isEmpty) {
          _browse.remove('because');
        } else {
          _browse['because'] = filtered;
        }
      });
    } catch (_) {}
  }

  Future<void> _loadReadPositions() async {
    final scope = AccountScope.revision;
    for (final e in myList.entries.where((e) => e.manga)) {
      final pos = await readingProgress.load(e.id);
      if (scope != AccountScope.revision) return;
      _readPos[e.id] = pos;
    }
    if (mounted) setState(() {});
  }

  List<ListEntry>? _continueCache;
  bool? _hasNewCache;

  /// Continue entries: watching/reading library works, most recently
  /// touched first (dated history), then newest additions. Cached:
  /// the dated-history scan + sort runs only when the library or
  /// history actually changes (see the listeners in initState),
  /// not on every build (hero ticks, feed appends, chip taps).
  List<ListEntry> get _continue => _continueCache ??= _computeContinue();

  List<ListEntry> _computeContinue() {
    final latestAt = <int, DateTime>{};
    for (final e in historyStore.events) {
      final cur = latestAt[e.mediaId];
      if (cur == null || e.at.isAfter(cur)) latestAt[e.mediaId] = e.at;
    }
    final entries = myList.entries
        .where((e) => e.status == 'watching' || e.status == 'reading')
        .toList();
    entries.sort((a, b) {
      final da = latestAt[a.id], db = latestAt[b.id];
      if (da != null && db != null) return db.compareTo(da);
      if (da != null) return -1;
      if (db != null) return 1;
      return 0;
    });
    return entries.take(3).toList();
  }

  /// Cached like [_continue]: scanning the whole aired feed against
  /// the library on every build was pure waste between feed appends.
  bool get _hasNewEpisodes => _hasNewCache ??= _computeHasNewEpisodes();

  bool _computeHasNewEpisodes() {
    if (!_episodesAllowed) return false;
    for (final aired in airedFeed.items.value) {
      final id = aired.media.id;
      if (id == null) continue;
      final entry = myList.of(id);
      if (entry == null || entry.manga) continue;
      if (entry.status != 'watching' && entry.status != 'planned') continue;
      // Beyond highest watched, not the resume pointer (which
      // already points at the next episode after a completion).
      if (aired.episode <= historyStore.highestWatched(id)) continue;
      final key = 'ep:$id:${aired.episode}';
      if (_episodeReadKeys.contains(key) ||
          _episodeDismissedKeys.contains(key)) {
        continue;
      }
      return true;
    }
    return false;
  }

  /// Hero rotation (user 2026-12-15): the hero card is not fixed on
  /// one title — it rotates through real top-rated + trending works
  /// with banners, starting at a different title each app open and
  /// advancing with a simple fade while Home is at the top.
  /// A notifier, not setState: the 9s rotation rebuilds only the
  /// hero subtree (see build), never the whole page under it.
  final ValueNotifier<int> _heroIndex = ValueNotifier(
    math.Random().nextInt(1 << 20),
  );
  Timer? _heroTimer;

  /// One cached pool per chip: the rotating hero follows the chip
  /// (Hamza): الكل mixes anime + manga + manhwa, أنمي is anime only,
  /// مانغا manga only, مانهوا manhwa only, أفلام films only.
  final Map<int, List<({Media media, String badge})>> _heroPoolCache = {};

  List<({Media media, String badge})> get _heroPool =>
      _heroPoolCache[_chip] ??= _computeHeroPool(_chip);

  static bool _isFilm(Media m) => !m.manga && m.format == 'MOVIE';
  static bool _isAnime(Media m) => !m.manga && m.format != 'MOVIE';
  static bool _isManga(Media m) => m.medium == 'manga';
  static bool _isManhwa(Media m) => m.medium == 'manhwa';

  List<({Media media, String badge})> _computeHeroPool(int chip) {
    final seen = <int?>{};
    // The hero fills its frame from the poster (coverExtraLarge /
    // cover); a banner is only the last fallback. Requiring a banner
    // emptied the manga/manhwa pools — AniList comics rarely carry
    // one — so any real artwork qualifies.
    bool usable(Media m) =>
        (m.cover.isNotEmpty ||
            (m.coverExtraLarge?.isNotEmpty ?? false) ||
            (m.banner?.isNotEmpty ?? false)) &&
        seen.add(m.id);
    List<({Media media, String badge})> pick(
      List<Media> items,
      String badge,
      bool Function(Media) kind,
    ) => [
      for (final m in items)
        if (kind(m) && usable(m)) (media: m, badge: badge),
    ];

    final anime = [
      ...pick(topRatedFeed.items.value, 'الأعلى تقييمًا', _isAnime),
      ...pick(trending, 'رائج الآن', _isAnime),
    ];
    final manga = [
      ...pick(mangaFeed.items.value, 'رائج الآن', _isManga),
      ...pick(_browse['mangaTop'] ?? const [], 'الأعلى تقييمًا', _isManga),
    ];
    final manhwa = [
      ...pick(manhwaFeed.items.value, 'رائج الآن', _isManhwa),
      ...pick(_browse['manhwaTop'] ?? const [], 'الأعلى تقييمًا', _isManhwa),
    ];
    final films = [
      ...pick(_browse['movies'] ?? const [], 'رائج الآن', _isFilm),
      ...pick(_browse['moviesTop'] ?? const [], 'الأعلى تقييمًا', _isFilm),
    ];

    final pool = switch (chip) {
      1 => anime,
      2 => manga,
      3 => manhwa,
      4 => films,
      // الكل: round-robin so the rotation genuinely alternates
      // anime / manga / manhwa instead of exhausting one kind first.
      _ => [
        for (var i = 0; i < 10; i++)
          for (final kind in [anime, manga, manhwa])
            if (i < kind.length) kind[i],
      ],
    };
    return pool.take(10).toList();
  }

  ({Media media, String badge})? get _heroEntry {
    final pool = _heroPool;
    if (pool.isEmpty) return null;
    return pool[_heroIndex.value % pool.length];
  }

  void _startHeroRotation() {
    _heroTimer?.cancel();
    _heroTimer = Timer.periodic(const Duration(seconds: 9), (_) {
      if (!mounted || _heroPool.length < 2) return;
      // Hidden tab / covered by a pushed route / backgrounded app:
      // a Timer is not a ticker, so TickerMode alone never stopped
      // this rotation (or its image swaps) off-screen.
      if (!TickerMode.valuesOf(context).enabled) return;
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
        return;
      }
      if (MediaQuery.disableAnimationsOf(context)) return;
      // Don't swap the card under the user's finger or while they
      // are reading further down the page.
      if (_scroll.hasClients && _scroll.offset > 400) return;
      _heroIndex.value++;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = catalog.value;
    final cont = _continue;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: SafeArea(
          bottom: false,
          child: SakuraRefresh(
            onRefresh: () async {
              await _refresh();
              return true;
            },
            // Slivers, not one eager Column: the endless tails below
            // (older episodes by day, manga/manhwa/movie rows) used
            // to build every accumulated row on every rebuild. The
            // fixed head/sections stay a plain list; only the tails
            // are lazy builders. Same padding (.screen: 10/18/108),
            // same scroll controller and refresh.
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.only(top: 10, left: 18, right: 18),
                  sliver: SliverList.list(
                    children: [
                      _appHead(),
                      MiaDailyHomeStrip(onTap: widget.onOpenMiaDaily ?? () {}),
                      const SizedBox(height: 14),
                      RewardsHomeStrip(
                        onOpenStore: widget.onOpenStore ?? () {},
                        onOpenTitles: widget.onOpenTitles ?? () {},
                      ),
                      _chipsRow(),
                      if (state.snapshot == null &&
                          state.status == LoadStatus.error)
                        StatePanel.error(onRetry: loadCatalog)
                      else
                        // Isolated: a rotation tick rebuilds this
                        // subtree only, not the page below it. Feed /
                        // catalog changes still rebuild the page and
                        // re-run this builder with the fresh pool.
                        ValueListenableBuilder<int>(
                          valueListenable: _heroIndex,
                          builder: (_, _, _) {
                            final entry = _heroEntry;
                            if (entry == null) {
                              return const SakuraLoading(
                                size: 84,
                                minHeight: 420,
                                label: 'جارٍ التحميل…',
                              );
                            }
                            return AnimatedSwitcher(
                              duration: const Duration(milliseconds: 1100),
                              switchInCurve: Curves.easeOut,
                              switchOutCurve: Curves.easeIn,
                              // No fade layer under Apple glass: the
                              // default FadeTransition wraps the hero's
                              // native glass buttons in Opacity, and
                              // that layer composited the poster over
                              // floating Mia (Hamza, again) — same
                              // rule as AnivioTabTransition. Native
                              // glass swaps instantly; drawn glass
                              // keeps the approved fade.
                              transitionBuilder: (child, animation) =>
                                  nativeGlassActive
                                  ? child
                                  : FadeTransition(
                                      opacity: animation,
                                      child: child,
                                    ),
                              child: KeyedSubtree(
                                key: ValueKey(
                                  'hero-${entry.media.id}-${entry.media.name}',
                                ),
                                child: _hero(entry.media, badge: entry.badge),
                              ),
                            );
                          },
                        ),
                      if (!_supportCardDismissed) _supportCard(),
                      if (cont.isNotEmpty) ...[
                        _sectionHead(
                          'أكمل المشاهدة',
                          icon: 'history',
                          trailing: 'الكل',
                          onTrailing: widget.onOpenLibrary,
                        ),
                        for (var i = 0; i < cont.length; i++)
                          _continueEntry(cont[i], last: i == cont.length - 1),
                      ] else if (!_hintDismissed) ...[
                        _sectionHead('أكمل المشاهدة', icon: 'history'),
                        _hintCard(),
                      ],
                      ..._sections(),
                    ],
                  ),
                ),
                ..._tailSlivers(),
                const SliverToBoxAdapter(child: SizedBox(height: 108)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The endless tail under the fixed sections, as lazy slivers.
  List<Widget> _tailSlivers() {
    return switch (_chip) {
      2 => _endlessTail(2, 'المزيد من المانغا'),
      3 => _endlessTail(3, 'المزيد من المانهوا'),
      4 => _endlessTail(4, 'المزيد من الأفلام'),
      _ => _endlessAired(),
    };
  }

  /// Horizontal page padding for a tail sliver (the head list above
  /// carries its own).
  Widget _padTail(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    sliver: sliver,
  );

  /// A section head whose المزيد opens that section's endless
  /// category page. [args] carries the exact query the row below it
  /// uses (feed sort/type/country, or the browse call), so the page
  /// is the same list continued — never Search.
  Widget _categoryHead(HomeCategoryArgs args) {
    return _sectionHead(
      args.title,
      icon: args.icon,
      trailing: 'المزيد',
      onTrailing: widget.onOpenCategory == null
          ? null
          : () => widget.onOpenCategory!(args),
    );
  }

  /// The fixed poster sections for the selected chip (the endless
  /// tail is separate lazy slivers, see [_tailSlivers]). Order is the approved
  /// one: رائج الآن، الأعلى هذا الأسبوع، then أحدث الحلقات, then the
  /// rest. Manga/manhwa/movie chips swap the row sources and drop the
  /// episode row (it is anime-only data).
  List<Widget> _sections() {
    switch (_chip) {
      case 2:
        return [
          _categoryHead(
            const HomeCategoryArgs(
              title: 'رائج الآن',
              icon: 'flame',
              subtitle: 'مانغا',
              sort: 'POPULARITY_DESC',
              type: 'MANGA',
            ),
          ),
          _feedRow(mangaFeed),
          _categoryHead(
            const HomeCategoryArgs(
              title: 'الأعلى تقييمًا',
              icon: 'star',
              subtitle: 'مانغا',
              sort: 'SCORE_DESC',
              type: 'MANGA',
            ),
          ),
          _browseRow(
            'mangaTop',
            () => _source.browse(sort: 'SCORE_DESC', type: 'MANGA', per: 18),
          ),
        ];
      case 3:
        return [
          _categoryHead(
            const HomeCategoryArgs(
              title: 'رائج الآن',
              icon: 'flame',
              subtitle: 'مانهوا',
              sort: 'POPULARITY_DESC',
              type: 'MANGA',
              country: 'KR',
            ),
          ),
          _feedRow(manhwaFeed),
          _categoryHead(
            const HomeCategoryArgs(
              title: 'الأعلى تقييمًا',
              icon: 'star',
              subtitle: 'مانهوا',
              sort: 'SCORE_DESC',
              type: 'MANGA',
              country: 'KR',
            ),
          ),
          _browseRow(
            'manhwaTop',
            () => _source.browse(
              sort: 'SCORE_DESC',
              type: 'MANGA',
              country: 'KR',
              per: 18,
            ),
          ),
        ];
      case 4:
        return [
          _categoryHead(
            const HomeCategoryArgs(
              title: 'رائج الآن',
              icon: 'flame',
              subtitle: 'أفلام',
              sort: 'POPULARITY_DESC',
              format: 'MOVIE',
            ),
          ),
          _browseRow(
            'movies',
            () => _source.browse(
              sort: 'POPULARITY_DESC',
              format: 'MOVIE',
              per: 18,
            ),
          ),
          _categoryHead(
            const HomeCategoryArgs(
              title: 'الأعلى تقييمًا',
              icon: 'star',
              subtitle: 'أفلام',
              sort: 'SCORE_DESC',
              format: 'MOVIE',
            ),
          ),
          _browseRow(
            'moviesTop',
            () => _source.browse(sort: 'SCORE_DESC', format: 'MOVIE', per: 18),
          ),
        ];
      default:
        final because = _browse['because'];
        final latest = historyStore.latest;
        return [
          _categoryHead(
            const HomeCategoryArgs(
              title: 'رائج الآن',
              icon: 'flame',
              subtitle: 'أنمي',
              sort: 'TRENDING_DESC',
            ),
          ),
          _mediaRow(trending),
          _categoryHead(
            const HomeCategoryArgs(
              // SCORE_DESC is all-time rating, not a weekly chart.
              title: 'الأعلى تقييمًا',
              icon: 'star',
              subtitle: 'أنمي',
              sort: 'SCORE_DESC',
            ),
          ),
          _feedRow(topRatedFeed),
          _categoryHead(
            const HomeCategoryArgs(
              title: 'أحدث الحلقات',
              icon: 'clapperboard',
              subtitle: 'أنمي',
              aired: true,
            ),
          ),
          _airedRow(),
          if (because != null && because.isNotEmpty && latest != null) ...[
            _sectionHead(
              latest.manga
                  ? 'لأنك قرأت ${latest.title}'
                  : 'لأنك شاهدت ${latest.title}',
              icon: 'sparkles',
            ),
            _mediaRow(because),
          ],
          _categoryHead(
            const HomeCategoryArgs(
              title: 'الأكثر شعبية',
              icon: 'trending-up',
              subtitle: 'أنمي',
              sort: 'POPULARITY_DESC',
            ),
          ),
          _mediaRow(explore),
          // «الكل» really is everything: manga and manhwa rows
          // follow the anime ones. «أنمي» stops above.
          if (_chip == 0) ...[
            _categoryHead(
              const HomeCategoryArgs(
                title: 'رائج الآن',
                icon: 'flame',
                subtitle: 'مانغا',
                sort: 'POPULARITY_DESC',
                type: 'MANGA',
              ),
            ),
            _feedRow(mangaFeed),
            _categoryHead(
              const HomeCategoryArgs(
                title: 'رائج الآن',
                icon: 'flame',
                subtitle: 'مانهوا',
                sort: 'POPULARITY_DESC',
                type: 'MANGA',
                country: 'KR',
              ),
            ),
            _feedRow(manhwaFeed),
          ],
        ];
    }
  }

  Widget _mediaRow(List<Media> items) {
    if (items.isEmpty) {
      if (catalog.value.status == LoadStatus.error) {
        return StatePanel.error(onRetry: loadCatalog);
      }
      return _rowLoading();
    }
    return SizedBox(
      height: 218,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 13),
        itemBuilder: (_, i) => PosterCard(
          media: items[i],
          width: 118,
          onTap: widget.onOpenDetails == null
              ? null
              : () => widget.onOpenDetails!(DetailsArgs.fromMedia(items[i])),
        ),
      ),
    );
  }

  Widget _feedRow(Feed feed) {
    return ValueListenableBuilder<List<Media>>(
      valueListenable: feed.items,
      builder: (_, items, _) {
        if (items.isNotEmpty) return _mediaRow(items);
        return ValueListenableBuilder<bool>(
          valueListenable: feed.failed,
          builder: (_, failed, _) => failed
              ? StatePanel.error(onRetry: () => unawaited(feed.more()))
              : _rowLoading(),
        );
      },
    );
  }

  Widget _browseRow(String key, Future<List<Media>> Function() fetch) {
    if (!_browse.containsKey(key)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadBrowse(key, fetch);
      });
      return _rowLoading();
    }
    if (_browseFailed.contains(key)) {
      return StatePanel.error(onRetry: () => _loadBrowse(key, fetch));
    }
    final items = _browse[key];
    if (items == null) return _rowLoading();
    if (items.isEmpty) {
      return const StatePanel(
        icon: 'search-x',
        title: 'لا أعمال هنا بعد',
        body: 'المصدر ما رجّع شيء لهذا التصنيف توا.',
      );
    }
    return _mediaRow(items);
  }

  /// A poster row still loading: the sakura in the row's own height,
  /// so nothing moves when the posters land.
  Widget _rowLoading() =>
      const SakuraLoading(size: 64, minHeight: 218, petalCount: 14);

  /// أحدث الحلقات: the airing schedule, newest first. Tap opens that
  /// episode directly in the player (user 2026-12-15) — unlike every
  /// other card, which opens details.
  Widget _airedRow() {
    return ValueListenableBuilder<List<AiredEpisode>>(
      valueListenable: airedFeed.items,
      builder: (_, items, _) {
        if (items.isEmpty) {
          return ValueListenableBuilder<bool>(
            valueListenable: airedFeed.failed,
            builder: (_, failed, _) => failed
                ? StatePanel.error(onRetry: () => unawaited(airedFeed.more()))
                : _rowLoading(),
          );
        }
        return _airedCardsRow(items.take(_airedFirstPage).toList());
      },
    );
  }

  /// One horizontal row of aired-episode cards, the أحدث الحلقات
  /// design. The mid-page row and every endless row below use it.
  Widget _airedCardsRow(List<AiredEpisode> items) {
    return SizedBox(
      height: 234,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 13),
        itemBuilder: (_, i) {
          final aired = items[i];
          return SizedBox(
            width: 110,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PosterCard(
                  media: aired.media,
                  onTap: widget.onOpenPlayer == null
                      ? null
                      : () => widget.onOpenPlayer!(
                          PlayerArgs(
                            mediaId: aired.media.id,
                            title: aired.media.name,
                            episode: aired.episode,
                            cover: aired.media.cover,
                            altTitles: aired.media.altTitles,
                          ),
                        ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 2),
                  child: Text(
                    'الحلقة ${aired.episode} · ${relativeTimeAr(aired.at)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s11_5,
                      fontWeight: FontWeight.w700,
                      color: AnivioColour.accent2,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The endless tail of Home: latest episodes keep coming as
  /// horizontal rows stacked vertically, one row per airing day,
  /// older and older as the user scrolls. Real AniList airing data
  /// only — pages append through [airedFeed], deduped by
  /// work+episode, and the tail stops only when the source is
  /// truly exhausted. A failed page shows a retry row instead of
  /// silently ending the page.
  ///
  /// Lazy: one builder item per day row, so a long scroll session
  /// no longer builds (or rebuilds) every older day at once. The
  /// day grouping itself is cached against the feed list identity
  /// (the feed replaces its list on append, never mutates it), and
  /// this screen already rebuilds on airedFeed changes, so no
  /// extra listener is needed here.
  List<AiredEpisode>? _airedDaysSource;
  List<MapEntry<DateTime, List<AiredEpisode>>> _airedDays = const [];
  bool _airedHasRest = false;

  List<Widget> _endlessAired() {
    final items = airedFeed.items.value;
    if (!identical(_airedDaysSource, items)) {
      _airedDaysSource = items;
      final rest = items.skip(_airedFirstPage).toList();
      _airedHasRest = rest.isNotEmpty;
      final days = <DateTime, List<AiredEpisode>>{};
      for (final aired in rest) {
        final day = DateTime(aired.at.year, aired.at.month, aired.at.day);
        days.putIfAbsent(day, () => []).add(aired);
      }
      _airedDays = days.entries.toList();
    }
    final days = _airedDays;
    return [
      if (_airedHasRest)
        _padTail(
          SliverToBoxAdapter(
            child: _sectionHead('حلقات أقدم', icon: 'clapperboard'),
          ),
        ),
      _padTail(
        SliverList.builder(
          itemCount: days.length,
          itemBuilder: (_, i) {
            final entry = days[i];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 18, bottom: 10),
                  child: Text(
                    _dayLabel(entry.key),
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s15,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.ink,
                    ),
                  ),
                ),
                _airedCardsRow(entry.value),
              ],
            );
          },
        ),
      ),
      _padTail(
        SliverToBoxAdapter(child: _endlessFooter(hasRows: _airedHasRest)),
      ),
    ];
  }

  String _dayLabel(DateTime day) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) return 'اليوم';
    if (diff == 1) return 'أمس';
    if (diff < 7) return 'قبل $diff أيام';
    return '${day.year}-${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
  }

  /// Loading / retry / truly-ended row under the endless rows.
  Widget _endlessFooter({required bool hasRows}) {
    return ValueListenableBuilder<bool>(
      valueListenable: airedFeed.busy,
      builder: (_, busy, _) => ValueListenableBuilder<bool>(
        valueListenable: airedFeed.failed,
        builder: (_, failed, _) => ValueListenableBuilder<bool>(
          valueListenable: airedFeed.ended,
          builder: (_, ended, _) {
            if (failed && airedFeed.items.value.isNotEmpty) {
              return Padding(
                padding: const EdgeInsets.only(top: 24),
                child: StatePanel.error(
                  onRetry: () => unawaited(airedFeed.more()),
                ),
              );
            }
            if (busy && airedFeed.items.value.length >= _airedFirstPage) {
              return Padding(
                padding: const EdgeInsets.only(top: 24),
                child: const SakuraLoading(
                  size: 56,
                  minHeight: 218,
                  label: 'جارٍ تحميل حلقات أقدم…',
                ),
              );
            }
            if (ended && hasRows) {
              return Padding(
                padding: EdgeInsets.only(top: 24),
                child: Text(
                  'وصلت لآخر الحلقات المتاحة',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s13_5,
                    fontWeight: FontWeight.w700,
                    color: AnivioColour.muted,
                  ),
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }

  /// The endless catalog tail under a manga/manhwa/movie chip:
  /// poster rows in the approved row design, then loading / retry /
  /// truly-ended footer. Pages append as the user scrolls.
  ///
  /// Lazy: one builder item per 12-poster row, sliced only when
  /// that row is actually built — accumulated pages no longer
  /// rebuild every row (and every poster in them) on each append.
  List<Widget> _endlessTail(int chip, String title) {
    final items = _tailItems[chip] ?? const <Media>[];
    final rowCount = (items.length + 11) ~/ 12;
    return [
      if (items.isNotEmpty)
        _padTail(
          SliverToBoxAdapter(child: _sectionHead(title, icon: 'clapperboard')),
        ),
      _padTail(
        SliverList.builder(
          itemCount: rowCount,
          itemBuilder: (_, i) {
            final start = i * 12;
            final row = items.sublist(
              start,
              math.min(start + 12, items.length),
            );
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_mediaRow(row), const SizedBox(height: 6)],
            );
          },
        ),
      ),
      if (_tailFailed.contains(chip))
        _padTail(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: StatePanel.error(onRetry: () => _retryTail(chip)),
            ),
          ),
        )
      else if (_tailBusy.contains(chip))
        _padTail(
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 24),
              child: SakuraLoading(
                size: 56,
                minHeight: 218,
                label: 'جارٍ تحميل المزيد…',
              ),
            ),
          ),
        )
      else if (_tailEnded.contains(chip) && items.isNotEmpty)
        _padTail(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 24),
              child: Text(
                'وصلت لآخر الأعمال المتاحة',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s13_5,
                  fontWeight: FontWeight.w700,
                  color: AnivioColour.muted,
                ),
              ),
            ),
          ),
        ),
    ];
  }

  Widget _hintCard() {
    // No-cards: a plain section on the background, hairlines only.
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 17),
      decoration: BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: rdSurfaceBorder),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'لسا ما بديت شيء',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s16,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.ink,
                  ),
                ),
                const SizedBox(height: 13),
                GlassPillButton(
                  onTap: widget.onSearch,
                  title: 'اكتشف الأعمال',
                  prominent: true,
                  height: 48,
                  fontSize: 15,
                  fallback: AnivioPressable(
                    onTap: widget.onSearch,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      decoration: BoxDecoration(
                        color: AnivioColour.accent,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          'اكتشف الأعمال',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s15,
                            fontWeight: FontWeight.w900,
                            color: anivioTone(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          GlassCircleButton(
            key: const ValueKey('homeHintDismiss'),
            onTap: _dismissHint,
            symbol: 'xmark',
            label: 'إخفاء',
            size: 36,
            fallback: AnivioPressable(
              onTap: _dismissHint,
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: 36,
                height: 36,
                child: Center(
                  child: AnivioIcon('x', size: 17, color: AnivioColour.faint),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _continueEntry(ListEntry e, {bool last = false}) {
    if (e.manga) {
      final pos = _readPos[e.id];
      final chapter = pos?.chapterNumber;
      return _continueCard(
        last: last,
        poster: e.cover,
        title: e.title,
        line: chapter == null
            ? 'مانغا · في مكتبتك'
            : 'الفصل $chapter${e.totalUnits == null ? '' : ' من ${e.totalUnits}'}',
        progress: pos?.scrollFraction,
        icon: 'book-open',
        onTap: widget.onOpenReader == null
            ? null
            : () => widget.onOpenReader!(
                ReaderArgs(
                  mediaId: e.id,
                  title: e.title,
                  chapter: num.tryParse(chapter ?? '') ?? 1,
                  chapterId: pos?.chapterId,
                ),
              ),
      );
    }
    final ep = lastEpisode.value[e.id];
    return _continueCard(
      last: last,
      poster: e.cover,
      title: e.title,
      line: ep == null
          ? 'في مكتبتك'
          : 'الحلقة $ep${e.totalUnits == null ? '' : ' من ${e.totalUnits}'}',
      progress: (ep != null && e.totalUnits != null && e.totalUnits! > 0)
          ? (ep / e.totalUnits!).clamp(0.0, 1.0)
          : null,
      icon: 'play',
      onTap: widget.onOpenPlayer == null
          ? null
          : () => widget.onOpenPlayer!(
              PlayerArgs(mediaId: e.id, title: e.title, episode: ep ?? 1),
            ),
    );
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    final hello = hour < 5
        ? 'سهرة سعيدة'
        : hour < 12
        ? 'صباح الخير'
        : hour < 18
        ? 'نهارك سعيد'
        : 'مساء الخير';
    final name = _name;
    return name == null || name.isEmpty ? hello : '$hello، $name';
  }

  /// .app-head, unboxed (no-cards): Mia, the greeting and the icon
  /// buttons directly on the background. Name 18 w900, hi 13 muted.
  Widget _appHead() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            // Mia herself heads the home screen (replacing the logo);
            // tapping her opens her chat.
            MiaCharacter(
              size: 52,
              onTap: widget.onOpenAi,
              semanticLabel: '${assistantName.value}، مساعدة Anivio',
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _greeting,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13,
                      color: AnivioColour.muted,
                    ),
                  ),
                  const SizedBox(height: 4),
                  // Mia's greeting (decision §22.13): same header
                  // design, her line changes with time and the real
                  // continue-watching context; tapping opens Mia.
                  AnivioPressable(
                    key: const ValueKey('miaGreeting'),
                    onTap: widget.onOpenAi,
                    child: Text(
                      withAssistantName(miaGreetingLine()),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s18,
                        fontWeight: FontWeight.w900,
                        height: 1.35,
                        color: AnivioColour.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _iconBtn('search', onTap: widget.onSearch),
            const SizedBox(width: 12),
            _iconBtn(
              'bell',
              dot: _bellDot || _hasNewEpisodes,
              onTap: widget.onNotifications,
            ),
          ],
        ),
      ),
    );
  }

  /// .icon-btn: 44 circle on the same glass panel; .dot 8px accent with a 2px
  /// #050505 ring at top 10 / inset-inline-end 11. The icon is the reference's
  /// own Lucide path at 20px.
  Widget _iconBtn(String icon, {bool dot = false, VoidCallback? onTap}) {
    return AnivioPressable(
      // Native glass button owns the tap when it is mounted.
      onTap: nativeGlassActive ? null : onTap,
      semanticLabel: switch (icon) {
        'search' => 'البحث',
        'bell' => dot ? 'الإشعارات، عندك جديد' : 'الإشعارات',
        _ => icon,
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Genuine Apple glass circle button when Liquid Glass on.
          if (nativeGlassActive)
            SizedBox(
              width: 44,
              height: 44,
              child: NativeGlassButton(
                symbol: AnivioSfSymbols.names[icon],
                fontSize: 17,
                radius: 22,
                label: icon,
                onTap: onTap,
              ),
            )
          else
            AnivioSurface(
              spec: AnivioMaterial.panel,
              radius: const BorderRadius.all(
                Radius.circular(AnivioRadius.card),
              ),
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: AnivioIcon(icon, size: 20, color: AnivioColour.ink),
                ),
              ),
            ),
          if (dot)
            Positioned(
              top: 10,
              left: 11,
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: AnivioColour.accent,
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0x00000000), width: 2),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// .chips: wrap, gap 8, margin 16 0. A chip is the panel material with a
  /// min-height of 38; .chip.on is the crimson glass at saturate(1.65)
  /// brightness(1.05). The resting label is #d9d4dc, not the muted token.
  Widget _chipsRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < _chips.length; i++)
            GlassChip(
              label: _chips[i],
              on: i == _chip,
              onTap: () {
                setState(() => _chip = i);
                _ensureFeeds();
                if (i >= 2) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _chip == i) {
                      unawaited(_loadMoreTail(i));
                    }
                  });
                }
              },
            ),
        ],
      ),
    );
  }

  /// .hero: aspect 4/4.6, poster cover with the 180deg shade over it.
  /// No-cards: the meta sits directly on that shade — no panel box.
  Widget _hero(Media media, {String badge = 'الأعلى تقييمًا'}) {
    return AnivioPressable(
      onTap: widget.onOpenDetails == null
          ? null
          : () => widget.onOpenDetails!(DetailsArgs.fromMedia(media)),
      behavior: HitTestBehavior.opaque,
      child: AspectRatio(
        aspectRatio: 4 / 4.6,
        child: AnivioSurface(
          spec: AnivioMaterial.frame,
          radius: BorderRadius.circular(AnivioRadius.card),
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Fill the tall hero frame with the portrait poster
              // (banner contained left a top strip + blurred empty
              // middle, IPA #41 Black Clover). Poster cover-fill
              // shows the full composition filling the frame;
              // banner only when no poster exists.
              HeroArtwork(
                // Full-width hero: extraLarge (~460px), never the
                // ~230px large cover stretched across the screen
                // (Hamza: poster quality low).
                banner: (media.coverExtraLarge?.isNotEmpty ?? false)
                    ? media.coverExtraLarge
                    : media.cover.isNotEmpty
                    ? media.cover
                    : media.banner,
                cover: media.coverExtraLarge ?? media.cover,
                fill: true,
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [anivioTone(0x0D050505), anivioTone(0xF0050505)],
                    stops: [0.40, 0.88],
                  ),
                ),
              ),
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // .badge: crimson glass, 12 w900 white, padding 5/11, radius
                      // 999, with the reference's star at 11px and a 6px gap.
                      AnivioSurface(
                        spec: AnivioMaterial.badge,
                        radius: const BorderRadius.all(Radius.circular(999)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            SizedBox(
                              width: 9,
                              height: 8.2,
                              child: CustomPaint(
                                painter: _StarPainter(anivioTone(0xFFFFFFFF)),
                              ),
                            ),
                            SizedBox(width: 6),
                            Text(
                              badge,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: AnivioType.s12,
                                fontWeight: FontWeight.w900,
                                color: anivioTone(0xFFFFFFFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 7),
                      Text(
                        media.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontFamily: AnivioType.latinFace,
                          // Long titles step down so the sheet stays
                          // compact and the artwork/face stays visible.
                          fontSize: media.name.length > 42
                              ? AnivioType.s20
                              : media.name.length > 28
                              ? AnivioType.s23
                              : AnivioType.s26,
                          fontWeight: FontWeight.w900,
                          height: 1.15,
                          // On the hero shade over the poster:
                          // white in both appearances.
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        [
                          if (media.year != null) '${media.year}',
                          for (final g in media.genres.take(2)) genreAr(g),
                          if (media.meta.isNotEmpty) '★ ${media.meta}',
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s12_5,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          color: Color(0xFFD6D2D8),
                        ),
                      ),
                      const SizedBox(height: 11),
                      Row(
                        children: [
                          Expanded(child: _heroPrimary(media)),
                          const SizedBox(width: 10),
                          _heroGlass(media),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// .btn.primary inside the hero: accent, white, radius 15, min-height 50.
  /// Plays the hero work (resuming the last episode when there is one).
  Widget _heroPrimary(Media media) {
    // A manga/manhwa hero reads, never plays (the الكل/مانغا/مانهوا
    // hero pools carry comics now): resume the saved chapter when
    // there is one, else chapter 1.
    if (media.manga) {
      final pos = media.id == null ? null : _readPos[media.id];
      final tap = widget.onOpenReader == null
          ? null
          : () => widget.onOpenReader!(
              ReaderArgs(
                mediaId: media.id,
                title: media.name,
                chapter: num.tryParse(pos?.chapterNumber ?? '') ?? 1,
                chapterId: pos?.chapterId,
                cover: media.cover,
              ),
            );
      return GlassPillButton(
        onTap: tap,
        title: 'اقرأ الآن',
        symbol: 'book.fill',
        prominent: true,
        height: 44,
        fontSize: 14.5,
        fallback: AnivioPressable(
          onTap: tap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              color: AnivioColour.accent,
              borderRadius: BorderRadius.circular(15),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnivioIcon(
                  'book-open',
                  size: 18,
                  color: anivioTone(0xFFFFFFFF),
                  filled: true,
                ),
                const SizedBox(width: 8),
                Text(
                  'اقرأ الآن',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s14_5,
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
    final tap = widget.onOpenPlayer == null
        ? null
        : () => widget.onOpenPlayer!(
            PlayerArgs(
              mediaId: media.id,
              title: media.name,
              episode:
                  (media.id == null ? null : lastEpisode.value[media.id]) ?? 1,
            ),
          );
    return GlassPillButton(
      onTap: tap,
      title: 'شاهد الآن',
      symbol: 'play.fill',
      prominent: true,
      height: 44,
      fontSize: 14.5,
      fallback: AnivioPressable(
        onTap: tap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: AnivioColour.accent,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnivioIcon(
                'play',
                size: 18,
                color: anivioTone(0xFFFFFFFF),
                filled: true,
              ),
              const SizedBox(width: 8),
              Text(
                'شاهد الآن',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s14_5,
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

  /// .btn.glass: rgba(255,255,255,.13), blur 10, white, 1px rgba(255,255,255,.16).
  Widget _heroGlass(Media media) {
    final inList = media.id != null && myList.of(media.id) != null;
    final tap = media.id == null
        ? null
        : () {
            if (inList) {
              myList.remove(media.id!);
            } else {
              myList.set(
                ListEntry(
                  id: media.id!,
                  manga: media.manga,
                  manhwa: media.medium == 'manhwa',
                  title: media.name,
                  cover: media.cover,
                  status: 'planned',
                  genres: media.genres,
                  totalUnits: media.manga ? media.chapters : media.episodes,
                ),
              );
            }
          };
    return GlassPillButton(
      onTap: tap,
      title: inList ? 'في مكتبتي' : 'مكتبتي',
      symbol: inList ? 'checkmark' : 'plus',
      selected: inList,
      height: 44,
      fontSize: 14.5,
      fallback: AnivioPressable(
        onTap: tap,
        behavior: HitTestBehavior.opaque,
        child: NativeGlassBackground(
          radius: 15,
          interactive: true,
          fallback: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: anivioTone(0x21FFFFFF),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: anivioTone(0x29FFFFFF), width: 1),
                ),
                child: Text(
                  inList ? 'في مكتبتي ✓' : '+ مكتبتي',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s14_5,
                    fontWeight: FontWeight.w900,
                    color: anivioTone(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: anivioTone(0x29FFFFFF), width: 1),
            ),
            child: Text(
              inList ? 'في مكتبتي ✓' : '+ مكتبتي',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s14_5,
                fontWeight: FontWeight.w900,
                color: anivioTone(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// .sec-head: margin 24 0 14; h3 19 w900 with a plain 18px accent2
  /// icon (no-cards: no glass circle); the trailing control keeps its
  /// glass button shape (radius 999, padding 7/15, accent2 13.5 w800).
  Widget _sectionHead(
    String title, {
    String? icon,
    String? trailing,
    VoidCallback? onTrailing,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            SizedBox(
              width: 34,
              height: 34,
              child: Center(
                child: AnivioIcon(icon, size: 18, color: AnivioColour.accent2),
              ),
            ),
            const SizedBox(width: 9),
          ],
          Text(
            title,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s19,
              fontWeight: FontWeight.w900,
              color: AnivioColour.ink,
            ),
          ),
          const Spacer(),
          if (trailing != null)
            // Apple's glass pill when Liquid Glass is on (Hamza
            // 2026-12-27: «الكل»/«المزيد» were drawn, not glass);
            // the drawn sec-head pill stays as fallback. المزيد
            // opens the section's category page; الكل opens the
            // library. Neither lands on Search any more.
            GlassPillButton(
              onTap: onTrailing,
              title: trailing,
              height: 34,
              fontSize: 13.5,
              width: 36 + trailing.length * 8.5,
              fallback: AnivioPressable(
                onTap: onTrailing,
                behavior: HitTestBehavior.opaque,
                child: AnivioSurface(
                  spec: AnivioMaterial.secHead,
                  radius: const BorderRadius.all(Radius.circular(999)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 7,
                  ),
                  child: Text(
                    trailing,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13_5,
                      fontWeight: FontWeight.w800,
                      color: AnivioColour.accent2,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// Continue row, unboxed (no-cards): gap 14 on the background with a
  /// hairline separator under it (none under the last row); poster
  /// 58x87 radius 12; h4 15.5 w900; p muted 13; .progress 5px #2a2a31
  /// with an accent fill; .play-fab 46 circle accent.
  Widget _continueCard({
    bool last = false,
    required String poster,
    required String title,
    required String line,
    required double? progress,
    required String icon,
    VoidCallback? onTap,
  }) {
    return AnivioPressable(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: last
            ? null
            : BoxDecoration(
                border: Border(bottom: BorderSide(color: rdSurfaceBorder)),
              ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 58,
                height: 87,
                child: CoverImage(poster, decodeWidth: 160),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s15_5,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    line,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13,
                      color: AnivioColour.muted,
                    ),
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 9),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: SizedBox(
                        height: 5,
                        child: LayoutBuilder(
                          builder: (context, box) => Stack(
                            children: [
                              // #2a2a31 track, from the reference CSS.
                              Positioned.fill(
                                child: ColoredBox(
                                  color: anivioTone(0xFF2A2A31),
                                ),
                              ),
                              Positioned(
                                top: 0,
                                bottom: 0,
                                right: 0,
                                width: box.maxWidth * progress,
                                child: AnivioReveal(
                                  fade: false,
                                  from: Offset.zero,
                                  duration: const Duration(milliseconds: 1100),
                                  builder: (context, t) => Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: FractionallySizedBox(
                                      widthFactor: t.clamp(0.0, 1.0),
                                      child: const ColoredBox(
                                        color: AnivioColour.accent,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 14),
            // Crimson prominent Apple glass circle when Liquid
            // Glass is on; solid drawn circle is the fallback.
            GlassCircleButton(
              onTap: onTap,
              symbol: AnivioSfSymbols.names[icon] ?? icon,
              label: icon == 'play' ? 'تشغيل' : 'قراءة',
              size: 46,
              prominent: true,
              fallback: Container(
                width: 46,
                height: 46,
                decoration: const BoxDecoration(
                  color: AnivioColour.accent,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: AnivioIcon(
                    icon,
                    size: 19,
                    color: anivioTone(0xFFFFFFFF),
                    filled: true,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The badge's star. The reference writes the literal U+2605 and lets the
/// browser's fallback font draw it; Thmanyah Sans has no such glyph, so the same
/// five-point star is drawn. Sized and proportioned from the reference's own
/// render: about 8.7 x 7.7 logical pixels with the fatter arms of the glyph
/// rather than a thin geometric star.
class _StarPainter extends CustomPainter {
  const _StarPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final rx = size.width / 2;
    final ry = size.height / 2;
    // The glyph's inner radius, as a fraction of the outer: fatter than the
    // 0.42 a generic star uses.
    const inner = 0.47;
    final path = Path();
    for (var i = 0; i < 10; i++) {
      final f = i.isEven ? 1.0 : inner;
      // Start at the top point and step 36 degrees per vertex.
      final a = -math.pi / 2 + i * math.pi / 5;
      final p = Offset(
        c.dx + rx * f * math.cos(a),
        c.dy + ry * f * math.sin(a),
      );
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.color != color;
}
