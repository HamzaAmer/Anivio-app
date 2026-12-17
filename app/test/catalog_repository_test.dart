import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/repositories/catalog_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _anilist = {
  'data': {
    'Page': {
      'media': [
        {
          'id': 1,
          'title': {'english': 'Alpha', 'romaji': 'Alpha'},
          'averageScore': 80,
          'seasonYear': 2024,
          'episodes': 12,
          'chapters': null,
          'bannerImage': null,
          'coverImage': {'large': 'http://x/a.jpg'},
        }
      ]
    }
  }
};

const _jikan = {
  'data': [
    {
      'mal_id': 5,
      'title': 'Beta',
      'title_english': null,
      'score': 7.5,
      'year': 2020,
      'episodes': 24,
      'images': {'jpg': {'large_image_url': 'http://x/b.jpg'}},
    }
  ]
};

http.Response _json(Object o, [int code = 200]) => http.Response(jsonEncode(o), code);

void main() {
  test('uses AniList when it answers', () async {
    final repo = LiveCatalogRepository(ApiClient(
        client: MockClient((r) async => r.url.host.contains('anilist') ? _json(_anilist) : _json({}, 500))));
    final s = await repo.load();
    expect(s.source, CatalogSource.anilist);
    expect(s.trending.first.name, 'Alpha');
  });

  test('falls back to Jikan and says so', () async {
    final repo = LiveCatalogRepository(ApiClient(
        client: MockClient((r) async => r.url.host.contains('anilist') ? _json({}, 429) : _json(_jikan))));
    final s = await repo.load();
    expect(s.source, CatalogSource.jikan);
    expect(s.popular.first.id, -5);
    expect(s.popular.first.name, 'Beta');
  });

  test('throws when both fail, no invented data', () async {
    final repo = LiveCatalogRepository(ApiClient(client: MockClient((r) async => _json({}, 500))));
    expect(repo.load(), throwsA(isA<ApiException>()));
  });
}
