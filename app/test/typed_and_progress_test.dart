import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/data/reading_progress.dart';
import 'package:anivio/data/repositories/manga_repository.dart';
import 'package:anivio/data/sources/chapter_source.dart';

void main() {
  test('typed models convert from existing Media and Detail', () {
    const m = Media('Title', 'c.jpg', id: 7, year: 2020, episodes: 12);
    final s = m.toSummary();
    expect(s.id, '7');
    expect(s.title, 'Title');
    final d = const Detail('syn', ['Action'], 3).toDetails(m);
    expect(d.episodes.map((e) => e.number), [1, 2, 3]);
    expect(d.summary.episodes, 12);
    final u = UserProfile.fromRow({'id': 'u1', 'username': 'kai', 'display_name': 'Kai', 'avatar_url': 'p02', 'locale': 'en'});
    expect(u.username, 'kai');
    expect(u.avatar, 'p02');
  });

  test('reading progress persists and restores per title', () async {
    SharedPreferences.setMockInitialValues({});
    final store = ReadingProgressStore(await SharedPreferences.getInstance());
    expect(await store.load(1), isNull);
    await store.save(1, const ReadingPosition('ch-9', '9', 0.42));
    await store.save(2, const ReadingPosition('x', '1', 5)); // clamped
    final a = await store.load(1);
    expect(a!.chapterId, 'ch-9');
    expect(a.chapterNumber, '9');
    expect(a.scrollFraction, closeTo(0.42, 1e-9));
    expect((await store.load(2))!.scrollFraction, 1.0);
    await store.clear(1);
    expect(await store.load(1), isNull);
  });

  test('MangaRepository reads through the ChapterSource interface', () async {
    final repo = MangaRepository(MockChapterSource(chapterCount: 2, pagesPerChapter: 3));
    final ch = await repo.chaptersFor('Any');
    expect(ch.length, 2);
    final pages = await repo.pages(ch.first.id);
    expect(pages.map((p) => p.index), [0, 1, 2]);
    expect(pages.first.url, startsWith('mock://'));
  });
}
