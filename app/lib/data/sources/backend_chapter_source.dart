import '../api/api_client.dart';
import '../api/backend_client.dart';
import '../models.dart';
import '../typed_models.dart';
import 'chapter_source.dart';

/// [ChapterSource] backed by the own backend (animemanga-backend) instead of
/// talking to MangaDex directly. Used when a backend URL is configured; see
/// [BackendClient] and the wiring in app_state.dart.
///
/// Ids are per-provider, so work and chapter ids encode the provider:
/// `provider|id`. Callers only ever pass these ids back; they never parse them.
class BackendChapterSource implements ChapterSource {
  BackendChapterSource(this._backend);
  final BackendClient _backend;

  /// Title per work id, from the last [findWork] call for that work.
  /// [chapters] passes it as `manga_title` so the backend can fall back to
  /// another provider when the first one is down or has no Arabic chapters.
  /// It is only used for fallback; the primary provider needs no title.
  /// Keyed by work id (not one shared field) so two lookups for different
  /// titles running at once cannot hand each other the wrong title.
  final Map<String, String> _titles = {};

  /// (manga title, chapter number) per encoded chapter id, from the last
  /// [chapters] call that listed it. [pages] sends both so the backend
  /// can fail over at page level to another Arabic provider.
  final Map<String, (String, String)> _chapterKeys = {};

  /// Language the last [chapters] call actually served: 'ar' when only
  /// Arabic chapters exist, 'en' when only English do, 'mixed' when the
  /// list merges both (see [chapters]).
  String _servedLang = 'ar';

  @override
  String get lastServedLang => _servedLang;

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), '');

  static String _encode(String provider, String id) => '$provider|$id';

  static String _providerOf(String encoded) => encoded.split('|').first;

  static String _idOf(String encoded) => encoded.substring(encoded.indexOf('|') + 1);

  @override
  Future<MangaWork?> findWork(String title) async {
    final results = await _backend.searchManga(title);
    final want = _norm(title);
    for (final r in results) {
      final m = r as Map<String, dynamic>;
      if (_norm('${m['title']}') == want) {
        final work = MangaWork(
            id: _encode('${m['provider']}', '${m['id']}'), title: title, cover: '${m['cover'] ?? ''}');
        _titles[work.id] = title;
        return work;
      }
    }
    // No exact match: never open a different manga by mistake. Same rule as
    // MangaDexSource.findManga.
    return null;
  }

  @override
  Future<List<Chapter>> chapters(String workId) async {
    // Arabic AND English, merged — never one language's partial list
    // presented as the whole series. MangaDex Arabic coverage is patchy
    // per title: One Piece has 148 Arabic chapters, but only 682–1145
    // (nothing before 682), while English has chapters 1–4 and 1148–1201.
    // The old code returned Arabic alone whenever any Arabic existed, so
    // the list started at chapter 682 with no way to see the rest and no
    // hint that it was partial. Both lists are fetched (a 404 for a
    // language means "no chapters in that language", not a failure), then
    // merged, de-duplicated per language (the backend repeats a chapter
    // number when several groups uploaded it) and sorted by chapter
    // number, Arabic first when both languages have the same number, so
    // a continuation lookup for that number opens the Arabic chapter.
    // Both languages in parallel: fetched sequentially they added a full
    // backend round-trip (~seconds on a cold/free-tier backend) to every
    // chapter-list open before the first page could even be requested.
    // Same merge and same surfaced error as the sequential version: when
    // neither language yields chapters, the English failure wins, else
    // the Arabic one (the old code overwrote _lastError ar-then-en).
    final results = await Future.wait([
      _chaptersIn(workId, 'ar'),
      _chaptersIn(workId, 'en'),
    ]);
    final (ar, arError) = results[0];
    final (en, enError) = results[1];
    if (ar == null && en == null) {
      // Neither language has chapters: surface the English 404, the same
      // failure the old ar→en fallback surfaced.
      throw enError ?? arError ?? ApiException("no chapters for this title", status: 404);
    }
    final merged = <Chapter>[...(ar ?? const <Chapter>[]), ...(en ?? const <Chapter>[])];
    // One global order, not Arabic-then-English: chapter numbers ascend
    // across languages (One Piece: en 1–4, ar 682–1145, en 1148–1201), so
    // prev/next and the continuation lookup walk the series in order.
    merged.sort(_byNumberThenArabic);
    _servedLang = (ar != null && ar.isNotEmpty) && (en != null && en.isNotEmpty)
        ? 'mixed'
        : (ar != null && ar.isNotEmpty ? 'ar' : 'en');
    return merged;
  }

  /// Chapters in one language, or null when the backend has none (404).
  /// A non-404 failure is returned alongside the null (not shared state,
  /// so the parallel ar/en fetches cannot overwrite each other's error)
  /// and is surfaced only when the other language also yielded nothing;
  /// otherwise the available language is still shown.
  Future<(List<Chapter>?, ApiException?)> _chaptersIn(String workId, String lang) async {
    Map<String, dynamic> j;
    try {
      j = await _backend.mangaChapters(_providerOf(workId), _idOf(workId),
          lang: lang, mangaTitle: _titles[workId]);
    } on ApiException catch (e) {
      if (e.status == 404) return (null, null);
      return (null, e);
    }
    // The backend may have fallen back: chapter ids use the provider that
    // actually served, so pages resolve against the right source.
    final usedProvider = '${j['provider']}';
    final seen = <String>{};
    final out = <Chapter>[];
    for (final c in j['chapters'] as List) {
      final m = c as Map<String, dynamic>;
      final number = '${m['chapter_number']}';
      // Same chapter uploaded twice (two groups): keep the first.
      if (!seen.add(number)) continue;
      final encoded = _encode(usedProvider, '${m['id']}');
      final title = _titles[workId];
      if (title != null) _chapterKeys[encoded] = (title, number);
      out.add(Chapter(
        encoded,
        number,
        '${m['title'] ?? ''}',
        0, // the backend returns no page count; pages load lazily in the reader.
        language: lang,
      ));
    }
    out.sort(_byNumberThenArabic);
    return (out, null);
  }

  /// Ascending chapter number; Arabic before English on the same number.
  /// Non-numeric numbers sort last.
  static int _byNumberThenArabic(Chapter a, Chapter b) {
    final na = double.tryParse(a.number) ?? double.infinity;
    final nb = double.tryParse(b.number) ?? double.infinity;
    if (na != nb) return na.compareTo(nb);
    if (a.language == b.language) return 0;
    return a.language == 'ar' ? -1 : 1;
  }

  @override
  Future<List<ChapterPage>> pages(
    String chapterId, {
    String? title,
    String? chapterNumber,
  }) async {
    final remembered = _chapterKeys[chapterId];
    final j = await _backend.mangaPages(
      _providerOf(chapterId),
      _idOf(chapterId),
      mangaTitle: title ?? remembered?.$1,
      chapterNumber: chapterNumber ?? remembered?.$2,
    );
    final headers = Map<String, String>.from((j['headers'] as Map?) ?? {});
    final pages = j['pages'] as List;
    return [
      for (var i = 0; i < pages.length; i++) ChapterPage(index: i, url: '${pages[i]}', headers: headers),
    ];
  }
}
