// Fix round C: title-variant matching (season suffix spellings),
// Arabic episode resolution failover, and AniList retry behaviour.
// Backend payloads mirror the live answers verified 2026-12-14.
import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/arabic_source.dart';
import 'package:anivio/data/models.dart' show SeasonKind;
import 'package:anivio/data/repositories/manga_repository.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/data/sources/chapter_source.dart';
import 'package:anivio/data/title_match.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('sameTitle season-suffix equivalence', () {
    test('AniList Season N matches backend Nth Season / trailing N', () {
      expect(sameTitle('Black Clover Season 2', 'Black Clover 2nd Season'),
          isTrue);
      expect(sameTitle('One-Punch Man Season 2', 'one punch man 2nd season'),
          isTrue);
      expect(sameTitle('One-Punch Man Season 3', 'One Punch Man 3'), isTrue);
      expect(sameTitle('Overlord Season 2', 'Overlord II'), isTrue);
      expect(
          sameTitle('Solo Leveling Season 2: Arise from the Shadow',
              'Solo Leveling 2nd Season'),
          isTrue);
    });

    test('season 1 spellings match the plain title', () {
      expect(sameTitle('Fool Night Season 1', 'Fool Night'), isTrue);
      expect(sameTitle('Fool Night', 'fool night'), isTrue);
    });

    test('different seasons and different works never match', () {
      expect(sameTitle('Black Clover', 'Black Clover 2nd Season'), isFalse);
      expect(sameTitle('Black Clover Season 2', 'Black Clover'), isFalse);
      expect(sameTitle('Black Clover', 'Mugyutto! Black Clover'), isFalse);
      expect(sameTitle('One Punch Man', 'one punch man specials'), isFalse);
      expect(sameTitle('Fullmetal Alchemist', 'Fullmetal Alchemist: Brotherhood'),
          isFalse);
      // A big trailing number is part of the title, not a season.
      expect(sameTitle('Mob Psycho 100', 'Mob Psycho'), isFalse);
      expect(sameTitle('Mob Psycho 100', 'Mob Psycho 100'), isTrue);
    });
  });

  group('BackendArabicSource.episodes', () {
    BackendArabicSource sourceWith(
      Future<http.Response> Function(http.Request) handler,
    ) {
      final api = ApiClient(client: MockClient(handler));
      return BackendArabicSource(
        BackendClient(api, baseUrlOverride: 'https://backend.test'),
        MangaRepository(MockChapterSource()),
      );
    }

    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);

    test('Black Clover Season 2 finds the 2nd Season listing', () async {
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          return json([
            {
              'id': 'animeify:xBlackClover2',
              'title': 'Black Clover 2nd Season',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return json({
          'episodes': [1, 2, 11],
        });
      });
      expect(await source.episodes('Black Clover Season 2'), [1, 2, 11]);
    });

    test('English search returning the romaji listing still matches',
        () async {
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          return json([
            {
              'id': 'animeify:xChi',
              'title': 'Chi.: Chikyuu no Undou ni Tsuite',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return json({
          'episodes': [1, 12, 25],
        });
      });
      expect(
        await source.episodes(
          'Orb: On the Movements of the Earth',
          altTitle: 'Chi. Chikyuu no Undou ni Tsuite',
        ),
        [1, 12, 25],
      );
    });

    test('a failed primary search does not abort the alt title', () async {
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          if (req.url.queryParameters['q'] == 'Romelia War Chronicle') {
            return json({'detail': 'all anime sources unavailable'}, 503);
          }
          return json([
            {
              'id': 'animeify:xRomeliaSenki',
              'title': 'Romelia Senki',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return json({
          'episodes': [1, 11],
        });
      });
      expect(
        await source.episodes('Romelia War Chronicle',
            altTitle: 'Romelia Senki'),
        [1, 11],
      );
    });

    test('first matched source down fails over to the next match', () async {
      var episodeCalls = 0;
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          return json([
            {
              'id': 'animeify:xFoolNight',
              'title': 'Fool Night',
              'provider': 'arabic_backend',
            },
            {
              'id': 'anime4up:fool-night',
              'title': 'Fool Night',
              'provider': 'arabic_backend',
            },
          ]);
        }
        episodeCalls++;
        if (episodeCalls == 1) return json({'detail': 'down'}, 502);
        return json({
          'episodes': [1, 12],
        });
      });
      expect(await source.episodes('Fool Night'), [1, 12]);
    });

    test('no match at all is honest null, not an error', () async {
      final source = sourceWith((req) async => json([
            {
              'id': 'x',
              'title': 'Something Else',
              'provider': 'arabic_backend',
            },
          ]));
      expect(await source.episodes('Fool Night'), isNull);
    });
  });

  group('AniListSource retry', () {
    test('a 429 is retried and the season list still loads', () async {
      var calls = 0;
      final api = ApiClient(
        client: MockClient((req) async {
          calls++;
          if (calls == 1) return http.Response('rate limited', 429);
          return http.Response(
            jsonEncode({
              'data': {
                'Page': {
                  'media': [
                    {
                      'id': 1,
                      'title': {'romaji': 'X', 'english': 'X'},
                      'averageScore': 80,
                      'genres': ['Action'],
                      'episodes': 12,
                      'seasonYear': 2026,
                      'bannerImage': null,
                      'coverImage': {'large': 'http://x/l.jpg'},
                      'startDate': {'year': 2026, 'month': 10, 'day': 1},
                    },
                  ],
                },
              },
            }),
            200,
          );
        }),
      );
      final works = await AniListSource(api)
          .season(season: SeasonKind.fall, year: 2026);
      expect(calls, 2);
      expect(works.single.name, 'X');
    });
  });
}
