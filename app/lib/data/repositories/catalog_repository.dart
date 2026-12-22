import '../api/api_client.dart';
import '../mock/mock_data.dart';
import '../models.dart';
import '../sources/anilist_source.dart';
import '../search_merge.dart' show isSyntheticWorkId;
import '../sources/jikan_source.dart';

abstract class CatalogRepository {
  Future<CatalogSnapshot> load();
  Future<Detail> detail(int id, {bool manga = false});
  Future<List<Media>> page(
    String sort, {
    String type,
    String? country,
    int page,
    int per,
  });
  Future<List<Media>> search(String q);
  Future<List<AiredEpisode>> aired({int page, int per});
}

/// AniList first. Jikan only when AniList fails, and the snapshot says so.
/// If both fail this throws, it never returns invented data.
class LiveCatalogRepository implements CatalogRepository {
  LiveCatalogRepository(ApiClient api)
    : _anilist = AniListSource(api),
      _jikan = JikanSource(api);
  final AniListSource _anilist;
  final JikanSource _jikan;

  @override
  Future<CatalogSnapshot> load() async {
    try {
      final r = await Future.wait([
        _anilist.list('TRENDING_DESC', per: 10),
        _anilist.list('POPULARITY_DESC', per: 18),
      ]);
      return CatalogSnapshot(
        trending: r[0],
        popular: r[1],
        source: CatalogSource.anilist,
      );
    } on ApiException {
      final r = await Future.wait([
        _jikan.top(airing: true, limit: 10),
        _jikan.top(airing: false, limit: 18),
      ]);
      return CatalogSnapshot(
        trending: r[0],
        popular: r[1],
        source: CatalogSource.jikan,
      );
    }
  }

  @override
  Future<List<Media>> page(
    String sort, {
    String type = 'ANIME',
    String? country,
    int page = 1,
    int per = 18,
  }) => _anilist.list(sort, type: type, per: per, page: page, country: country);

  @override
  Future<List<Media>> search(String q) => _anilist.search(q);

  @override
  Future<List<AiredEpisode>> aired({int page = 1, int per = 20}) =>
      _anilist.aired(page: page, per: per);

  @override
  Future<Detail> detail(int id, {bool manga = false}) {
    // A synthetic backend-only id is neither AniList nor MAL;
    // title-based details handle it, never a catalog lookup.
    if (isSyntheticWorkId(id)) {
      throw ApiException('ما وصلت بيانات. حاول مرة ثانية.');
    }
    return id < 0 ? _jikan.detail(id) : _anilist.detail(id, manga: manga);
  }
}

/// Only used with --dart-define=USE_MOCK=true.
class MockCatalogRepository implements CatalogRepository {
  @override
  Future<List<AiredEpisode>> aired({int page = 1, int per = 20}) async =>
      const [];
  @override
  Future<CatalogSnapshot> load() async => const CatalogSnapshot(
    trending: MockData.trending,
    popular: MockData.popular,
    source: CatalogSource.mock,
  );
  @override
  Future<Detail> detail(int id, {bool manga = false}) async => MockData.detail;
  @override
  Future<List<Media>> search(String q) async => [
    for (final m in [...MockData.trending, ...MockData.popular])
      if (m.name.toLowerCase().contains(q.toLowerCase())) m,
  ];
  @override
  Future<List<Media>> page(
    String sort, {
    String type = 'ANIME',
    String? country,
    int page = 1,
    int per = 18,
  }) async => const [];
}
