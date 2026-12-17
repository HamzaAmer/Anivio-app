import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/sources/anilist_source.dart';

void main() {
  test('list omits countryOfOrigin when null (AniList returns [] for null)', () async {
    Map<String, dynamic>? vars;
    final client = MockClient((req) async {
      vars = (jsonDecode(req.body) as Map<String, dynamic>)['variables'] as Map<String, dynamic>;
      return http.Response(jsonEncode({'data': {'Page': {'media': []}}}), 200);
    });
    final src = AniListSource(ApiClient(client: client));
    await src.list('TRENDING_DESC');
    expect(vars!.containsKey('country'), isFalse);
    await src.list('POPULARITY_DESC', type: 'MANGA', country: 'KR');
    expect(vars!['country'], 'KR');
  });

  test('aired episodes parse, adult titles are dropped, order is kept', () async {
    final client = MockClient((req) async => http.Response(
        jsonEncode({
          'data': {
            'Page': {
              'airingSchedules': [
                {'airingAt': 2000, 'episode': 9, 'media': {'id': 1, 'isAdult': false, 'title': {'romaji': 'A', 'english': null}, 'coverImage': {'large': 'x'}}},
                {'airingAt': 1900, 'episode': 3, 'media': {'id': 2, 'isAdult': true, 'title': {'romaji': 'B', 'english': null}, 'coverImage': {'large': 'y'}}},
                {'airingAt': 1800, 'episode': 4, 'media': {'id': 3, 'isAdult': false, 'title': {'romaji': 'C', 'english': 'Cee'}, 'coverImage': {'large': 'z'}}},
              ]
            }
          }
        }),
        200));
    final r = await AniListSource(ApiClient(client: client)).aired();
    expect(r.map((e) => '${e.media.name}:${e.episode}').toList(), ['A:9', 'Cee:4']);
  });

  test('season omits genre when null and parses score/genres/date', () async {
    Map<String, dynamic>? vars;
    final client = MockClient((req) async {
      vars = (jsonDecode(req.body) as Map<String, dynamic>)['variables']
          as Map<String, dynamic>;
      return http.Response(
          jsonEncode({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 7,
                    'title': {'romaji': 'R', 'english': 'E'},
                    'averageScore': 87,
                    'genres': ['Action'],
                    'episodes': 12,
                    'seasonYear': 2026,
                    'bannerImage': null,
                    'coverImage': {'large': 'c'},
                    'startDate': {'year': 2026, 'month': 10, 'day': 3},
                  },
                  {
                    'id': 8,
                    'title': {'romaji': 'R2', 'english': null},
                    'averageScore': null,
                    'genres': [],
                    'episodes': null,
                    'seasonYear': 2026,
                    'bannerImage': null,
                    'coverImage': {'large': 'c2'},
                    'startDate': {'year': 2026, 'month': null, 'day': null},
                  },
                ]
              }
            }
          }),
          200);
    });
    final src = AniListSource(ApiClient(client: client));
    final r = await src.season(season: SeasonKind.fall, year: 2026);
    expect(vars!['season'], 'FALL');
    expect(vars!['year'], 2026);
    expect(vars!.containsKey('genre'), isFalse);
    expect(r.first.name, 'E');
    expect(r.first.meta, '8.7');
    expect(r.first.genres, ['Action']);
    expect(r.first.startDate, DateTime(2026, 10, 3));
    // A partly-known date is not a release date.
    expect(r.last.startDate, isNull);

    await src.season(season: SeasonKind.winter, year: 2027, genre: 'Comedy');
    expect(vars!['genre'], 'Comedy');
  });

  test('upcoming asks only for future dates and passes country through',
      () async {
    Map<String, dynamic>? vars;
    final client = MockClient((req) async {
      vars = (jsonDecode(req.body) as Map<String, dynamic>)['variables']
          as Map<String, dynamic>;
      return http.Response(
          jsonEncode({'data': {'Page': {'media': []}}}), 200);
    });
    final src = AniListSource(ApiClient(client: client));
    await src.upcoming(type: 'MANGA', country: 'KR');
    expect(vars!['type'], 'MANGA');
    expect(vars!['country'], 'KR');
    final now = DateTime.now();
    expect(vars!['after'], now.year * 10000 + now.month * 100 + now.day);

    await src.upcoming(type: 'ANIME');
    expect(vars!.containsKey('country'), isFalse);
  });

  test('seasonOf maps months to seasons', () {
    expect(seasonOf(DateTime(2026, 1, 15)), SeasonKind.winter);
    expect(seasonOf(DateTime(2026, 4, 1)), SeasonKind.spring);
    expect(seasonOf(DateTime(2026, 7, 1)), SeasonKind.summer);
    expect(seasonOf(DateTime(2026, 12, 14)), SeasonKind.fall);
  });
}
