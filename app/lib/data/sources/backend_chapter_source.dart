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

  bool _complete = true;

  @override
  bool get lastComplete => _complete;

  /// Letters/digits of every script survive: the old [a-z0-9 + Arabic]
  /// strip turned the alt title "ONE PIECE学園" (One Piece Academy)
  /// into "onepiece", an exact match for the wrong work.
  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');

  static String _encode(String provider, String id) => '$provider|$id';

  static String _providerOf(String encoded) => encoded.split('|').first;

  static String _idOf(String encoded) =>
      encoded.substring(encoded.indexOf('|') + 1);

  @override
  Future<MangaWork?> findWork(String title) async {
    final results = await _backend.searchManga(title);
    final want = _norm(title);
    MangaWork? workOf(Map<String, dynamic> m) {
      final work = MangaWork(
        id: _encode('${m['provider']}', '${m['id']}'),
        title: title,
        cover: '${m['cover'] ?? ''}',
      );
      _titles[work.id] = title;
      return work;
    }

    // Primary-title exact first.
    for (final r in results) {
      final m = r as Map<String, dynamic>;
      if (_norm('${m['title']}') == want) return workOf(m);
    }
    // Then alt-title exact: search dedupe can keep a split/colored
    // entry whose alt titles carry the asked name while the exact
    // entry collapsed into it (One Piece, 2026-12-17). Chapters are
    // gathered by title across every source either way, so this
    // entry still yields the full Arabic union — while returning
    // null here sent the app to a slow partial fallback that read
    // as «لا فصول عربية». Exact alt only; never fuzzy.
    for (final r in results) {
      final m = r as Map<String, dynamic>;
      final alts = m['alt_titles'];
      if (alts is List && alts.any((a) => _norm('$a') == want)) {
        return workOf(m);
      }
    }
    // No exact match: never open a different manga by mistake. Same rule as
    // MangaDexSource.findManga.
    return null;
  }

  @override
  Future<List<Chapter>> chapters(
    String workId, {
    bool forceRefresh = false,
    bool arabicOnly = false, // backend chapters are Arabic-only already
  }) async {
    // Arabic only (user rule): the backend forces lang=ar under its
    // arabic-only toggle, so the old parallel ar+en fetch ran the
    // same full source fan-out twice and merged duplicates — half
    // the chapter-list wait for nothing. One request; the backend
    // unions every Arabic source's range by chapter number.
    final (ar, arError) = await _chaptersIn(
      workId,
      'ar',
      forceRefresh: forceRefresh,
    );
    if (ar == null) {
      throw arError ?? ApiException("no chapters for this title", status: 404);
    }
    _servedLang = 'ar';
    return ar;
  }

  /// Chapters in one language, or null when the backend has none (404).
  /// A non-404 failure is returned alongside the null (not shared state,
  /// so the parallel ar/en fetches cannot overwrite each other's error)
  /// and is surfaced only when the other language also yielded nothing;
  /// otherwise the available language is still shown.
  Future<(List<Chapter>?, ApiException?)> _chaptersIn(
    String workId,
    String lang, {
    bool forceRefresh = false,
  }) async {
    Map<String, dynamic> j;
    try {
      j = await _backend.mangaChapters(
        _providerOf(workId),
        _idOf(workId),
        lang: lang,
        mangaTitle: _titles[workId],
        forceRefresh: forceRefresh,
      );
    } on ApiException catch (e) {
      if (e.status == 404) return (null, null);
      return (null, e);
    }
    // The backend may have fallen back: chapter ids use the provider that
    // actually served, so pages resolve against the right source.
    final usedProvider = '${j['provider']}';
    // Absent on older backends: their lists were whole-or-nothing.
    _complete = j['complete'] != false;
    final seen = <String>{};
    final out = <Chapter>[];
    for (final c in j['chapters'] as List) {
      final m = c as Map<String, dynamic>;
      final number = '${m['chapter_number']}';
      // Same chapter uploaded twice (two groups): keep the first.
      if (!seen.add(number)) continue;
      // union lists mix sources: each chapter names its own provider
      final encoded = _encode('${m['provider'] ?? usedProvider}', '${m['id']}');
      final title = _titles[workId];
      if (title != null) _chapterKeys[encoded] = (title, number);
      out.add(
        Chapter(
          encoded,
          number,
          '${m['title'] ?? ''}',
          0, // the backend returns no page count; pages load lazily in the reader.
          language: lang,
        ),
      );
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
    // True page dimensions when the backend sends them: a parallel
    // `page_dimensions` list ([{width, height} | null]) keeps old
    // app versions working, since they only read `pages` strings.
    // Object entries in `pages` ({url, width, height}) are accepted
    // too. Until the backend sends either, dimensions stay null and
    // the reader learns them from the decoded image.
    final dims = j['page_dimensions'] as List?;
    (int?, int?) sizeOf(int i, Object? entry) {
      final fromEntry = entry is Map ? entry : null;
      final fromDims = (dims != null && i < dims.length && dims[i] is Map)
          ? dims[i] as Map
          : null;
      final m = fromEntry ?? fromDims;
      final w = (m?['width'] as num?)?.toInt();
      final h = (m?['height'] as num?)?.toInt();
      return (w != null && w > 0 ? w : null, h != null && h > 0 ? h : null);
    }

    return [
      for (var i = 0; i < pages.length; i++)
        ChapterPage(
          index: i,
          url: pages[i] is Map ? '${(pages[i] as Map)['url']}' : '${pages[i]}',
          headers: headers,
          width: sizeOf(i, pages[i]).$1,
          height: sizeOf(i, pages[i]).$2,
        ),
    ];
  }
}
