part of '../app_state.dart';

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
  unawaited(adminRepo.refreshStatus());
  dataTick.value++;
  userTick.value++;
}

/// After sign-out or account deletion: drop the account's profiles and tell
/// listeners, so no screen keeps showing the previous user.
void refreshAfterSignOut() {
  unawaited(switchAccountScope(null));
  authNotice.value = null;
  profiles.value = const [];
  activeProfileId.value = null;
  unawaited(adminRepo.refreshStatus());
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
