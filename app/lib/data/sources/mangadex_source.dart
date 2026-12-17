import '../api/api_client.dart';
import '../models.dart';

/// MangaDex public API. Only chapters hosted on MangaDex are listed
/// (chapters that point to an external publisher site are skipped).
/// MangaDex hosts user uploads, so licence status differs per title.
class MangaDexSource {
  MangaDexSource(this._api);
  final ApiClient _api;
  static const _api0 = 'https://api.mangadex.org';
  static const _rating = 'contentRating[]=safe&contentRating[]=suggestive';

  /// Language the last [chapters] call actually served: 'ar', 'en', or
  /// 'mixed' when the list merges Arabic and English chapters.
  String lastServedLang = 'en';

  static String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), '');

  /// Only an exact title match (main or alternative title) counts. A fuzzy first hit
  /// would open a different manga, so no match means no chapters.
  Future<String?> findManga(String title) async {
    final j = await _api.getJson(
        '$_api0/manga?title=${Uri.encodeQueryComponent(title)}&limit=10&$_rating');
    final want = _norm(title);
    for (final m in j['data'] as List) {
      final a = m['attributes'];
      final names = <String>[
        for (final v in (a['title'] as Map).values) '$v',
        for (final alt in (a['altTitles'] as List? ?? []))
          for (final v in (alt as Map).values) '$v',
      ];
      if (names.any((n) => _norm(n) == want)) return m['id'] as String;
    }
    return null;
  }

  /// Arabic and English chapters merged, de-duplicated per language and
  /// sorted by chapter number (Arabic first on the same number). The old
  /// code returned Arabic alone whenever any Arabic existed, so a title
  /// whose Arabic scanlations only cover part of the series (One Piece:
  /// Arabic 682–1145) showed that partial list as if it were complete,
  /// with no way to see the English chapters that fill the gaps. The
  /// backend itself paginates fully (limit=100 + offset until total), so
  /// no page cap is applied here; the cap that existed was in [_feed]
  /// below, now fixed to page through all results too.
  Future<List<Chapter>> chapters(String mangaId) async {
    final ar = await _feed(mangaId, 'ar');
    final en = await _feed(mangaId, 'en');
    final merged = <Chapter>[...ar, ...en];
    merged.sort(_byNumberThenArabic);
    lastServedLang = ar.isNotEmpty && en.isNotEmpty
        ? 'mixed'
        : (ar.isNotEmpty ? 'ar' : 'en');
    return merged;
  }

  static int _byNumberThenArabic(Chapter a, Chapter b) {
    final na = double.tryParse(a.number) ?? double.infinity;
    final nb = double.tryParse(b.number) ?? double.infinity;
    if (na != nb) return na.compareTo(nb);
    if (a.language == b.language) return 0;
    return a.language == 'ar' ? -1 : 1;
  }

  Future<List<Chapter>> _feed(String mangaId, String lang) async {
    final out = <Chapter>[];
    final seen = <String>{};
    var offset = 0;
    while (true) {
      final j = await _api.getJson('$_api0/manga/$mangaId/feed?translatedLanguage[]=$lang&limit=100'
          '&offset=$offset&includeExternalUrl=0&order[chapter]=asc&$_rating');
      final total = (j['total'] as num?)?.toInt() ?? 0;
      final data = j['data'] as List;
      if (data.isEmpty) break;
      for (final c in data) {
        final a = c['attributes'];
        final pages = (a['pages'] ?? 0) as int;
        final num = (a['chapter'] ?? '') as String;
        if (a['externalUrl'] != null || pages == 0 || !seen.add(num)) continue;
        out.add(Chapter(c['id'] as String, num, (a['title'] ?? '') as String, pages, language: lang));
      }
      offset += data.length;
      if (offset >= total) break;
    }
    return out;
  }

  Future<List<String>> pages(String chapterId) async {
    final j = await _api.getJson('$_api0/at-home/server/$chapterId');
    final base = j['baseUrl'] as String;
    final ch = j['chapter'];
    return [for (final f in ch['dataSaver'] as List) '$base/data-saver/${ch['hash']}/$f'];
  }
}
