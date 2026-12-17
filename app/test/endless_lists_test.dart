// Endless-list guarantees: dedupe within/across pages, library
// poster backfill persisted, synopsis source/streaming notes stripped.
import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Media _m(int id) => Media('Work $id', 'https://img/$id.jpg', id: id);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Feed dedupes within a page and across pages, ends honestly',
      () async {
    final feed = Feed('POPULARITY_DESC', per: 3);
    final pages = <int, List<Media>>{
      1: [_m(1), _m(1), _m(2)],
      2: [_m(2), _m(3)],
    };
    feed.loaderOverride = (page) async => pages[page] ?? const [];
    await feed.more();
    expect(feed.items.value.map((m) => m.id), [1, 2]);
    expect(feed.ended.value, isFalse);
    await feed.more();
    expect(feed.items.value.map((m) => m.id), [1, 2, 3]);
    expect(feed.ended.value, isTrue);
  });

  test('Feed failure is retryable, not an end', () async {
    final feed = Feed('POPULARITY_DESC', per: 2);
    var calls = 0;
    feed.loaderOverride = (page) async {
      calls++;
      if (calls == 1) throw StateError('down');
      return [_m(1)];
    };
    await feed.more();
    expect(feed.failed.value, isTrue);
    expect(feed.ended.value, isFalse);
    await feed.more();
    expect(feed.failed.value, isFalse);
    expect(feed.items.value.map((m) => m.id), [1]);
  });

  test('library poster backfill fills and persists', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final list = MyList(prefs);
    await list.set(
      const ListEntry(
        id: 7,
        manga: true,
        title: 'TBATE',
        cover: '',
        status: 'reading',
      ),
    );
    final filled = await list.backfillCovers(
      (ids) async => {7: 'https://img/tbate.jpg'},
    );
    expect(filled, 1);
    expect(list.of(7)!.cover, 'https://img/tbate.jpg');
    // A fresh store over the same prefs sees the persisted poster.
    final reloaded = MyList(prefs);
    await reloaded.load();
    expect(reloaded.of(7)!.cover, 'https://img/tbate.jpg');
  });

  test('synopsis notes are stripped, story kept', () {
    const raw = 'A hero rises in a ruined world. (Source: Tapas, edited)\n'
        '\n'
        'Note: The series is streaming on a platform.\n'
        'New episodes arrive weekly.\n'
        '\n'
        'Source: Some Publisher';
    final out = AniListSource.stripSynopsisNotes(raw);
    expect(out, contains('hero rises'));
    expect(out, isNot(contains('Tapas')));
    expect(out, isNot(contains('streaming')));
    expect(out, isNot(contains('weekly')));
    expect(out, isNot(contains('Publisher')));
  });
}
