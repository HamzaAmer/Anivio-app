import '../api/api_client.dart' show ApiException;
import '../models.dart';
import '../sources/chapter_source.dart';
import '../typed_models.dart';

/// Manga reading goes through a [ChapterSource] (own backend when configured,
/// MangaDex direct otherwise). Errors propagate so the
/// reader can tell "no chapters" from "request failed".
///
/// When a [fallback] source is given (direct MangaDex when the backend is
/// configured), a title the backend cannot match is looked up on the
/// fallback instead, and a failed backend chapter fetch is retried there
/// too. The backend search only returns each manga's primary title, so
/// AniList names that only exist as MangaDex alternative titles (e.g.
/// "Solo Leveling", "Attack on Titan", "My Hero Academia") never match on
/// the backend; the fallback checks main + alternative titles exactly, so
/// it still never opens a different manga by mistake. Chapter ids tell the
/// two sources apart (backend ids are `provider|id`, direct ids are bare),
/// so [pages] routes to the source that served the chapter.
class MangaRepository {
  MangaRepository(this._source, {ChapterSource? fallback})
    : _fallback = fallback;
  final ChapterSource _source;
  final ChapterSource? _fallback;

  /// Language the last [chaptersFor] call actually served: 'ar', 'en',
  /// or 'mixed' when Arabic and English chapters were merged.
  /// The reader shows a note when chapters fell back to English, and a
  /// language filter + per-chapter language badges when mixed.
  String lastChaptersLang = 'ar';

  /// How many chapters of the last [chaptersFor] result are in each
  /// language (keys 'ar' / 'en'). Empty before the first load.
  Map<String, int> lastChapterLangCounts = const {};

  /// Whether the last [chaptersFor] list is the full union (see
  /// [ChapterSource.lastComplete]). A partial list is shown now but
  /// must not be cached as final or read as "chapters missing".
  bool lastChaptersComplete = true;

  Future<List<Chapter>> chaptersFor(
    String title, {
    bool forceRefresh = false,
    bool arabicOnly = false,
  }) async {
    Object? primaryError;
    try {
      final w = await _source.findWork(title);
      if (w != null) {
        final ch = await _source.chapters(
          w.id,
          forceRefresh: forceRefresh,
          arabicOnly: arabicOnly,
        );
        lastChaptersLang = _source.lastServedLang;
        lastChapterLangCounts = _countLangs(ch);
        lastChaptersComplete = _source.lastComplete;
        return ch;
      }
    } catch (e) {
      primaryError = e;
    }
    final fb = _fallback;
    if (fb != null) {
      try {
        final fw = await fb.findWork(title);
        if (fw != null) {
          final ch = await fb.chapters(
            fw.id,
            forceRefresh: forceRefresh,
            arabicOnly: arabicOnly,
          );
          lastChaptersLang = fb.lastServedLang;
          lastChapterLangCounts = _countLangs(ch);
          lastChaptersComplete = fb.lastComplete;
          return ch;
        }
      } catch (e) {
        // The fallback was actually asked and failed: that is a
        // failure to retry, never an honest "no Arabic chapters".
        // Swallowing it into [] is what showed «لا فصول عربية لهذا
        // العمل بعد» for One Piece on first open (2026-12-17) when
        // the backend search missed and MangaDex direct timed out.
        // A primary 404 ("no chapters on any source") does not
        // outrank a fallback transport failure either.
        if (primaryError == null ||
            (primaryError is ApiException && primaryError.status == 404)) {
          rethrow;
        }
      }
    }
    if (primaryError != null) throw primaryError;
    return <Chapter>[];
  }

  /// Chapters whose language the source did not report ('') count under
  /// neither language; the reader then treats the list as single-language.
  static Map<String, int> _countLangs(List<Chapter> ch) {
    final counts = <String, int>{};
    for (final c in ch) {
      if (c.language.isEmpty) continue;
      counts[c.language] = (counts[c.language] ?? 0) + 1;
    }
    return counts;
  }

  Future<List<ChapterPage>> pages(
    String chapterId, {
    String? title,
    String? chapterNumber,
  }) {
    // Backend chapter ids are `provider|id`; direct MangaDex ids are bare.
    final fallback = _fallback;
    if (!chapterId.contains('|') && fallback != null) {
      return fallback.pages(
        chapterId,
        title: title,
        chapterNumber: chapterNumber,
      );
    }
    return _source.pages(chapterId, title: title, chapterNumber: chapterNumber);
  }
}
