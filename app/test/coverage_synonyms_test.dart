// Arabic coverage: AniList synonyms/native spellings are pooled as
// extra backend search candidates when the English + romaji titles
// match nothing (a provider listing under an alternate romanization
// otherwise reads as a false "no Arabic"). Phase 2 must not run when
// phase 1 already matched, and matching stays exact.
import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/arabic_source.dart';
import 'package:anivio/data/repositories/manga_repository.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/data/sources/arabic_first_stream_source.dart';
import 'package:anivio/data/sources/chapter_source.dart';
import 'package:anivio/data/title_match.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  group('titleCandidates', () {
    test('display, romaji, synonyms; dupes and native-only dropped', () {
      expect(
        titleCandidates(
          'Frieren: Beyond Journey\'s End',
          altTitle: 'Sousou no Frieren',
          altTitles: const [
            'Frieren at the Funeral',
            'sousou no frieren',
            '葬送のフリーレン',
            'Frieren',
          ],
        ),
        [
          'Frieren: Beyond Journey\'s End',
          'Sousou no Frieren',
          'Frieren at the Funeral',
          'Frieren',
        ],
      );
    });
  });

  group('canonicalTitle format tag', () {
    test('"(TV)" suffix matches the plain title; "(Movie)" does not', () {
      expect(sameTitle('Jujutsu Kaisen (TV)', 'Jujutsu Kaisen'), isTrue);
      expect(sameTitle('Jujutsu Kaisen (Movie)', 'Jujutsu Kaisen'), isFalse);
      expect(
        sameTitle('Black Clover 2nd Season', 'Black Clover Season 2'),
        isTrue,
      );
    });
  });

  group('BackendArabicSource synonym pooling', () {
    BackendArabicSource sourceWith(
      Future<http.Response> Function(http.Request) handler,
    ) => BackendArabicSource(
      BackendClient(
        ApiClient(client: MockClient(handler)),
        baseUrlOverride: 'https://backend.test',
      ),
      MangaRepository(MockChapterSource()),
    );

    test('synonym listing rescues a phase-1 miss', () async {
      final queries = <String>[];
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          final q = req.url.queryParameters['q'] ?? '';
          queries.add(q);
          if (q == 'Frieren at the Funeral') {
            return _json([
              {
                'id': 'animeify:xFrieren',
                'title': 'Frieren at the Funeral',
                'provider': 'arabic_backend',
              },
            ]);
          }
          return _json([
            {
              'id': 'animeify:xOther',
              'title': 'Some Other Show',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return _json({
          'episodes': [1, 2, 3],
        });
      });
      final eps = await source.episodes(
        'Frieren: Beyond Journey\'s End',
        altTitle: 'Sousou no Frieren',
        altTitles: const ['Frieren at the Funeral'],
      );
      expect(eps, [1, 2, 3]);
      expect(queries, contains('Frieren at the Funeral'));
    });

    test('phase 2 does not run when phase 1 matches', () async {
      final queries = <String>[];
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          queries.add(req.url.queryParameters['q'] ?? '');
          return _json([
            {
              'id': 'animeify:xSousounoFrieren',
              'title': 'Sousou no Frieren',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return _json({
          'episodes': [1],
        });
      });
      final eps = await source.episodes(
        'Frieren: Beyond Journey\'s End',
        altTitle: 'Sousou no Frieren',
        altTitles: const ['Frieren at the Funeral'],
      );
      expect(eps, [1]);
      expect(queries, isNot(contains('Frieren at the Funeral')));
    });

    test('no candidate matches anywhere -> honest null', () async {
      final source = sourceWith(
        (req) async => _json([
          {
            'id': 'animeify:xOther',
            'title': 'Some Other Show',
            'provider': 'arabic_backend',
          },
        ]),
      );
      expect(
        await source.episodes(
          'Obscure Title',
          altTitle: 'Obscure Romaji',
          altTitles: const ['Obscure Synonym'],
        ),
        isNull,
      );
    });
  });

  group('checkArabicAvailability synonym pooling', () {
    test('synonym hit counts as Arabic', () async {
      final backend = BackendClient(
        ApiClient(
          client: MockClient((req) async {
            final q = req.url.queryParameters['q'] ?? '';
            if (q == 'Sorcery Fight') {
              return _json([
                {
                  'id': 'animerift:1',
                  'title': 'Sorcery Fight',
                  'provider': 'arabic_backend',
                },
              ]);
            }
            return _json([]);
          }),
        ),
        baseUrlOverride: 'https://backend.test',
      );
      expect(
        await ArabicFirstStreamSource.checkArabicAvailability(
          backend,
          'Jujutsu Kaisen',
          altTitles: const ['Sorcery Fight'],
        ),
        ArabicAvailability.arabic,
      );
    });
  });

  group('AniList synonyms fetch', () {
    test('richDetail carries synonyms + native', () async {
      String? sentQuery;
      final client = MockClient((req) async {
        sentQuery = (jsonDecode(req.body) as Map)['query'] as String;
        return _json({
          'data': {
            'Media': {
              'id': 154587,
              'title': {
                'romaji': 'Sousou no Frieren',
                'english': 'Frieren: Beyond Journey\'s End',
                'native': '葬送のフリーレン',
              },
              'synonyms': ['Frieren at the Funeral'],
              'description': 'x',
              'genres': <String>[],
            },
          },
        });
      });
      final d = await AniListSource(ApiClient(client: client))
          .richDetail(154587);
      expect(sentQuery, contains('synonyms'));
      expect(sentQuery, contains('native'));
      expect(d.synonyms, ['Frieren at the Funeral', '葬送のフリーレン']);
      // Native-only spelling is filtered out of search candidates.
      expect(
        titleCandidates(d.title, altTitle: d.altTitle, altTitles: d.synonyms),
        contains('Frieren at the Funeral'),
      );
      expect(
        titleCandidates(d.title, altTitle: d.altTitle, altTitles: d.synonyms),
        isNot(contains('葬送のフリーレン')),
      );
    });

    test('stats map exactly; wrong-id answer is rejected', () async {
      Map<String, dynamic> media(int id) => {
        'data': {
          'Media': {
            'id': id,
            'title': {'romaji': 'X', 'english': 'X'},
            'description': '',
            'genres': <String>[],
            'stats': {
              'scoreDistribution': [
                {'score': 10, 'amount': 5},
                {'score': 80, 'amount': 100},
                {'score': 80, 'amount': 7},
                {'score': 85, 'amount': 999},
                {'score': 100, 'amount': 0},
              ],
              'statusDistribution': [
                {'status': 'COMPLETED', 'amount': 50},
                {'status': 'CURRENT', 'amount': 20},
                {'status': 'BOGUS', 'amount': 999},
              ],
            },
          },
        },
      };
      final ok = AniListSource(
        ApiClient(client: MockClient((_) async => _json(media(42)))),
      );
      final d = await ok.richDetail(42);
      expect(d.scoreDistribution, {10: 5, 80: 107});
      expect(d.voteCount, 112);
      expect(d.statusDistribution, {'COMPLETED': 50, 'CURRENT': 20});

      final wrong = AniListSource(
        ApiClient(client: MockClient((_) async => _json(media(43)))),
      );
      expect(() => wrong.richDetail(42), throwsA(anything));
    });
  });
}
