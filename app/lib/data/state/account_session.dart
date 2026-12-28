part of '../app_state.dart';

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
  // Account-specific in-memory fields the previous reset left behind.
  lastSyncAt.value = null;
  profilesLoadFailed = false;
  syncRepo.profileId = null;
  resetMiaGreetingMemory();
  await myList.load(force: true);
  if (revision != AccountScope.revision) return;
  await historyStore.load(force: true);
  if (revision != AccountScope.revision) return;
  await repairImportedCompletedStatuses();
  await loadLastEpisodes();
}
