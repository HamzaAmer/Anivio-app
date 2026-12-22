import '../api/api_client.dart';
import '../continuation.dart';

/// Mangainfo (mangainfo.com/api) — free, no key, 60 requests/minute per
/// address. `GET /api/v1/series/{series}/anime` returns the chapters each
/// season or film adapts and the chapter + volume to read on from, limited
/// to ranges an editor checked; 404 for a series without them. Series are
/// found by exact title match only, so a search never resolves to a
/// different series by mistake. Credit: "Data: Mangainfo".
class MangainfoSource implements AnimeBreakpointLookup {
  MangainfoSource(this._api);
  final ApiClient _api;
  static const _base = 'https://mangainfo.com/api/v1';

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), '');

  @override
  Future<MangainfoAnime?> animeForTitle(String title) async {
    final slug = await _findSlug(title);
    if (slug == null) return null;
    try {
      final j = await _api.getJson('$_base/series/$slug/anime');
      return MangainfoAnime.fromJson(slug, j as Map<String, dynamic>);
    } on ApiException catch (e) {
      // No checked ranges for this series.
      if (e.status == 404) return null;
      rethrow;
    }
  }

  /// The series slug for an exact title match (main, English, romaji or
  /// alternative title). Null when nothing matches exactly.
  Future<String?> _findSlug(String title) async {
    final j = await _api.getJson(
      '$_base/series?q=${Uri.encodeQueryComponent(title)}',
    );
    final want = _norm(title);
    for (final s in ((j as Map)['data'] as List? ?? [])) {
      final m = s as Map<String, dynamic>;
      final titles = m['titles'] as Map? ?? {};
      final names = <String>[
        '${m['title'] ?? ''}',
        '${titles['english'] ?? ''}',
        '${titles['romaji'] ?? ''}',
        for (final o in (titles['other'] as List? ?? [])) '$o',
      ];
      if (names.any((n) => n.isNotEmpty && _norm(n) == want)) {
        return m['slug'] as String;
      }
    }
    return null;
  }
}
