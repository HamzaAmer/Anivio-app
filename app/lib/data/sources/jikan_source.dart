import '../api/api_client.dart';
import '../models.dart';

/// Jikan (open MyAnimeList data). Ids are negative MAL ids so they never
/// clash with AniList ids.
class JikanSource {
  JikanSource(this._api);
  final ApiClient _api;
  static const _base = 'https://api.jikan.moe/v4';

  Future<List<Media>> top({required bool airing, int limit = 18}) async {
    final q = airing ? 'filter=airing&' : '';
    final j = await _api.getJson('$_base/top/anime?${q}limit=$limit&sfw=true');
    return [
      for (final m in j['data'] as List)
        Media(
          (m['title_english'] ?? m['title'] ?? '') as String,
          (m['images']?['jpg']?['large_image_url'] ?? '') as String,
          meta: m['score'] == null
              ? ''
              : (m['score'] as num).toStringAsFixed(1),
          id: -(m['mal_id'] as int),
          year: m['year'] as int?,
          episodes: m['episodes'] as int?,
        ),
    ];
  }

  Future<Detail> detail(int negId) async {
    final j = (await _api.getJson('$_base/anime/${-negId}'))['data'];
    return Detail(
      ((j['synopsis'] ?? '') as String).replaceAll(RegExp(r'\s+'), ' ').trim(),
      [for (final g in (j['genres'] as List? ?? [])) g['name'] as String],
      (j['episodes'] ?? 0) as int,
    );
  }
}
