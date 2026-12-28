import 'package:anivio/data/account_scope.dart';
import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/profile_repository.dart';
import 'package:anivio/data/repositories/user_repository.dart';
import 'package:anivio/data/supabase/sync_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AccountScope.userId = 'alice';
    resetMiaGreetingMemory();
    lastEpisode.value = const {};
    lastSyncAt.value = null;
    profiles.value = const [];
    activeProfileId.value = null;
    profilesLoadFailed = false;
    syncRepo.profileId = null;
    authNotice.value = null;
    themeModeN.value = ThemeMode.dark;
    await myList.load(force: true);
    await historyStore.load(force: true);
  });

  tearDown(() async {
    AccountScope.userId = null;
    resetMiaGreetingMemory();
    lastEpisode.value = const {};
    lastSyncAt.value = null;
    await myList.load(force: true);
    await historyStore.load(force: true);
  });

  Future<void> seedAliceAccountState() async {
    profiles.value = const [AppProfile('p-alice', 'أليس', 'p01')];
    activeProfileId.value = 'p-alice';
    syncRepo.profileId = 'p-alice';
    profilesLoadFailed = true;
    lastEpisode.value = {21: 7};
    lastSyncAt.value = DateTime.utc(2026, 12, 20, 8);
    await myList.set(
      const ListEntry(
        id: 21,
        manga: false,
        title: 'Alice Private Title',
        cover: '',
        status: 'watching',
      ),
    );
    await historyStore.record(
      HistoryEvent(
        mediaId: 21,
        manga: false,
        number: 7,
        at: DateTime.utc(2026, 12, 20),
        title: 'Alice Private Title',
      ),
    );
    (userRepo as LiveUserRepository).applySnapshot(
      [const LibraryRow(21, 'ANIME', 'Alice Private Title', '', 'watching')],
      {21: '7'},
    );
    miaGreetingLine();
    expect(debugMiaGreetingPick, isNotNull);
    expect(userRepo.continueWatching, isNotEmpty);
  }

  test('sign-out clears account-specific in-memory state', () async {
    await seedAliceAccountState();
    final genresBefore = List<String>.of(genreNames.value);
    themeModeN.value = ThemeMode.light;
    Prefs.skipIntro = true;

    await switchAccountScope(null);

    expect(AccountScope.userId, isNull);
    expect(profiles.value, isEmpty);
    expect(activeProfileId.value, isNull);
    expect(syncRepo.profileId, isNull);
    expect(profilesLoadFailed, isFalse);
    expect(lastEpisode.value, isEmpty);
    expect(lastSyncAt.value, isNull);
    expect(myList.entries, isEmpty);
    expect(historyStore.events, isEmpty);
    expect(historyStore.watchedOf(21), isEmpty);
    expect(userRepo.continueWatching, isEmpty);
    expect(userRepo.continueReading, isNull);
    expect(debugMiaGreetingPick, isNull);

    // Device-level preferences stay.
    expect(themeModeN.value, ThemeMode.light);
    expect(genreNames.value, genresBefore);
    expect(Prefs.skipIntro, isTrue);
  });

  test('account switch does not keep the previous account in memory', () async {
    await seedAliceAccountState();
    final alicePick = debugMiaGreetingPick;

    await switchAccountScope('bob');

    expect(AccountScope.userId, 'bob');
    expect(myList.of(21), isNull);
    expect(historyStore.watchedOf(21), isEmpty);
    expect(lastEpisode.value.containsKey(21), isFalse);
    expect(userRepo.continueWatching, isEmpty);
    expect(debugMiaGreetingPick, isNull);
    expect(lastSyncAt.value, isNull);
    expect(syncRepo.profileId, isNull);

    // Alice's greeting pick is gone; a new pick is made for this process.
    miaGreetingLine();
    expect(debugMiaGreetingPick, isNotNull);
    expect(debugMiaGreetingPick, isNot(contains('Alice Private Title')));
    // The previous cached line is not reused just because the process lived on.
    if (alicePick != null && alicePick.contains('Alice Private Title')) {
      expect(debugMiaGreetingPick, isNot(alicePick));
    }
  });

  test(
    'refreshAfterSignOut drops profiles and auth notice immediately',
    () async {
      await seedAliceAccountState();
      authNotice.value = 'restored';

      refreshAfterSignOut();

      expect(authNotice.value, isNull);
      expect(profiles.value, isEmpty);
      expect(activeProfileId.value, isNull);

      await switchAccountScope(null);
      expect(lastEpisode.value, isEmpty);
      expect(debugMiaGreetingPick, isNull);
      expect(lastSyncAt.value, isNull);
    },
  );

  test('greeting persistence keys stay the original unscoped names', () async {
    miaGreetingLine();
    // Let the unawaited prefs write land.
    await Future<void>.delayed(Duration.zero);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('mia_greeting_last'), isNotNull);
    expect(prefs.getInt('mia_greeting_seen_ms'), isNotNull);
    expect(prefs.getInt('mia_greeting_streak'), isNotNull);
  });
}
