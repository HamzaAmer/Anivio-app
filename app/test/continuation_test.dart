import 'dart:convert';

import 'package:anivio/data/continuation.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/data/sources/mangainfo_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

http.Response _json(Object o, [int code = 200]) => http.Response(jsonEncode(o), code);

Map<String, dynamic> _relations({int chapters = 120, String format = 'MANGA', String country = 'JP'}) => {
      'data': {
        'Media': {
          'relations': {
            'edges': [
              {
                'relationType': 'SOURCE',
                'node': {
                  'id': 210,
                  'type': 'MANGA',
                  'format': format,
                  'countryOfOrigin': country,
                  'chapters': chapters,
                  'title': {'romaji': 'Chainsaw Man', 'english': 'Chainsaw Man'},
                },
              },
              {
                'relationType': 'SIDE_STORY',
                'node': {
                  'id': 999,
                  'type': 'ANIME',
                  'format': 'TV',
                  'countryOfOrigin': 'JP',
                  'chapters': null,
                  'title': {'romaji': 'Other', 'english': 'Other'},
                },
              },
            ],
          },
        },
      },
    };

const _search = {
  'data': [
    {
      'slug': 'chainsaw-man',
      'title': 'Chainsaw Man',
      'titles': {'english': 'Chainsaw Man', 'romaji': 'Chainsaw Man', 'native': 'x', 'other': []},
    },
    {
      'slug': 'other-series',
      'title': 'Other Series',
      'titles': {'english': 'Other Series', 'romaji': 'Other Series', 'native': 'y', 'other': []},
    },
  ],
};

const _anime = {
  'data': {
    'seasons': [
      {
        'label': 'Chainsaw Man',
        'kind': 'tv',
        'anilist_ids': [127230],
        'episodes': 12,
        'chapters': {'from': 1, 'to': 38},
        'continue_from': {'chapter': 39, 'volume': {'number': 5}},
      },
      {
        'label': 'Chainsaw Man - The Movie: Reze Arc',
        'kind': 'film',
        'anilist_ids': [171627],
        'episodes': null,
        'chapters': {'from': 39, 'to': 52},
        'continue_from': {'chapter': 53, 'volume': {'number': 7}},
      },
    ],
    'announced': [],
  },
  'links': {'page': 'https://mangainfo.com/series/chainsaw-man/anime'},
};

ApiClient _anilistClient({Map<String, dynamic>? relations}) =>
    ApiClient(client: MockClient((_) async => _json(relations ?? _relations())));

ApiClient _mangainfoClient({bool anime404 = false}) => ApiClient(
        client: MockClient((r) async {
      if (r.url.path.endsWith('/anime')) return anime404 ? _json({}, 404) : _json(_anime);
      if (r.url.path == '/api/v1/series') return _json(_search);
      return _json({}, 404);
    }));

ContinuationService _service({Map<String, dynamic>? relations, bool anime404 = false, ContinuationStore? store}) =>
    ContinuationService(AniListSource(_anilistClient(relations: relations)),
        MangainfoSource(_mangainfoClient(anime404: anime404)), store);

void main() {
  group('MangainfoAnime', () {
    test('parses checked seasons and matches by AniList id', () {
      final info = MangainfoAnime.fromJson('chainsaw-man', _anime);
      final s1 = info.seasonFor(127230);
      expect(s1?.continueChapter, '39');
      expect(s1?.continueVolume, 5);
      final film = info.seasonFor(171627);
      expect(film?.continueChapter, '53');
      expect(film?.continueVolume, 7);
      expect(info.seasonFor(1), isNull);
      expect(info.pageUrl, 'https://mangainfo.com/series/chainsaw-man/anime');
    });
  });

  group('MangainfoSource', () {
    test('resolves the series by exact title and returns its seasons', () async {
      final src = MangainfoSource(_mangainfoClient());
      final info = await src.animeForTitle('Chainsaw Man');
      expect(info?.slug, 'chainsaw-man');
      expect(info?.seasons.length, 2);
    });

    test('returns null without an exact title match, never another series', () async {
      final src = MangainfoSource(_mangainfoClient());
      expect(await src.animeForTitle('Chainsaw Man 2'), isNull);
      expect(await src.animeForTitle('Other'), isNull);
    });

    test('returns null on 404 (series without checked ranges)', () async {
      final src = MangainfoSource(_mangainfoClient(anime404: true));
      expect(await src.animeForTitle('Chainsaw Man'), isNull);
    });
  });

  group('AniListSource.sourceMedia', () {
    test('returns the SOURCE manga and ignores other relations', () async {
      final src = AniListSource(_anilistClient());
      final m = await src.sourceMedia(127230);
      expect(m?.id, 210);
      expect(m?.title, 'Chainsaw Man');
      expect(m?.kind, SourceKind.manga);
      expect(m?.chapters, 120);
    });

    test('KR manga is manhwa, NOVEL is a light novel', () async {
      final kr = await AniListSource(_anilistClient(relations: _relations(country: 'KR'))).sourceMedia(1);
      expect(kr?.kind, SourceKind.manhwa);
      final novel = await AniListSource(_anilistClient(relations: _relations(format: 'NOVEL'))).sourceMedia(1);
      expect(novel?.kind, SourceKind.lightNovel);
    });

    test('returns null when there is no SOURCE relation', () async {
      final src = AniListSource(ApiClient(
          client: MockClient((_) async => _json({
                'data': {
                  'Media': {
                    'relations': {'edges': []},
                  },
                },
              }))));
      expect(await src.sourceMedia(1), isNull);
    });
  });

  group('resolveStartChapter', () {
    final ch = [
      const Chapter('c1', '1', '', 0),
      const Chapter('c2', '2', '', 0),
      const Chapter('c3', '3', '', 0),
      const Chapter('c5', '5', '', 0),
      const Chapter('c10', '10', '', 0),
    ];
    test('exact match, greatest chapter at or below, else first', () {
      expect(resolveStartChapter(ch, '3'), 2);
      expect(resolveStartChapter(ch, '4'), 2);
      expect(resolveStartChapter(ch, '10'), 4);
      expect(resolveStartChapter(ch, '0'), 0);
      expect(resolveStartChapter(ch, 'xyz'), 0);
      expect(resolveStartChapter(const [], '3'), 0);
    });
  });

  group('ContinuationStore', () {
    test('remembers the confirmed chapter per anime', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ContinuationStore(await SharedPreferences.getInstance());
      expect(await store.load(7), isNull);
      await store.save(7, '42');
      expect(await store.load(7), '42');
      await store.clear(7);
      expect(await store.load(7), isNull);
    });
  });

  group('ContinuationService.offerFor', () {
    test('verified: exact chapter and volume from the matched season', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = _service(store: ContinuationStore(await SharedPreferences.getInstance()));
      final offer = await svc.offerFor(const Media('Chainsaw Man', '', id: 127230, episodes: 12));
      expect(offer?.confidence, ContinuationConfidence.verified);
      expect(offer?.startChapter, '39');
      expect(offer?.volume, 5);
      expect(offer?.source.id, 210);
      expect(offer?.overtook, isFalse);
    });

    test('hidden when Mangainfo has no checked ranges: no invented chapter', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = _service(anime404: true, store: ContinuationStore(await SharedPreferences.getInstance()));
      expect(
          await svc.offerFor(const Media('Chainsaw Man', '', id: 127230, episodes: 12)),
          isNull);
    });

    test('hidden when this season is unchecked: never an estimate', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = _service(store: ContinuationStore(await SharedPreferences.getInstance()));
      expect(
          await svc.offerFor(const Media('Chainsaw Man', '', id: 555, episodes: 12)),
          isNull);
    });

    test('hidden when anime adapted past the published manga', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = _service(
          relations: _relations(chapters: 38), store: ContinuationStore(await SharedPreferences.getInstance()));
      expect(
          await svc.offerFor(const Media('Chainsaw Man', '', id: 127230, episodes: 12)),
          isNull);
    });

    test('null when there is no source manga, and for manga titles', () async {
      SharedPreferences.setMockInitialValues({});
      final svc = _service(store: ContinuationStore(await SharedPreferences.getInstance()));
      final noSource = _service(
          relations: {
            'data': {
              'Media': {
                'relations': {'edges': []},
              },
            },
          },
          store: ContinuationStore(await SharedPreferences.getInstance()));
      expect(await noSource.offerFor(const Media('Original Anime', '', id: 5, episodes: 12)), isNull);
      expect(await svc.offerFor(const Media('Chainsaw Man', '', id: 127230, manga: true)), isNull);
      expect(await svc.offerFor(const Media('No Id', '', episodes: 12)), isNull);
    });

    test('remembered choice is carried on the offer', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ContinuationStore(await SharedPreferences.getInstance());
      await store.save(127230, '42');
      final svc = _service(store: store);
      final offer = await svc.offerFor(const Media('Chainsaw Man', '', id: 127230, episodes: 12));
      expect(offer?.rememberedChapter, '42');
      expect(offer?.startChapter, '39');
    });
  });
  group('ContinuationService.offerForManga (شاهد من هنا)', () {
    ContinuationService reverseSvc() => ContinuationService(
          AniListSource(_anilistClient()),
          MangainfoSource(_mangainfoClient()),
          ContinuationStore(),
          _FakeAdaptations(),
        );
    const manga = Media('Chainsaw Man', '', id: 210, manga: true, chapters: 120);

    test('exact breakpoint chapter 38 pairs with episode 12', () async {
      final offer = await reverseSvc().offerForManga(manga, lastReadChapter: 38);
      expect(offer?.direction, ContinuationDirection.mangaToAnime);
      expect(offer?.toEpisode, 12);
      expect(offer?.adaptation?.id, 127230);
    });

    test('continue chapter 39 pairs with episode 12', () async {
      final offer = await reverseSvc().offerForManga(manga, lastReadChapter: 39);
      expect(offer?.toEpisode, 12);
    });

    test('inside a season is uncertain: hidden, never interpolated', () async {
      expect(await reverseSvc().offerForManga(manga, lastReadChapter: 20), isNull);
      expect(await reverseSvc().offerForManga(manga, lastReadChapter: 60), isNull);
    });
  });

}
class _FakeAdaptations implements AdaptationLookup {
  @override
  Future<List<AdaptationMedia>> adaptations(int mangaId) async => const [
        AdaptationMedia(id: 127230, title: 'Chainsaw Man', episodes: 12),
      ];
}
