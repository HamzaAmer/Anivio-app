import '../models.dart';
import '../typed_models.dart';
import 'mangadex_source.dart';

/// Where the reader gets chapters and pages. The reader only knows this interface.
/// The default implementation is MangaDex (official public API) when no backend
/// is configured; with a backend URL set, the backend-backed implementation
/// is used instead (see app_state.dart).
abstract class ChapterSource {
  Future<MangaWork?> findWork(String title);
  /// [forceRefresh] (sakura pull-to-refresh) asks past every cache;
  /// sources without a cache layer ignore it.
  Future<List<Chapter>> chapters(String workId, {bool forceRefresh = false});

  /// Pages of one chapter. [title] + [chapterNumber] identify the same
  /// chapter across providers so a backend source can fail over at page
  /// level; sources with one provider ignore them.
  Future<List<ChapterPage>> pages(
    String chapterId, {
    String? title,
    String? chapterNumber,
  });

  /// Language the last [chapters] call actually served: 'ar', 'en', or
  /// 'mixed' when the list merges Arabic and English chapters (see
  /// [BackendChapterSource] / [MangaDexSource]). Sources that always serve
  /// one language leave the default.
  String get lastServedLang => 'en';
}

class MangaDexChapterSource implements ChapterSource {
  MangaDexChapterSource(this._dex);
  final MangaDexSource _dex;

  @override
  String get lastServedLang => _dex.lastServedLang;

  @override
  Future<MangaWork?> findWork(String title) async {
    final id = await _dex.findManga(title);
    return id == null ? null : MangaWork(id: id, title: title);
  }

  @override
  Future<List<Chapter>> chapters(String workId, {bool forceRefresh = false}) =>
      _dex.chapters(workId);

  @override
  Future<List<ChapterPage>> pages(String chapterId, {String? title, String? chapterNumber}) async {
    final urls = await _dex.pages(chapterId);
    return [for (var i = 0; i < urls.length; i++) ChapterPage(index: i, url: urls[i])];
  }
}

/// For tests and demos only. Never the default.
class MockChapterSource implements ChapterSource {
  MockChapterSource({this.chapterCount = 3, this.pagesPerChapter = 2});
  final int chapterCount, pagesPerChapter;

  @override
  String get lastServedLang => 'en';

  @override
  Future<MangaWork?> findWork(String title) async => MangaWork(id: 'mock', title: title);

  @override
  Future<List<Chapter>> chapters(String workId, {bool forceRefresh = false}) async =>
      [for (var i = 1; i <= chapterCount; i++) Chapter('mock-ch-$i', '$i', 'Chapter $i', pagesPerChapter)];

  @override
  Future<List<ChapterPage>> pages(String chapterId, {String? title, String? chapterNumber}) async =>
      [for (var i = 0; i < pagesPerChapter; i++) ChapterPage(index: i, url: 'mock://$chapterId/$i')];
}
