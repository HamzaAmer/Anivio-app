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

Future<void> loadGenres() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getStringList('anilist_genres_v1');
    if (cached != null && cached.isNotEmpty) genreNames.value = cached;
  } catch (_) {}
  try {
    final fetched = await anilistSource.genreCollection();
    if (fetched.isNotEmpty) {
      genreNames.value = fetched;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('anilist_genres_v1', fetched);
    }
  } catch (_) {
    // Fetch failed: cached/fallback list stays — chips still work.
  }
}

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

/// Transitional progress snapshot for Mia's spoiler cap (backend
/// contract, max miaProgressSnapshotLimit works) until the backend
/// reads library/progress server-side from Supabase. Works with
/// real progress first (current, then completed), planned last —
/// the slots go to
/// the works a spoiler cap can actually bind. The repository
/// additionally moves the discussed work to the front, so it is
/// never the one cut. Library membership never implies watched:
/// a planned work carries no completed position. Manhwa reports
/// its real medium from the entry's country data.
Future<List<MiaProgress>> miaProgressSnapshot() async {
  final entries = [...myList.entries];
  int rank(ListEntry e) => switch (e.status) {
    'watching' || 'reading' => 0,
    'completed' => 1,
    'onhold' => 2,
    'planned' => 3,
    _ => 4,
  };
  entries.sort((a, b) => rank(a).compareTo(rank(b)));
  final out = <MiaProgress>[];
  // Mia's backend resolves works by AniList id; synthetic/Jikan
  // negative ids are never sent (and never waste a snapshot slot).
  for (final e
      in entries.where((e) => e.id > 0).take(miaProgressSnapshotLimit)) {
    if (!e.manga) {
      final top = historyStore.highestWatched(e.id);
      out.add(
        MiaProgress(
          workId: '${e.id}',
          medium: 'anime',
          // Only episodes actually completed (threshold/eye/import)
          // cap spoilers; the resume pointer never does.
          lastCompleted: top > 0 ? top : null,
          lastStarted: lastEpisode.value[e.id],
          inLibrary: true,
        ),
      );
    } else {
      final pos = await readingProgress.load(e.id);
      final chapter = pos == null ? null : num.tryParse(pos.chapterNumber);
      // Exact completed-chapter set first. The scroll heuristic
      // (decision §22.5) is only a legacy fallback for titles read
      // before chapters were marked on completion.
      final read = historyStore.highestRead(e.id);
      out.add(
        MiaProgress(
          workId: '${e.id}',
          medium: e.medium,
          lastCompleted:
              read ??
              (chapter == null
                  ? null
                  : (pos!.scrollFraction >= 0.95 ? chapter : chapter - 1)),
          lastStarted: chapter,
          inLibrary: true,
        ),
      );
    }
  }
  return out;
}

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

Future<void> _loadMiaGreetingState() async {
  if (_miaGreetingLoaded) return;
  _miaGreetingLoaded = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    _miaGreetingLastShown = prefs.getString('mia_greeting_last');
    final seen = prefs.getInt('mia_greeting_seen_ms');
    _miaLastSeen = seen == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(seen);
    _miaStreak = prefs.getInt('mia_greeting_streak') ?? 0;
  } catch (_) {}
  // A pick made before the store loaded may repeat the last line;
  // drop it so the next build re-picks with full context.
  _miaGreetingPick = null;
}

/// A work title inside an Arabic greeting sentence: bidi-isolated
/// (FSI…PDI) so an English title with numbers/punctuation cannot
/// reorder the Arabic around it, and truncated on its own — the
/// header line ellipsizes as one line, and a long title used to
/// eat the sentence's tail («…تستنى فيك») instead of itself.
String _miaGreetingTitle(String title) {
  final t = title.trim();
  final runes = t.runes.toList();
  final short = runes.length > 30
      ? '${String.fromCharCodes(runes.take(29)).trimRight()}…'
      : t;
  return '\u2066$short\u2069';
}

List<String> _miaGreetingCandidates(DateTime now) {
  final hour = now.hour;
  final out = <String>[];
  final watching = [
    for (final e in myList.entries)
      if (e.status == 'watching' && !e.manga) e,
  ];
  final reading = [
    for (final e in myList.entries)
      if (e.status == 'reading' && e.manga) e,
  ];
  for (final e in watching.take(3)) {
    final ep = lastEpisode.value[e.id];
    if (ep != null && ep > 0) {
      out.addAll([
        'كمّل ${_miaGreetingTitle(e.title)} من الحلقة $ep؟',
        'الحلقة $ep من ${_miaGreetingTitle(e.title)} تستنى فيك 🌸',
        'وين وصلنا في ${_miaGreetingTitle(e.title)}؟ الحلقة $ep',
        'جاهز للحلقة $ep من ${_miaGreetingTitle(e.title)}؟',
      ]);
    } else {
      out.add('شن رأيك نكمّلوا ${_miaGreetingTitle(e.title)}؟');
    }
  }
  for (final e in reading.take(3)) {
    out.addAll([
      'كمّل قراءة ${_miaGreetingTitle(e.title)}؟',
      '${_miaGreetingTitle(e.title)} يناديك، نكمّلوا القراءة؟',
      'وقفت في ${_miaGreetingTitle(e.title)}… نرجعولها؟',
      'فصل جديد من ${_miaGreetingTitle(e.title)} قبل النوم؟',
    ]);
  }
  final planned = [
    for (final e in myList.entries)
      if (e.status == 'planned') e,
  ];
  if (planned.isNotEmpty) {
    out.add(
      'عندك ${_miaGreetingTitle(planned.first.title)} في الانتظار، نبدوه؟',
    );
    out.add('قائمتك فيها كنوز، نختاروا واحد؟');
  }
  final total = myList.entries.length;
  if (total >= 10) out.add('مكتبتك فيها $total عمل، ذوقك يعجبني 🌸');
  if (total >= 50) out.add('$total عمل في مكتبتك! أنت أسطورة');
  // Return after absence / streak, from the persisted last visit.
  final last = _miaLastSeen;
  if (last != null) {
    final days = now.difference(last).inDays;
    if (days >= 7) {
      out.addAll(['وحشتني! وين كنت هالأيام؟ 🌸', 'رجعت أخيراً! شن بنشاهدوا؟']);
    } else if (days >= 2) {
      out.addAll(['أهلاً برجعتك 🌸', 'غيبت عليّا، كمّلنا من وين وقفنا؟']);
    }
  }
  if (_miaStreak >= 3) out.add('$_miaStreak أيام ورا بعض، استمر يا بطل 🌸');
  // بتلات ساكورا: Mia guides quests/streak (preview placement map).
  final rewards = rewardsState.value;
  if (rewards != null) {
    if (rewards.questsLeft > 0) {
      out.add('باقيلك مهام اليوم، وبعدها بتلاتك تقرّبك من إطار جديد.');
      out.add(
          'باقيلك ${rewards.questsLeft} من مهام اليوم، وبتلاتك ${rewards.balance} 🌸');
    } else {
      out.add('كملت مهامك اليوم، فخورة بيك 🌸');
    }
    if (rewards.streakDays >= 2) {
      out.add('سلسلتك وصلت ${rewards.streakDays} أيام 🔥 نكملوا اليوم؟');
    }
  }
  if (_miaStreak >= 7) out.add('أسبوع كامل مع بعضنا، نحب هالعادة');
  // Time of day.
  out.addAll(switch (hour) {
    >= 5 && < 12 => [
      'صباح الأنمي 🌸 شن بنشاهدوا؟',
      'قهوتك جاهزة؟ وحلقة معاها؟',
      'يوم جديد، عمل جديد؟',
    ],
    >= 12 && < 18 => [
      'عندك وقت لحلقة؟',
      'استراحة قصيرة مع فصل؟',
      'شن خطتك لليوم؟ عندي اقتراحات',
    ],
    >= 18 && < 23 => [
      'شن بنشاهدوا الليلة؟',
      'ليلة أنمي؟ أنا جاهزة 🌸',
      'حلقة قبل ما يخلص اليوم؟',
    ],
    _ => [
      'سهرة أنمي؟ أنا معاك 🌸',
      'ما جاكش النوم؟ عندي حلقة',
      'الليل للأنمي، صح؟',
    ],
  });
  // Weekday / season flavour.
  if (now.weekday == DateTime.friday) {
    out.addAll(['جمعة مباركة 🌸 شن بنشاهدوا؟', 'عطلة! ماراثون أنمي؟']);
  }
  if (now.weekday == DateTime.saturday) out.add('سبت هادي، فصل وحلقة؟');
  out.add(switch (now.month) {
    12 || 1 || 2 => 'برد برا، ودفا الأنمي جوا 🌸',
    6 || 7 || 8 => 'حر الصيف يبي حلقة باردة',
    _ => 'جو حلو لعمل جديد، صح؟',
  });
  // Playful, always in scope.
  out.addAll(const [
    'اسألني على أي عمل، بلا حرق وعد 🌸',
    'عندي ذوق، جرّب تسألني',
    'شن مزاجك اليوم؟ نلقولك عمل',
    'أنا ميا، رفيقتك في الأنمي 🌸',
    'تبي عمل يبكّيك ولا يضحّكك؟',
    'حاسّة إن اليوم يوم عمل عظيم',
  ]);
  return out;
}

String miaGreetingLine({DateTime? now}) {
  final at = now ?? DateTime.now();
  if (_miaGreetingPick != null && now == null) return _miaGreetingPick!;
  _loadMiaGreetingState();
  final candidates = _miaGreetingCandidates(at)
      .where((c) => c != _miaGreetingLastShown)
      .toList();
  // Rotate by day + entry count so consecutive entries walk the
  // pool instead of landing on the same context line every time.
  final seed = at.millisecondsSinceEpoch ~/ 1000 + candidates.length * 7;
  final pick = candidates[seed.abs() % candidates.length];
  if (now == null) {
    _miaGreetingPick = pick;
    _miaGreetingLastShown = pick;
    final last = _miaLastSeen;
    final sameDay =
        last != null &&
        last.year == at.year &&
        last.month == at.month &&
        last.day == at.day;
    if (!sameDay) {
      final yesterday =
          last != null &&
          at.difference(DateTime(last.year, last.month, last.day)).inDays == 1;
      _miaStreak = yesterday ? _miaStreak + 1 : 1;
    }
    _miaLastSeen = at;
    SharedPreferences.getInstance()
        .then((prefs) {
          prefs.setString('mia_greeting_last', pick);
          prefs.setInt('mia_greeting_seen_ms', at.millisecondsSinceEpoch);
          prefs.setInt('mia_greeting_streak', _miaStreak);
        })
        .catchError((_) {});
  }
  return pick;
}

final SyncRepository syncRepo = SyncRepository(supabase);
final CommunityRepository communityRepo = CommunityRepository(supabase);
final CommentsRepository commentsRepo = CommentsRepository(supabase);
final RoomsRepository roomsRepo = RoomsRepository(supabase);

/// Arabic-subtitled episode/chapter lists from the own backend.
final ArabicSource arabicSource = BackendArabicSource(backendClient, mangaRepo);
final NewsRepository newsRepo = NewsRepository(_api);
final ProfileRepository profileRepo = ProfileRepository(supabase);
final profiles = ValueNotifier<List<AppProfile>>(const []);

/// The profile whose library and progress are shown. Null until one is picked.
final activeProfileId = ValueNotifier<String?>(null);
bool profilesLoadFailed = false;

Future<void> loadProfiles() async {
  if (useMock || !syncRepo.available) {
    profiles.value = const [];
    return;
  }
  try {
    final uid = supabase.session?.userId;
    final loadedProfiles = await profileRepo.list();
    if (uid != supabase.session?.userId) return;
    profiles.value = loadedProfiles;
    profilesLoadFailed = false;
    if (activeProfileId.value == null && loadedProfiles.isNotEmpty) {
      activeProfileId.value = loadedProfiles.first.id;
      syncRepo.profileId = activeProfileId.value;
    }
    if (activeProfileId.value != null &&
        !profiles.value.any((p) => p.id == activeProfileId.value)) {
      activeProfileId.value = null;
    }
  } catch (_) {
    profilesLoadFailed = true;
  }
  userTick.value++;
}

/// After a sign-in/sign-up/OAuth return: clear any stale auth notice, load
/// the account's profiles, and tell every listener the user data changed
/// (dataTick also drives refreshUser from main).
Future<void> refreshAfterAuth() async {
  authNotice.value = null;
  var uid = supabase.session?.userId ?? '';
  if (uid.isEmpty) {
    try {
      uid = (await supabase.currentUser())?.id ?? '';
    } catch (_) {}
  }
  await switchAccountScope(uid.isEmpty ? null : uid);
  if (uid.isNotEmpty) {
    // Reports written while signed out were queued on this device;
    // now that an account exists they are delivered under it.
    unawaited(BugReportService(SupabaseBugReportSink(supabase)).flushQueue());
  }
  await loadProfiles();
  dataTick.value++;
  userTick.value++;
}

/// After sign-out or account deletion: drop the account's profiles and tell
/// listeners, so no screen keeps showing the previous user.
Future<void> switchAccountScope(String? uid) async {
  if (AccountScope.userId == uid) return;
  AccountScope.userId = uid;
  sharedImportJob.resetForAccountChange();
  await Prefs.reloadSeasonReminders();
  final revision = AccountScope.revision;
  _liveUser.clear();
  downloadEngine.start();
  profiles.value = const [];
  activeProfileId.value = null;
  lastEpisode.value = const {};
  _lastEpLoaded = false;
  await myList.load(force: true);
  if (revision != AccountScope.revision) return;
  await historyStore.load(force: true);
  if (revision != AccountScope.revision) return;
  await repairImportedCompletedStatuses();
  await loadLastEpisodes();
}

void refreshAfterSignOut() {
  unawaited(switchAccountScope(null));
  authNotice.value = null;
  profiles.value = const [];
  activeProfileId.value = null;
  dataTick.value++;
  userTick.value++;
}

AppProfile? get activeProfile {
  final id = activeProfileId.value;
  for (final p in profiles.value) {
    if (p.id == id) return p;
  }
  return null;
}

final LiveUserRepository _liveUser = LiveUserRepository(syncRepo);
final UserRepository userRepo = useMock ? MockUserRepository() : _liveUser;

/// Bumped after the per-user lists on Home were refreshed.
final userTick = ValueNotifier<int>(0);

Future<void> refreshUser() async {
  if (useMock) return;
  final uid = supabase.session?.userId;
  final scopeRevision = AccountScope.revision;
  final listRevision = myList.editRevision;
  bool current() =>
      uid == supabase.session?.userId &&
      uid == AccountScope.userId &&
      scopeRevision == AccountScope.revision &&
      listRevision == myList.editRevision;
  unawaited(loadLastEpisodes());
  try {
    if (syncRepo.available && syncRepo.profileId == null) await loadProfiles();
    if (!current()) return;
    await syncRepo.flushPending();
    if (!current()) return;
    if (!syncRepo.available) _liveUser.clear();
    if (syncRepo.available) {
      // Merge the account's library into the on-device list so the
      // library/home/profile screens (which read myList) show the
      // account's works on a fresh device too. Pending local edits
      // are replayed first; server statuses and deletions then reconcile.
      final rows = await syncRepo.library();
      if (!current()) return;
      final progressRows = await syncRepo.progressRows();
      if (!current()) return;
      _liveUser.applySnapshot(rows, {
        for (final row in progressRows)
          (row['media_id'] as num).toInt(): row['position'] as String,
      });
      for (final r in rows) {
        if (!current()) return;
        final local = myList.of(r.mediaId);
        if (local == null ||
            local.status != r.status ||
            local.cover != r.coverUrl) {
          await myList.set(
            ListEntry(
              id: r.mediaId,
              manga: r.mediaType == 'MANGA',
              manhwa: local?.manhwa ?? false,
              title: r.title,
              cover: r.coverUrl ?? '',
              status: r.status,
              genres: local?.genres ?? const [],
              totalUnits: local?.totalUnits,
            ),
            sync: false,
          );
        }
      }
      final syncedKey = AccountScope.key('synced_library_ids_v1');
      final prefs = await SharedPreferences.getInstance();
      if (!current()) return;
      final remoteIds = rows.map((row) => row.mediaId).toSet();
      final previousIds = prefs.getStringList(syncedKey) ?? [];
      for (final id in previousIds.map(int.parse)) {
        if (!current()) return;
        if (!remoteIds.contains(id)) await myList.remove(id, sync: false);
      }
      await prefs.setStringList(
        syncedKey,
        remoteIds.map((id) => '$id').toList(),
      );
      if (!current()) return;
      final prog = <int, String>{};
      for (final row in progressRows) {
        if (!current()) return;
        final id = (row['media_id'] as num).toInt();
        final position = row['position'] as String;
        if (row['kind'] == 'episode') {
          prog[id] = position;
        } else if (row['kind'] == 'chapter' && row['chapter_id'] is String) {
          final localPosition = await readingProgress.load(id);
          if (!current()) return;
          if (localPosition?.chapterId != row['chapter_id']) {
            await readingProgress.save(
              id,
              ReadingPosition(row['chapter_id'] as String, position, 0),
            );
          }
        }
      }
      if (!current()) return;
      lastSyncAt.value = DateTime.now();
      var changed = false;
      final merged = {...lastEpisode.value};
      for (final e in prog.entries) {
        final ep = int.tryParse(e.value);
        if (ep != null && ep > (merged[e.key] ?? 0)) {
          merged[e.key] = ep;
          changed = true;
        }
      }
      if (changed) {
        lastEpisode.value = merged;
        unawaited(_saveLastEpisodes());
      }
    }
  } catch (_) {}
  userTick.value++;
}

/// Records progress on an episode or chapter: library entry plus the
/// resume pointer (and the server progress row).
///
/// By default this is a *started* unit — the user opened it. Starting
/// never marks anything watched/read: half of episode 1 leaves
/// episode 1 (and every following episode) unmarked.
///
/// Pass [completed] only when the user actually finished this exact
/// unit (reached the threshold in progress_marking.dart), or
/// explicitly declared this progress themselves (Mia update). Only
/// then does the unit enter the watched/read set and the dated
/// history graphs — and only this unit, never the following ones.
Future<void> recordProgress(
  Media m, {
  required bool manga,
  required String position,
  String? chapterId,

  /// True only for a genuinely completed unit (see above).
  bool completed = false,

  /// False for imported history: progress and library still record,
  /// but no dated event is invented for viewing that happened in
  /// another app on unknown dates (it spiked the month graph).
  bool dated = true,
}) async {
  final revision = AccountScope.revision;
  final id = m.id;
  if (id != null) {
    // Dated record for the profile graphs and watched sets — completed
    // units only, never on open.
    final number = num.tryParse(position);
    if (completed && dated && number != null && number > 0) {
      unawaited(
        historyStore.record(
          HistoryEvent(
            mediaId: id,
            manga: manga,
            number: manga ? number : number.toInt(),
            at: DateTime.now(),
            title: m.name,
            genres: m.genres,
          ),
        ),
      );
    }
    // Starting something moves it to Watching/Reading unless the user already set another status.
    final existing = myList.of(id);
    final cur = existing?.status;
    if (cur == null || cur == 'planned') {
      myList.set(
        ListEntry(
          id: id,
          manga: manga,
          manhwa: m.medium == 'manhwa' || (existing?.manhwa ?? false),
          title: m.name,
          cover: m.cover,
          status: manga ? 'reading' : 'watching',
          genres: m.genres.isNotEmpty
              ? m.genres
              : (existing?.genres ?? const []),
          totalUnits: (manga ? m.chapters : m.episodes) ?? existing?.totalUnits,
        ),
      );
    } else if (existing != null &&
        (existing.genres.isEmpty && m.genres.isNotEmpty ||
            existing.totalUnits == null &&
                (manga ? m.chapters : m.episodes) != null)) {
      // Backfill facts the entry was created without.
      myList.set(
        existing.copyWith(
          genres: m.genres.isNotEmpty ? m.genres : null,
          totalUnits: manga ? m.chapters : m.episodes,
        ),
      );
    }
  }
  // Resume pointer (episode to continue from), kept on this device
  // so resume works signed out too. This is not a watched mark: the
  // details eye and counts read the watched set, never this map.
  if (id != null && !manga) {
    final ep = int.tryParse(position);
    if (ep != null && ep > 0 && lastEpisode.value[id] != ep) {
      lastEpisode.value = {...lastEpisode.value, id: ep};
      unawaited(_saveLastEpisodes());
    }
  }
  // «مزامنة التقدم» off: progress stays on this device only —
  // local history/library above still record, nothing uploads.
  if (id == null || useMock || !syncRepo.available || !Prefs.syncProgress) {
    return;
  }
  try {
    // Keep the status the local list holds (completed/onhold/
    // dropped survive opening a unit); only a new/planned work
    // starts as watching/reading, matching the local rule above.
    final status = switch (myList.of(id)?.status) {
      null || 'planned' => manga ? 'reading' : 'watching',
      final kept => kept,
    };
    await syncRepo.saveLibrary(
      LibraryRow(id, manga ? 'MANGA' : 'ANIME', m.name, m.cover, status),
    );
    if (revision != AccountScope.revision) return;
    await syncRepo.saveProgress(
      id,
      manga ? 'chapter' : 'episode',
      position,
      chapterId: chapterId,
    );
    dataTick.value++;
  } catch (_) {}
}

/// Marks an anime completed after its last episode was completed
/// (caller must have reached the completion threshold — opening the
/// last episode alone must never call this), so the
/// detail page's continue-in-manga card (gated on status 'completed') and
/// the Completed library filter see it. Watching the last episode used to
/// leave the status at 'watching' forever, so the detail-page offer never
/// appeared for anyone who finished an anime by watching it in the app —
/// only imports and manual status picks could set 'completed'. Explicit
/// user statuses ('dropped', 'onhold') are never overridden.
Future<void> markAnimeCompleted(
  Media m, {
  required int lastEpisodeNumber,
}) async {
  final revision = AccountScope.revision;
  final id = m.id;
  if (id == null) return;
  unawaited(
    historyStore.record(
      HistoryEvent(
        mediaId: id,
        manga: false,
        number: lastEpisodeNumber,
        at: DateTime.now(),
        title: m.name,
        genres: m.genres,
      ),
    ),
  );
  final cur = myList.of(id)?.status;
  if (cur != 'dropped' && cur != 'onhold' && cur != 'completed') {
    await myList.set(
      ListEntry(
        id: id,
        manga: false,
        title: m.name,
        cover: m.cover,
        status: 'completed',
        genres: m.genres.isNotEmpty
            ? m.genres
            : (myList.of(id)?.genres ?? const []),
        totalUnits: m.episodes ?? myList.of(id)?.totalUnits,
      ),
    );
  }
  if (revision != AccountScope.revision) return;
  // Resume pointer, same bookkeeping as recordProgress. Kept here so
  // the caller does not also call recordProgress, whose server upsert
  // hardcodes 'watching' and would overwrite the 'completed' row just saved.
  if (lastEpisodeNumber > 0 && lastEpisode.value[id] != lastEpisodeNumber) {
    lastEpisode.value = {...lastEpisode.value, id: lastEpisodeNumber};
    unawaited(_saveLastEpisodes());
  }
  if (useMock || !syncRepo.available || !Prefs.syncProgress) return;
  try {
    await syncRepo.saveLibrary(
      LibraryRow(id, 'ANIME', m.name, m.cover, 'completed'),
    );
    if (revision != AccountScope.revision) return;
    await syncRepo.saveProgress(id, 'episode', '$lastEpisodeNumber');
    dataTick.value++;
  } catch (_) {}
}

/// Repairs titles imported before completion was derived (Anime
/// Cloud carries no list status, so finished titles were stored as
/// 'watching' and the «مكتمل» filter showed nothing — device report
/// 2026-12-20). Everything needed is already on device: the entry's
/// totalUnits and the watched set's highest episode. Same rule as
/// [markAnimeCompleted]: last episode watched => completed.
/// Explicit statuses (onhold/dropped/planned/completed) are untouched.
/// Returns how many entries were repaired.
Future<int> repairImportedCompletedStatuses() async {
  var repaired = 0;
  for (final e in myList.entries) {
    if (e.manga || e.status != 'watching') continue;
    final total = e.totalUnits;
    if (total == null || total <= 0) continue;
    if (historyStore.highestWatched(e.id) < total) continue;
    await myList.set(e.copyWith(status: 'completed'));
    repaired++;
  }
  return repaired;
}

/// Resume pointer per title id: the episode to continue from (the
/// half-watched episode, or the next one after a completed episode).
/// Kept on this device so resume works signed out too. Loaded once
/// at startup (see [loadLastEpisodes]) and kept in sync by
/// [recordProgress]. Never use this as watched evidence — that is
/// historyStore's watched set (see progress_marking.dart).
final lastEpisode = ValueNotifier<Map<int, int>>(const {});
bool _lastEpLoaded = false;

Future<void> loadLastEpisodes() async {
  if (_lastEpLoaded) return;
  final revision = AccountScope.revision;
  lastEpisode.value = const {};
  _lastEpLoaded = true;
  try {
    final p = await SharedPreferences.getInstance();
    if (revision != AccountScope.revision) return;
    final raw = p.getString(AccountScope.key('last_episode_v1'));
    if (raw == null) return;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    lastEpisode.value = {
      for (final e in j.entries) int.parse(e.key): (e.value as num).toInt(),
    };
  } catch (_) {}
}

/// Restores the resume pointer to [value] (null clears it) and
/// persists — Mia's undo of a progress write must put the pointer
/// back where it was, not leave it on the undone episode.
Future<void> restoreLastEpisode(int id, int? value) async {
  final next = {...lastEpisode.value};
  if (value == null) {
    next.remove(id);
  } else {
    next[id] = value;
  }
  lastEpisode.value = next;
  await _saveLastEpisodes();
}

Future<void> _saveLastEpisodes() async {
  final key = AccountScope.key('last_episode_v1');
  final contents = jsonEncode({
    for (final e in lastEpisode.value.entries) '${e.key}': e.value,
  });
  try {
    final p = await SharedPreferences.getInstance();
    await p.setString(key, contents);
  } catch (_) {}
}

/// Episode to resume for [m], or null when nothing was started yet. Prefers
/// the on-device record; falls back to the 'Ep N' label the live user
/// repository builds from the server progress table (and the mock 'Ep N/M').
int? resumeEpisodeFor(Media m) {
  final id = m.id;
  if (id != null) {
    final local = lastEpisode.value[id];
    if (local != null && local > 0) return local;
  }
  final mm = RegExp(r'Ep\s+(\d+)').firstMatch(m.meta);
  if (mm != null) {
    final n = int.tryParse(mm.group(1)!);
    if (n != null && n > 0) return n;
  }
  return null;
}

/// Time of the last successful signed-in user-data refresh, for the Library
/// sync chip. Null when never synced in this session.
final lastSyncAt = ValueNotifier<DateTime?>(null);

enum LoadStatus { loading, ready, error }

class CatalogState {
  const CatalogState(this.status, {this.snapshot, this.error});
  final LoadStatus status;
  final CatalogSnapshot? snapshot;
  final String? error;
}

final catalog = ValueNotifier<CatalogState>(
  const CatalogState(LoadStatus.loading),
);

/// A paged list that grows as the user scrolls. Page 1 may be seeded from the catalog snapshot.
class Feed {
  Feed(this.sort, {this.type = 'ANIME', this.country, this.per = 18});
  final String sort, type;
  final String? country;
  final int per;
  final items = ValueNotifier<List<Media>>(const []);
  final busy = ValueNotifier<bool>(false);
  final failed = ValueNotifier<bool>(false);
  final ended = ValueNotifier<bool>(false);
  int _page = 0;
  bool _done = false;

  /// Test seam: replaces the catalog page fetch (page number in,
  /// works out) so widget tests never touch the network.
  Future<List<Media>> Function(int page)? loaderOverride;

  void seed(List<Media> l, {required bool more}) {
    items.value = l;
    _page = 1;
    _done = !more;
    ended.value = !more;
    failed.value = false;
  }

  void reset() {
    items.value = const [];
    _page = 0;
    _done = false;
    ended.value = false;
    failed.value = false;
  }

  Future<void> more() async {
    if (useMock) {
      _done = true;
      ended.value = true;
      return;
    }
    if (busy.value || _done) return;
    busy.value = true;
    failed.value = false;
    try {
      final r = loaderOverride != null
          ? await loaderOverride!(_page + 1)
          : await catalogRepo.page(
              sort,
              type: type,
              country: country,
              page: _page + 1,
              per: per,
            );
      if (r.isEmpty && items.value.isEmpty) throw StateError('empty page');
      _page++;
      if (r.length < per) {
        _done = true;
        ended.value = true;
      }
      // Dedupe across pages AND within the page (a repeated row in
      // one AniList page must not render twice); id-less rows key
      // by title so distinct works never collapse into one.
      String identity(Media m) => '${m.id ?? m.name}';
      final have = {for (final e in items.value) identity(e)};
      items.value = [
        ...items.value,
        for (final m in r)
          if (have.add(identity(m))) m,
      ];
    } catch (_) {
      failed.value = true;
    } finally {
      busy.value = false;
    }
  }
}

/// Released episodes, newest first, paged as the user scrolls.
class EpisodeFeed {
  /// Test seam, like [Feed.loaderOverride].
  Future<List<AiredEpisode>> Function(int page)? loaderOverride;
  final items = ValueNotifier<List<AiredEpisode>>(const []);
  final busy = ValueNotifier<bool>(false);
  final failed = ValueNotifier<bool>(false);
  final ended = ValueNotifier<bool>(false);
  int _page = 0;

  void reset() {
    items.value = const [];
    _page = 0;
    ended.value = false;
    failed.value = false;
  }

  Future<void> more() async {
    if (useMock || busy.value || ended.value) return;
    busy.value = true;
    failed.value = false;
    try {
      final r = loaderOverride != null
          ? await loaderOverride!(_page + 1)
          : await catalogRepo.aired(page: _page + 1, per: 20);
      _page++;
      if (r.isEmpty) {
        if (items.value.isEmpty) throw StateError('no episodes');
        ended.value = true;
      }
      // Dedupe by episode identity (work + episode number), across
      // pages and within the page itself: pages overlap as new
      // episodes air and shift the schedule under the paging.
      String identity(AiredEpisode e) =>
          '${e.media.id ?? e.media.name}:${e.episode}';
      final have = {for (final e in items.value) identity(e)};
      items.value = [
        ...items.value,
        for (final e in r)
          if (have.add(identity(e))) e,
      ];
    } catch (_) {
      failed.value = true;
    } finally {
      busy.value = false;
    }
  }
}

final airedFeed = EpisodeFeed();
final trendingFeed = Feed('TRENDING_DESC', per: 10);
final popularFeed = Feed('POPULARITY_DESC');
final topRatedFeed = Feed('SCORE_DESC');
final animeFeed = Feed('TRENDING_DESC');
final mangaFeed = Feed('POPULARITY_DESC', type: 'MANGA');
final manhwaFeed = Feed('POPULARITY_DESC', type: 'MANGA', country: 'KR');
final exploreFeeds = [popularFeed, animeFeed, mangaFeed, manhwaFeed];

/// Loads trending and popular. On failure the state is `error`, the UI shows it.
Map<String, dynamic> _mediaJson(Media m) => {
  'n': m.name,
  'c': m.cover,
  'm': m.meta,
  'i': m.id,
  'b': m.banner,
  'y': m.year,
  'e': m.episodes,
};
Media _mediaFrom(Map<String, dynamic> j) => Media(
  j['n'] as String,
  j['c'] as String,
  meta: (j['m'] ?? '') as String,
  id: j['i'] as int?,
  banner: j['b'] as String?,
  year: j['y'] as int?,
  episodes: j['e'] as int?,
);

/// The last good home catalog, so the app shows titles at once while the network answers.
CatalogSnapshot? _cachedSnapshot() {
  try {
    final raw = Prefs.catalogJson;
    if (raw == null) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    List<Media> l(String k) => [
      for (final x in j[k] as List) _mediaFrom(x as Map<String, dynamic>),
    ];
    final t = l('t'), p = l('p');
    if (t.isEmpty || p.isEmpty) return null;
    return CatalogSnapshot(
      trending: t,
      popular: p,
      source: CatalogSource.anilist,
    );
  } catch (_) {
    return null;
  }
}

Future<void>? _catalogLoadInFlight;

/// Concurrent calls (startup + a pull-to-refresh landing on top of it)
/// share one catalog fetch instead of firing the AniList pair twice.
Future<void> loadCatalog() {
  final existing = _catalogLoadInFlight;
  if (existing != null) return existing;
  final future = _loadCatalog();
  _catalogLoadInFlight = future;
  future.then(
    (_) => _catalogLoadInFlight = null,
    onError: (_) => _catalogLoadInFlight = null,
  );
  return future;
}

Future<void> _loadCatalog() async {
  unawaited(loadLastEpisodes());
  final cached = catalog.value.snapshot == null && !useMock
      ? _cachedSnapshot()
      : null;
  if (cached != null) {
    catalog.value = CatalogState(LoadStatus.ready, snapshot: cached);
    trendingFeed.seed(cached.trending, more: true);
    popularFeed.seed(cached.popular, more: true);
    dataTick.value++;
  } else if (catalog.value.snapshot == null) {
    catalog.value = const CatalogState(LoadStatus.loading);
  }
  try {
    final snap = await catalogRepo.load();
    if (snap.trending.isEmpty && snap.popular.isEmpty) {
      throw StateError('empty catalog');
    }
    if (!useMock && snap.source == CatalogSource.anilist) {
      Prefs.saveCatalogJson(
        jsonEncode({
          't': [for (final m in snap.trending) _mediaJson(m)],
          'p': [for (final m in snap.popular) _mediaJson(m)],
        }),
      );
    }
    catalog.value = CatalogState(LoadStatus.ready, snapshot: snap);
    final more = snap.source == CatalogSource.anilist;
    trendingFeed.seed(snap.trending, more: more);
    popularFeed.seed(snap.popular, more: more);
    // The other feeds own their lifecycle (home starts them, pull-to-
    // refresh resets them). Resetting them here wiped rows that had
    // already loaded while the catalog was in flight — manga/manhwa
    // on «الكل» then sat on the sakura forever, because nothing
    // re-asked for them (Hamza 2026-12-27; «المزيد» worked because
    // the category page fetches fresh).
  } catch (e) {
    // Keep showing the cached titles if there are any; otherwise show the real error.
    if (catalog.value.snapshot == null) {
      catalog.value = CatalogState(LoadStatus.error, error: '$e');
    }
  }
  dataTick.value++;
}

List<Media> get trending => catalog.value.snapshot?.trending ?? const [];
List<Media> get explore => catalog.value.snapshot?.popular ?? const [];

/// Hero: first trending title with a banner, else the first one. Null until loaded.
Media? get heroTitle {
  final t = trending;
  if (t.isEmpty) return null;
  final top = t.firstWhere((m) => m.banner != null, orElse: () => t.first);
  return Media(
    top.name,
    top.banner ?? top.cover,
    id: top.id,
    year: top.year,
    episodes: top.episodes,
    meta: [
      top.meta,
      top.year,
      top.episodes,
    ].where((e) => e != null && '$e'.isNotEmpty).join('  •  '),
  );
}

List<Media> get continueWatching => userRepo.continueWatching;
Media? get continueReading => userRepo.continueReading;
List<Media> get library => userRepo.library;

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

void initializeLibrarySync() {
  myList.onEdit = (id, entry) async {
    if (!syncRepo.available) return;
    if (entry == null) {
      await syncRepo.removeLibrary(id);
    } else {
      await syncRepo.saveLibrary(
        LibraryRow(
          id,
          entry.manga ? 'MANGA' : 'ANIME',
          entry.title,
          entry.cover,
          entry.status,
        ),
      );
    }
  };
}

/// Set when a passwordless (Google) account must re-authenticate
/// before delete_account_now accepts it (migration 0014: session
/// younger than ten minutes). The OAuth return in main completes
/// the deletion the user already confirmed with «حذف» + Hold.
const pendingDeleteKey = 'pending_delete_after_reauth_v1';

Future<void> deleteAccountAndLocalData(
  AuthGateway gateway,
  String? password,
) async {
  final uid = AccountScope.userId;
  final engine = downloadEngine;
  await gateway.deleteAccount(password: password);
  if (uid == null) return;
  try {
    await AccountScope.scheduleErasure(uid);
    await engine.eraseLocalData();
    await AccountScope.finishErasures();
  } catch (_) {
    engine.dispose();
    // The remote deletion succeeded. Pending cleanup retries at next startup.
  }
}
