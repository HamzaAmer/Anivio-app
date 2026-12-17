// Eye mark-as-watched/read toggles both directions (device bug 21).
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/history_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('episode eye: mark, unmark, re-mark persist', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = HistoryStore(prefs);
    await store.load();

    await store.setWatched(7, 3, true, title: 'Show');
    expect(store.isWatched(7, 3), isTrue);
    expect(store.isUnwatched(7, 3), isFalse);

    await store.setWatched(7, 3, false);
    expect(store.isWatched(7, 3), isFalse);
    expect(store.isUnwatched(7, 3), isTrue);
    // Consistent with chapters: the dated event goes too. The seen
    // count is the exact watched set — a resume pointer at episode
    // 5 must not resurrect episodes 1..5 as watched.
    expect(store.events.where((e) => !e.manga && e.mediaId == 7), isEmpty);
    expect(store.seenEpisodeCount(7), 0);
    expect(store.highestWatched(7), 0);

    // Persisted across a fresh store.
    final store2 = HistoryStore(prefs);
    await store2.load();
    expect(store2.isUnwatched(7, 3), isTrue);

    await store2.setWatched(7, 3, true, title: 'Show');
    expect(store2.isWatched(7, 3), isTrue);
    expect(store2.isUnwatched(7, 3), isFalse);
    expect(store2.seenEpisodeCount(7), 1);
    expect(store2.highestWatched(7), 3);
    // Marking episode 3 never marks the following episodes.
    expect(store2.isWatched(7, 4), isFalse);
    expect(store2.isWatched(7, 5), isFalse);
  });

  test('chapter eye: mark, unmark removes record, re-mark', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final store = HistoryStore(prefs);
    await store.load();

    await store.setRead(9, 201, true, title: 'Solo Leveling');
    expect(store.isRead(9, 201), isTrue);
    expect(store.readOf(9), contains(201));

    await store.setRead(9, 201, false);
    expect(store.isRead(9, 201), isFalse);
    expect(store.readOf(9), isNot(contains(201)));
    expect(store.events.where((e) => e.manga && e.mediaId == 9), isEmpty);

    final store2 = HistoryStore(prefs);
    await store2.load();
    expect(store2.isRead(9, 201), isFalse);

    await store2.setRead(9, 201, true, title: 'Solo Leveling');
    expect(store2.isRead(9, 201), isTrue);
  });
}
