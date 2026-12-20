import '../account_scope.dart';
import '../app_state.dart' as app_state;
import '../history_store.dart';
import '../models.dart';
import '../my_list.dart';
import 'anime_cloud_client.dart';
import 'anime_slayer_client.dart';
import 'anime_witcher_client.dart';
import 'import_matcher.dart';
import 'import_models.dart';
import 'import_store.dart';

/// Orchestrates watch-history import/sync (feature/import-sync).
///
/// Flow per provider: connect (credentials in-app -> secure storage) ->
/// fetch history on-device -> match against Anivio titles -> user reviews
/// and confirms -> apply. One-time import by default; an optional
/// periodic re-import toggle is stored per provider.
///
/// Rules enforced here:
/// - Import NEVER deletes existing Anivio progress. Conflicts keep
///   Anivio's state and are shown in review (a title Anivio already calls
///   'completed' is skipped outright).
/// - Favorites merge as a union: a favorite title that is not in the
///   library yet is added as 'planned' (the app has no separate favorites
///   store; the review screen shows this mapping before the user
///   confirms). Existing statuses are never overwritten by a favorite.
/// - Resume positions do NOT transfer from any source. Imported episodes
///   advance the stored progress position to the highest imported watched
///   episode, through the app's own [recordProgress].
/// - Read-only against the source apps: no write-back calls.
/// - Credentials/tokens are never logged. Passwords are never stored.
///
/// Build requirements (see the per-client docs): the app must be built with
/// `--dart-define=SLAYER_CLIENT_SECRET=...` for Slayer and
/// `--dart-define=WITCHER_FIREBASE_API_KEY=...` for Witcher; when either is
/// unset that provider shows "not configured". `flutter_secure_storage`
/// must be in pubspec.yaml.

/// Applies watched progress for one title. Defaults to the app's own
/// [recordProgress] + myList; injectable for tests.
typedef ApplyProgress = Future<void> Function(
  Media media,
  int maxEpisode,
  String? statusToSet, {
  Set<int> watchedEpisodes,
});

Future<void> _defaultApply(
  Media media,
  int maxEpisode,
  String? statusToSet, {
  Set<int> watchedEpisodes = const {},
}) async {
  final revision = AccountScope.revision;
  if (maxEpisode > 0) {
    // Imported history is not dated viewing in Anivio: no dated event
    // (it spiked the profile's month graph on import day), and the
    // real watched set is stored, so episode counts are the imported
    // count — not max-episode assuming 1..max were all watched.
    // recordProgress here only moves the resume pointer/library
    // status (started, not completed); markWatchedBulk below is the
    // exact watched set, so gaps and following episodes stay
    // unmarked.
    await app_state.recordProgress(
      media,
      manga: false,
      position: '$maxEpisode',
      dated: false,
    );
    if (revision != AccountScope.revision) return;
    if (media.id != null && watchedEpisodes.isNotEmpty) {
      await historyStore.markWatchedBulk(media.id!, watchedEpisodes);
    }
  }
  if (revision != AccountScope.revision) return;
  if (statusToSet != null && media.id != null) {
    await myList.set(
      ListEntry(
        id: media.id!,
        manga: false,
        title: media.name,
        cover: media.cover,
        status: statusToSet,
        genres: media.genres,
        totalUnits: media.episodes,
      ),
    );
  }
}

/// What the sync screen calls; tests inject a fake.
abstract interface class SyncImporter {
  bool get slayerConfigured;
  bool get witcherConfigured;
  Future<ImportConnection> connection(ImportProvider p);
  Future<ImportConnection> connect(
    ImportProvider p, {
    required String login,
    required String password,
  });
  Future<void> disconnect(ImportProvider p);
  Future<ImportedHistory> fetchHistory(ImportProvider p);
  Future<List<MatchedImportItem>> matchHistory(ImportedHistory history);
  Future<ImportApplyResult> applyConfirmed(List<MatchedImportItem> items);
  Future<void> setLastImport(
    ImportProvider p,
    DateTime when, {
    int? titles,
    int? episodes,
  });
}

class ImportService implements SyncImporter {
  ImportService({
    ImportStore? store,
    AnimeCloudClient? cloudClient,
    AnimeSlayerClient? slayerClient,
    AnimeWitcherClient? witcherClient,
    CatalogSearch? searchCatalog,
    CatalogSearchBatch? searchBatch,
    MalLookup? lookupMalIds,
    ApplyProgress? apply,
  }) : _store = store ?? ImportStore(),
       _cloud = cloudClient ?? AnimeCloudClient(),
       _slayer = slayerClient ?? AnimeSlayerClient(),
       _witcher = witcherClient ?? AnimeWitcherClient(),
       // The shared AniList source (not catalogRepo's separate one),
       // so import lookups share its in-flight dedupe with the rest
       // of the app instead of doubling rate-limit pressure. When a
       // test injects its own search, batch/MAL stay unwired unless
       // injected too — tests must never reach the real network.
       _searchCatalog =
           searchCatalog ??
           (app_state.useMock
               ? app_state.catalogRepo.search
               : app_state.anilistSource.search),
       _searchBatch =
           searchBatch ??
           (searchCatalog == null && !app_state.useMock
               ? app_state.anilistSource.searchAnimeBatch
               : null),
       _lookupMalIds =
           lookupMalIds ??
           (searchCatalog == null && !app_state.useMock
               ? app_state.anilistSource.byMalIds
               : null),
       _apply = apply ?? _defaultApply;

  final ImportStore _store;
  final AnimeCloudClient _cloud;
  final AnimeSlayerClient _slayer;
  final AnimeWitcherClient _witcher;
  final CatalogSearch _searchCatalog;
  final CatalogSearchBatch? _searchBatch;
  final MalLookup? _lookupMalIds;
  final ApplyProgress _apply;

  /// Progress label for the sync screen ("جارٍ جلب سجلك… 3/14"), set by
  /// the screen while a fetch/match runs. Null in tests.
  void Function(String label)? onProgress;

  ImportStore get store => _store;

  @override
  bool get slayerConfigured => _slayer.isConfigured;
  @override
  bool get witcherConfigured => _witcher.isConfigured;

  @override
  Future<ImportConnection> connection(ImportProvider p) => _store.connection(p);

  Future<void> setReimport(ImportProvider p, bool enabled) =>
      _store.setReimport(p, enabled);

  @override
  Future<void> setLastImport(
    ImportProvider p,
    DateTime when, {
    int? titles,
    int? episodes,
  }) => _store.setLastImport(p, when, titles: titles, episodes: episodes);

  /// Connects a provider with the user's own account. The password is
  /// used for the one login call and then dropped; only identifiers and
  /// session tokens are stored (secure storage).
  @override
  Future<ImportConnection> connect(
    ImportProvider p, {
    required String login,
    required String password,
  }) async {
    final store = _store.scoped();
    if (login.trim().isEmpty || password.isEmpty) {
      throw ImportException(
        'أدخل بيانات الدخول أولاً.',
        code: 'empty-credentials',
      );
    }
    switch (p) {
      case ImportProvider.animeCloud:
        final session = await _cloud.login(login, password);
        await store.write(p, 'email', login);
        await store.write(p, 'userid', session.userId);
        await store.write(p, 'uniqid', session.uniqId);
        await store.write(p, 'label', session.username ?? login);
      case ImportProvider.animeSlayer:
        if (!_slayer.isConfigured) {
          throw ImportException(
            'الاتصال بانمي سلاير مش مضبوط في هذا الإصدار.',
            code: 'not-configured',
          );
        }
        final storedDeviceId = await store.read(p, 'device_id');
        // Older builds stored a bare hex id; the official app sends
        // a UUID (advertising id). Replace anything else once.
        final deviceId = AnimeSlayerClient.isDeviceId(storedDeviceId)
            ? storedDeviceId!
            : AnimeSlayerClient.newDeviceId();
        await store.write(p, 'device_id', deviceId);
        final session = await _slayer.login(login, password, deviceId);
        await store.write(p, 'username', login);
        await store.write(p, 'userid', session.userId);
        if (session.accessToken != null) {
          await store.write(p, 'access_token', session.accessToken!);
        }
        if (session.refreshToken != null) {
          await store.write(p, 'refresh_token', session.refreshToken!);
        }
        await store.write(p, 'label', login);
      case ImportProvider.animeWitcher:
        if (!_witcher.isConfigured) {
          throw ImportException(
            'الاتصال بانمي ويتشر مش مضبوط في هذا الإصدار.',
            code: 'not-configured',
          );
        }
        final session = await _witcher.signIn(login, password);
        await store.write(p, 'email', login);
        await store.write(p, 'uid', session.uid);
        await store.write(p, 'id_token', session.idToken);
        if (session.refreshToken != null) {
          await store.write(p, 'refresh_token', session.refreshToken!);
        }
        await store.write(p, 'label', login);
    }
    return store.connection(p);
  }

  /// Disconnects a provider: deletes every stored credential/token for it.
  @override
  Future<void> disconnect(ImportProvider p) => _store.disconnect(p);

  @override
  Future<ImportedHistory> fetchHistory(ImportProvider p) async {
    final store = _store.scoped();
    switch (p) {
      case ImportProvider.animeCloud:
        final userId = await store.read(p, 'userid');
        final uniqId = await store.read(p, 'uniqid');
        final email = await store.read(p, 'email');
        if (userId == null || uniqId == null) {
          throw ImportException('سجّل الدخول إلى انمي كلاود أولاً.');
        }
        return _cloud.fetchHistory(
          AnimeCloudSession(userId: userId, uniqId: uniqId, email: email),
          onProgress: (done, total) => onProgress?.call(
            total == 0 ? 'جارٍ جلب سجلك…' : 'جارٍ جلب سجلك… $done/$total',
          ),
        );
      case ImportProvider.animeSlayer:
        final userId = await store.read(p, 'userid');
        if (userId == null) {
          throw ImportException('سجّل الدخول إلى انمي سلاير أولاً.');
        }
        return _slayer.fetchHistory(
          SlayerSession(
            userId: userId,
            accessToken: await store.read(p, 'access_token'),
            refreshToken: await store.read(p, 'refresh_token'),
          ),
        );
      case ImportProvider.animeWitcher:
        final uid = await store.read(p, 'uid');
        final idToken = await store.read(p, 'id_token');
        if (uid == null || idToken == null) {
          throw ImportException('سجّل الدخول إلى انمي ويتشر أولاً.');
        }
        final refreshToken = await store.read(p, 'refresh_token');
        final session = WitcherSession(
          uid: uid,
          idToken: idToken,
          refreshToken: refreshToken,
        );
        try {
          return await _witcher.fetchHistory(session);
        } on ImportException catch (e) {
          // An ID token lives ~1 hour. Refresh it once and retry instead
          // of forcing a full disconnect/reconnect on every later fetch.
          if (e.code != 'auth' ||
              refreshToken == null ||
              refreshToken.isEmpty) {
            rethrow;
          }
          final refreshed = await _witcher.refreshSession(session);
          if (refreshed == null) rethrow;
          await store.write(p, 'id_token', refreshed.idToken);
          if (refreshed.refreshToken != null) {
            await store.write(p, 'refresh_token', refreshed.refreshToken!);
          }
          return _witcher.fetchHistory(refreshed);
        }
    }
  }

  /// Title search for the manual pick in the review screen (AniList
  /// catalog search when available, else the loaded snapshot).
  Future<List<Media>> searchCandidates(String query) async {
    final snapshot = <Media>[...app_state.trending, ...app_state.explore];
    final resolver = TitleResolver(
      searchCatalog: _searchCatalog,
      searchBatch: _searchBatch,
      lookupMalIds: _lookupMalIds,
      snapshotTitles: snapshot,
    );
    return resolver.search(query);
  }

  @override
  Future<List<MatchedImportItem>> matchHistory(ImportedHistory history) async {
    final snapshot = <Media>[...app_state.trending, ...app_state.explore];
    final seen = <int?>{};
    final deduped = snapshot.where((m) => seen.add(m.id)).toList();
    final resolver = TitleResolver(
      searchCatalog: _searchCatalog,
      searchBatch: _searchBatch,
      lookupMalIds: _lookupMalIds,
      snapshotTitles: deduped,
    );
    final matcher = ImportMatcher(
      resolver,
      anivioStatusOf: (id) => id == null ? null : myList.of(id)?.status,
    );
    return matcher.matchHistory(
      history,
      onProgress: (done, total) => onProgress?.call(
        total == 0
            ? 'جارٍ مطابقة الأعمال…'
            : 'جارٍ مطابقة الأعمال… $done/$total',
      ),
    );
  }

  /// Applies the confirmed review items. Only items with a resolved
  /// [Media], confirmed by the user, and not in conflict are applied.
  @override
  Future<ImportApplyResult> applyConfirmed(
    List<MatchedImportItem> items,
  ) async {
    final revision = AccountScope.revision;
    var appliedTitles = 0;
    var appliedEpisodes = 0;
    var skipped = 0;
    var failed = 0;
    final favorites = <String>[];
    final errors = <String>[];
    for (final item in items) {
      if (revision != AccountScope.revision) {
        throw StateError('account changed during import');
      }
      final media = item.media;
      if (!item.confirmed || media == null || item.conflict) {
        skipped++;
        if (item.confidence == MatchConfidence.lookupFailed) failed++;
        continue;
      }
      try {
        final imported = item.imported;
        final statusToSet = _statusToSet(item.anivioStatus, imported, media);
        await _apply(
          media,
          imported.maxWatchedEpisode,
          statusToSet,
          watchedEpisodes: imported.watchedEpisodes,
        );
        if (revision != AccountScope.revision) {
          throw StateError('account changed during import');
        }
        appliedTitles++;
        appliedEpisodes += imported.watchedEpisodes.length;
        if (imported.favorite) favorites.add(imported.displayTitle);
      } catch (e) {
        errors.add('${item.imported.displayTitle}: $e');
        skipped++;
      }
    }
    if (appliedTitles > 0) app_state.dataTick.value++;
    return ImportApplyResult(
      appliedTitles: appliedTitles,
      appliedEpisodes: appliedEpisodes,
      skippedTitles: skipped,
      failedTitles: failed,
      favoriteTitles: favorites,
      errors: errors,
    );
  }

  /// Which list status (if any) the import may set for this title.
  /// Never overwrites an existing status except upgrading
  /// watching/planned -> completed. A favorite-only title (no episodes,
  /// no source status) with no Anivio status yet becomes 'planned' so it
  /// is not lost; titles with episodes get 'watching' from recordProgress.
  ///
  /// Anime Cloud's backup carries no list status at all (Seen/Favor
  /// only), so a finished Cloud title used to land as 'watching' and
  /// never appear under «مكتمل» (device report 2026-12-20: 306 works,
  /// completed filter empty). Completion is therefore also derived
  /// the same way the app itself derives it (markAnimeCompleted):
  /// the last episode watched => 'completed', when the matched
  /// work's episode total is known. Unknown total => no guess.
  static String? _statusToSet(
    String? current,
    ImportedAnime imported,
    Media media,
  ) {
    if (current == 'completed') return null;
    final total = media.episodes;
    final derivedCompleted =
        total != null && total > 0 && imported.maxWatchedEpisode >= total;
    final source = derivedCompleted ? 'completed' : imported.listStatus;
    if (current == null) {
      if (source != null) return source;
      if (imported.favorite && imported.watchedEpisodes.isEmpty) {
        return 'planned';
      }
      return null; // recordProgress sets 'watching' when episodes apply.
    }
    if (source == 'completed' &&
        (current == 'watching' || current == 'planned')) {
      return 'completed';
    }
    return null;
  }
}
