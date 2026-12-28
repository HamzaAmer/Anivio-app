import 'import/import_job.dart';
import 'downloads/real_download_engine.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';
import 'arabic_source.dart';
import 'history_store.dart';
import 'my_list.dart';
import 'bug_report.dart';
import 'prefs.dart';

import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'api/api_client.dart';
import 'auth_gateway.dart';
import 'api/backend_client.dart';
import 'continuation.dart';
import 'models.dart';
import 'repositories/catalog_repository.dart';
import 'repositories/manga_repository.dart';
import 'mia_repository.dart';
import 'reading_progress.dart';
import 'rewards.dart' show rewardsState;
import 'skip_intro.dart';
import 'repositories/admin_repository.dart';
import 'repositories/comments_repository.dart';
import 'repositories/community_repository.dart';
import 'repositories/news_repository.dart';
import 'repositories/profile_repository.dart';
import 'repositories/rooms_repository.dart';
import 'supabase/supabase_client.dart';
import 'supabase/sync_repository.dart';
import 'repositories/user_repository.dart';
import 'sources/anilist_source.dart';
import 'sources/backend_chapter_source.dart';
import 'sources/chapter_source.dart';
import 'sources/mangadex_source.dart';
import 'sources/mangainfo_source.dart';
import 'subtitle_addons/subtitle_addons.dart';

export 'models.dart';

part 'state/catalog_state.dart';
part 'state/mia_state.dart';
part 'state/auth_state.dart';
part 'state/library_state.dart';
part 'state/account_session.dart';

/// Run with --dart-define=USE_MOCK=true to use the mock catalog.
const useMock = bool.fromEnvironment('USE_MOCK');

final _api = ApiClient();

/// The own backend (animemanga-backend). Empty URL = not configured, and the
/// app keeps its direct sources. Set it with
/// --dart-define=ANIVIO_BACKEND_URL=https://your-backend.example.com
/// or edit [BackendClient.defaultBaseUrl].
final backendClient = BackendClient(_api);

/// Real OP timestamps (AniSkip via the AniList MAL id) for the
/// player's skip-intro. Direct from the app; no backend involved.
final skipIntroSource = AniSkipIntroSource(_api);

/// User-installed subtitle addons (Stremio protocol, subtitles only).
/// Arabic files are shown; English only feeds the optional
/// auto-translate through the backend. See subtitle_addons/.
final subtitleAddonEngine = SubtitleAddonEngine(
  client: SubtitleAddonClient(),
  store: SubtitleAddonStore.sharedPreferences(),
  translator: BackendCueTranslator(backendClient),
);

final CatalogRepository catalogRepo = useMock
    ? MockCatalogRepository()
    : LiveCatalogRepository(_api);
final MangaRepository mangaRepo = MangaRepository(
  backendClient.isConfigured
      ? BackendChapterSource(backendClient)
      : MangaDexChapterSource(MangaDexSource(_api)),
  // Direct MangaDex as fallback: the backend search only returns each
  // manga's primary title, so titles the backend cannot match (alt-title
  // names like "Solo Leveling") are looked up directly instead. See
  // MangaRepository: it also retries a failed backend fetch here.
  fallback: backendClient.isConfigured
      ? MangaDexChapterSource(MangaDexSource(_api))
      : null,
);

/// Anime → manga continuation lookup (AniList relations + Mangainfo).
/// App-side only; the backend is not involved.
/// The shared AniList source. The season tab reads its season/upcoming
/// lists through this (tests inject a fake [SeasonSource] instead).
final AniListSource anilistSource = AniListSource(_api);

/// Fetched AniList genres (GenreCollection), cached on device.
/// Starts from the last cached list (or the built-in fallback) and
/// refreshes from AniList at launch; chips in Season/Search/Home
/// listen to this, so a new AniList genre appears without an update.
final ValueNotifier<List<String>> genreNames = ValueNotifier(const [
  'Action',
  'Adventure',
  'Comedy',
  'Drama',
  'Ecchi',
  'Fantasy',
  'Horror',
  'Mahou Shoujo',
  'Mecha',
  'Music',
  'Mystery',
  'Psychological',
  'Romance',
  'Sci-Fi',
  'Slice of Life',
  'Sports',
  'Supernatural',
  'Thriller',
]);

final ContinuationService continuationService = ContinuationService(
  anilistSource,
  MangainfoSource(_api),
  null,
  anilistSource,
);

/// Notice about the sign-in state, shown in the account area: 'restored'
/// when a saved session was restored at launch, 'refreshSignedOut' when a
/// rejected refresh token signed the user out. Null when there is nothing to
/// say. Cleared when the user signs in again or dismisses it.
final authNotice = ValueNotifier<String?>(null);

final SupabaseClient supabase = SupabaseClient()
  ..onRefreshRejected = () => authNotice.value = 'refreshSignedOut';

/// The auth operations the new shell's screens call. Tests inject a fake
/// gateway into the screens instead of this one.
final AuthGateway authGateway = SupabaseAuthGateway(supabase);

/// Mia, wired to the own backend. Identity is the Supabase session JWT
/// (never a client-sent user_id); signed out she runs in guest mode.
final MiaRepository miaRepo = MiaRepository(
  backendClient,
  tokenProvider: () => authGateway.accessToken(),
  signedIn: () => authGateway.signedIn,
  progressProvider: miaProgressSnapshot,
);

/// Mia's home greeting: warm, context-aware and different every
/// entry (Hamza: she must feel alive, never the same line twice in
/// a row). Candidates come only from real context — continue
/// watching/reading with varied phrasing, planned works, library
/// size, time of day, weekday/season, return after absence, daily
/// streak — plus playful lines. No spoilers: titles and the resume
/// episode only, never story content. The pick is stable for the
/// process (rebuilds don't shuffle it) and persisted, so the next
/// entry never repeats the last line.
String? _miaGreetingPick;
String? _miaGreetingLastShown;
DateTime? _miaLastSeen;
int _miaStreak = 0;
bool _miaGreetingLoaded = false;

final SyncRepository syncRepo = SyncRepository(supabase);
final CommunityRepository communityRepo = CommunityRepository(supabase);
final CommentsRepository commentsRepo = CommentsRepository(supabase);
final RoomsRepository roomsRepo = RoomsRepository(supabase);

/// Owner-admin moderation (0022): server decides, UI only shows.
final AdminRepository adminRepo = AdminRepository(supabase);

/// Arabic-subtitled episode/chapter lists from the own backend.
final ArabicSource arabicSource = BackendArabicSource(backendClient, mangaRepo);
final NewsRepository newsRepo = NewsRepository(_api);
final ProfileRepository profileRepo = ProfileRepository(supabase);
final profiles = ValueNotifier<List<AppProfile>>(const []);

/// The profile whose library and progress are shown. Null until one is picked.
final activeProfileId = ValueNotifier<String?>(null);
bool profilesLoadFailed = false;

final LiveUserRepository _liveUser = LiveUserRepository(syncRepo);
final UserRepository userRepo = useMock ? MockUserRepository() : _liveUser;

/// Bumped after the per-user lists on Home were refreshed.
final userTick = ValueNotifier<int>(0);

/// Resume pointer per title id: the episode to continue from (the
/// half-watched episode, or the next one after a completed episode).
/// Kept on this device so resume works signed out too. Loaded once
/// at startup (see [loadLastEpisodes]) and kept in sync by
/// [recordProgress]. Never use this as watched evidence — that is
/// historyStore's watched set (see progress_marking.dart).
final lastEpisode = ValueNotifier<Map<int, int>>(const {});
bool _lastEpLoaded = false;

/// Time of the last successful signed-in user-data refresh, for the Library
/// sync chip. Null when never synced in this session.
final lastSyncAt = ValueNotifier<DateTime?>(null);

final catalog = ValueNotifier<CatalogState>(
  const CatalogState(LoadStatus.loading),
);

final airedFeed = EpisodeFeed();
final trendingFeed = Feed('TRENDING_DESC', per: 10);
final popularFeed = Feed('POPULARITY_DESC');
final topRatedFeed = Feed('SCORE_DESC');
final animeFeed = Feed('TRENDING_DESC');
final mangaFeed = Feed('POPULARITY_DESC', type: 'MANGA');
final manhwaFeed = Feed('POPULARITY_DESC', type: 'MANGA', country: 'KR');
final exploreFeeds = [popularFeed, animeFeed, mangaFeed, manhwaFeed];

Future<void>? _catalogLoadInFlight;

/// Which full page is open over the shell: settings, news, account.
final openPage = ValueNotifier<String?>(null);

/// Bumped when remote data replaces the previous state.
final dataTick = ValueNotifier<int>(0);

/// Bumped whenever notification read/delete state changes, so
/// every bell dot (home, community) re-reads instead of keeping
/// a stale unread light.
final notificationsTick = ValueNotifier<int>(0);

/// Tab re-tap: shell bumps this with the tab index; that tab's
/// screen scrolls back to the top.
final ValueNotifier<({int tab, int epoch})> tabRetapTick =
    ValueNotifier<({int tab, int epoch})>((tab: -1, epoch: 0));

/// Request the shell to switch bottom tab (null when idle).
final goTab = ValueNotifier<int?>(null);

/// Theme choice: dark, light or follow the device ("Auto").
final themeModeN = ValueNotifier<ThemeMode>(ThemeMode.dark);

/// Set when a passwordless (Google) account must re-authenticate
/// before delete_account_now accepts it (migration 0014: session
/// younger than ten minutes). The OAuth return in main completes
/// the deletion the user already confirmed with «حذف» + Hold.
const pendingDeleteKey = 'pending_delete_after_reauth_v1';
