part of '../app_state.dart';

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
