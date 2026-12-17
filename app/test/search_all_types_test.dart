// Search completeness (device bug 25): «The beginning after the»
// returned only anime; the TBATE manhwa must appear too.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/sources/anilist_source.dart';

Map<String, dynamic> _node(
  int id,
  String type,
  String country, {
  String title = 'The Beginning After the End',
}) => {
  'id': id,
  'type': type,
  'countryOfOrigin': country,
  'title': {'romaji': title, 'english': null},
  'coverImage': {'large': 'https://img/$id.jpg', 'medium': null},
  'synonyms': <String>[],
  'genres': <String>[],
};

void main() {
  test('search queries ANIME and MANGA and merges both', () async {
    final types = <String>[];
    final client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      final vars = body['variables'] as Map<String, dynamic>;
      types.add('${vars['type']}');
      final media = vars['type'] == 'ANIME'
          // identical title+type rows are duplicates and dedupe.
          ? [
              _node(1, 'ANIME', 'JP'),
              _node(
                2,
                'ANIME',
                'JP',
                title: 'The Beginning After the End Season 2',
              ),
            ]
          : [_node(3, 'MANGA', 'KR')]; // the TBATE manhwa
      return http.Response(
        jsonEncode({
          'data': {
            'Page': {'media': media},
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final source = AniListSource(ApiClient(client: client));
    final results = await source.search('The beginning after the');
    expect(types, containsAll(['ANIME', 'MANGA']));
    expect(results.map((m) => m.id), containsAll([1, 2, 3]));
    final manhwa = results.firstWhere((m) => m.id == 3);
    expect(manhwa.manga, isTrue);
    expect(manhwa.country, 'KR');
  });

  test('genreCollection fetches AniList genres', () async {
    final client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      expect(body['query'], contains('GenreCollection'));
      return http.Response(
        jsonEncode({
          'data': {
            'GenreCollection': ['Action', 'Mahou Shoujo', 'Psychological'],
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final source = AniListSource(ApiClient(client: client));
    expect(await source.genreCollection(), [
      'Action',
      'Mahou Shoujo',
      'Psychological',
    ]);
  });
}
