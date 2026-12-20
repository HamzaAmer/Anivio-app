import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/my_list.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    lastEpisode.value = {};
  });

  tearDown(() async {
    await myList.remove(101);
    await myList.remove(102);
    await myList.remove(103);
    await myList.remove(104);
    await myList.remove(105);
    lastEpisode.value = {};
  });

  test('finishing the last episode marks the anime completed', () async {
    const m = Media('Naruto', '', id: 101);
    await markAnimeCompleted(m, lastEpisodeNumber: 220);
    expect(myList.of(101)?.status, 'completed');
    expect(lastEpisode.value[101], 220);
  });

  test(
    'finishing promotes watching, never an explicit dropped status',
    () async {
      await myList.set(
        const ListEntry(
          id: 102,
          manga: false,
          title: 'X',
          cover: '',
          status: 'watching',
        ),
      );
      await markAnimeCompleted(
        const Media('X', '', id: 102),
        lastEpisodeNumber: 12,
      );
      expect(myList.of(102)?.status, 'completed');

      await myList.set(
        const ListEntry(
          id: 103,
          manga: false,
          title: 'Y',
          cover: '',
          status: 'dropped',
        ),
      );
      await markAnimeCompleted(
        const Media('Y', '', id: 103),
        lastEpisodeNumber: 12,
      );
      expect(myList.of(103)?.status, 'dropped');
    },
  );

  test('repair: already-imported finished title becomes completed '
      'from stored data, unfinished stays watching', () async {
    // As stored by a pre-fix Cloud import: watching + totalUnits +
    // watched set reaching the finale.
    await myList.set(
      const ListEntry(
        id: 104,
        manga: false,
        title: 'Done',
        cover: '',
        status: 'watching',
        totalUnits: 12,
      ),
    );
    await historyStore.markWatchedBulk(104, {1, 2, 12});
    await myList.set(
      const ListEntry(
        id: 105,
        manga: false,
        title: 'Mid',
        cover: '',
        status: 'watching',
        totalUnits: 24,
      ),
    );
    await historyStore.markWatchedBulk(105, {1, 2, 3});

    expect(await repairImportedCompletedStatuses(), 1);
    expect(myList.of(104)?.status, 'completed');
    expect(myList.of(105)?.status, 'watching');
    // Idempotent: a second pass repairs nothing.
    expect(await repairImportedCompletedStatuses(), 0);
  });
}
