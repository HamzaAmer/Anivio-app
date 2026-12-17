// Progress marking regression: half of episode 1 must not mark
// episode 1 watched, and completing a unit must never mark the
// following episodes/chapters. Only reaching the completion
// threshold (90%) marks exactly that one unit — anime, manga and
// manhwa (same reader) alike.
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/progress_marking.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('episode threshold', () {
    const duration = Duration(minutes: 24);
    test('half an episode is not completion', () {
      expect(
        episodeReachedCompletion(
          position: const Duration(minutes: 12),
          duration: duration,
        ),
        isFalse,
      );
      expect(
        episodeReachedCompletion(position: Duration.zero, duration: duration),
        isFalse,
      );
    });

    test('89% is not completion, 90% and the end are', () {
      expect(
        episodeReachedCompletion(position: duration * 0.89, duration: duration),
        isFalse,
      );
      expect(
        episodeReachedCompletion(position: duration * 0.90, duration: duration),
        isTrue,
      );
      expect(
        episodeReachedCompletion(position: duration, duration: duration),
        isTrue,
      );
    });

    test('unknown duration never completes', () {
      expect(
        episodeReachedCompletion(
          position: const Duration(minutes: 20),
          duration: Duration.zero,
        ),
        isFalse,
      );
    });
  });

  group('chapter threshold (manga/manhwa)', () {
    test('opening and half-reading are not completion', () {
      expect(chapterReachedCompletion(page: 1, pageCount: 20), isFalse);
      expect(chapterReachedCompletion(page: 10, pageCount: 20), isFalse);
      expect(
        chapterReachedCompletion(page: 1, pageCount: 20, scrollFraction: 0.5),
        isFalse,
      );
    });

    test('90% by page or by scroll completes', () {
      expect(chapterReachedCompletion(page: 18, pageCount: 20), isTrue);
      expect(chapterReachedCompletion(page: 20, pageCount: 20), isTrue);
      expect(
        chapterReachedCompletion(page: 3, pageCount: 20, scrollFraction: 0.92),
        isTrue,
      );
    });

    test('empty chapter never completes', () {
      expect(chapterReachedCompletion(page: 1, pageCount: 0), isFalse);
    });
  });

  group('recordProgress started vs completed', () {
    setUpAll(() async {
      SharedPreferences.setMockInitialValues({});
      await historyStore.load();
    });

    tearDown(() async {
      for (final id in [9101, 9102]) {
        await myList.remove(id);
      }
      lastEpisode.value = {};
    });

    test(
      'starting episode 1 marks nothing; completing it marks only it',
      () async {
        const m = Media('Half Watched', '', id: 9101, episodes: 12);

        // Open / half-watch episode 1: resume pointer + library only.
        await recordProgress(m, manga: false, position: '1');
        expect(lastEpisode.value[9101], 1);
        expect(myList.of(9101)?.status, 'watching');
        expect(historyStore.isWatched(9101, 1), isFalse);
        expect(historyStore.seenEpisodeCount(9101), 0);
        expect(historyStore.highestWatched(9101), 0);
        expect(historyStore.events.where((e) => e.mediaId == 9101), isEmpty);

        // Reach the threshold: exactly episode 1 is marked.
        await recordProgress(m, manga: false, position: '1', completed: true);
        // Player then advances the resume pointer to episode 2 as a
        // started pointer only — episode 2 must stay unmarked.
        await recordProgress(m, manga: false, position: '2');
        expect(lastEpisode.value[9101], 2);
        expect(historyStore.isWatched(9101, 1), isTrue);
        expect(historyStore.isWatched(9101, 2), isFalse);
        expect(historyStore.isWatched(9101, 3), isFalse);
        expect(historyStore.seenEpisodeCount(9101), 1);
        expect(historyStore.highestWatched(9101), 1);
      },
    );

    test(
      'starting a chapter marks nothing; completing it marks only it',
      () async {
        const m = Media('Half Read', '', id: 9102, manga: true, chapters: 100);

        await recordProgress(m, manga: true, position: '1', chapterId: 'c1');
        expect(myList.of(9102)?.status, 'reading');
        expect(historyStore.isRead(9102, 1), isFalse);
        expect(historyStore.highestRead(9102), isNull);

        await recordProgress(
          m,
          manga: true,
          position: '1',
          chapterId: 'c1',
          completed: true,
        );
        expect(historyStore.isRead(9102, 1), isTrue);
        expect(historyStore.isRead(9102, 2), isFalse);
        expect(historyStore.highestRead(9102), 1);
      },
    );
  });
}
