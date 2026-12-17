// Regression tests for the 2026-12-14 Cloud import failure:
// 346 works, only 58 imported, obvious titles (Jujutsu Kaisen (TV),
// Blue Lock, Lycoris Recoil, Bleach: Sennen Kessen-hen,...) shown
// as "ما لقينا العمل في Anivio", the import button at the bottom of
// a 346-row scroll, and no way to leave the screen while it ran.
//
// The matcher cases below are the screenshot titles, with AniList
// candidates shaped the way AniList really answers (English display
// name, romaji + synonyms as alt titles, format, season year).
import 'dart:async';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/import/import_job.dart';
import 'package:anivio/data/import/import_matcher.dart';
import 'package:anivio/data/import/import_models.dart';
import 'package:anivio/data/import/import_service.dart';
import 'package:anivio/data/import/import_store.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/screens/sync_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Media _cand(
  int id,
  String english, {
  List<String> alt = const [],
  int? year,
  String format = 'TV',
  int? episodes,
  bool manga = false,
  int? idMal,
}) => Media(
  english,
  '',
  id: id,
  altTitles: alt,
  year: year,
  format: format,
  episodes: episodes,
  manga: manga,
  idMal: idMal,
);

ImportedAnime _imp(
  String title, {
  int? year,
  int watched = 1,
  bool favorite = true,
}) => ImportedAnime(
  sourceId: title,
  titleAr: title,
  titleEn: title,
  year: year,
  favorite: favorite,
  watchedEpisodes: {for (var i = 1; i <= watched; i++) i},
);

void main() {
  group('normalizeTitle import folds', () {
    test('strips format suffixes, folds diacritics and season spellings', () {
      expect(normalizeTitle('Jujutsu Kaisen (TV)'), 'jujutsu kaisen');
      expect(normalizeTitle('Jujutsu Kaisen 0 Movie'), 'jujutsu kaisen 0');
      expect(normalizeTitle('Akame ga Kill!'), 'akame ga kill');
      expect(
        normalizeTitle('takt op.Destiny'),
        normalizeTitle('Takt Op. Destiny'),
      );
      expect(normalizeTitle('Shōnen'), 'shonen');
      expect(
        normalizeTitle('Youkoso Jitsuryoku 2nd Season'),
        normalizeTitle('Youkoso Jitsuryoku Season 2'),
      );
      expect(cleanSearchTitle('Jujutsu Kaisen (TV)'), 'Jujutsu Kaisen');
      expect(titleFormatHint('Jujutsu Kaisen (TV)'), {'TV', 'TV_SHORT'});
      expect(titleFormatHint('Jujutsu Kaisen 0 Movie'), {'MOVIE'});
      expect(titleFormatHint('Blue Lock'), isNull);
    });
  });

  group('screenshot titles match against AniList-shaped candidates', () {
    // (imported title, imported year, watched, candidates, expected id)
    final cases = <(String, int?, int, List<Media>, int)>[
      (
        'Jujutsu Kaisen (TV)',
        2020,
        24,
        [
          _cand(113415, 'Jujutsu Kaisen', year: 2020, episodes: 24),
          _cand(
            131573,
            'Jujutsu Kaisen 0',
            year: 2021,
            format: 'MOVIE',
            episodes: 1,
          ),
        ],
        113415,
      ),
      (
        'Blue Lock',
        2022,
        24,
        [_cand(137822, 'Blue Lock', year: 2022, episodes: 24)],
        137822,
      ),
      (
        'Akame ga Kill!',
        2014,
        24,
        [_cand(20613, 'Akame ga Kill!', year: 2014, episodes: 24)],
        20613,
      ),
      (
        'Lycoris Recoil',
        2022,
        2,
        [_cand(143270, 'Lycoris Recoil', year: 2022, episodes: 13)],
        143270,
      ),
      (
        'Bleach: Sennen Kessen-hen',
        2022,
        13,
        [
          _cand(
            116674,
            'BLEACH: Thousand-Year Blood War',
            alt: ['Bleach: Sennen Kessen-hen'],
            year: 2022,
            episodes: 13,
          ),
        ],
        116674,
      ),
      (
        'Bleach: Sennen Kessen-hen - Ketsubetsu-tan',
        2023,
        13,
        [
          _cand(
            159831,
            'BLEACH: Thousand-Year Blood War - The Separation',
            alt: ['Bleach: Sennen Kessen-hen - Ketsubetsu-tan'],
            year: 2023,
            episodes: 13,
          ),
        ],
        159831,
      ),
      // Year off by one (season boundary) still auto-matches a
      // unique exact title.
      (
        'Another',
        2011,
        12,
        [_cand(11111, 'Another', year: 2012, episodes: 12)],
        11111,
      ),
      (
        'Takt Op. Destiny',
        2021,
        12,
        [_cand(135806, 'takt op.Destiny', year: 2021, episodes: 12)],
        135806,
      ),
      (
        'Hajimete no Gal',
        2017,
        10,
        [
          _cand(
            98444,
            'My First Girlfriend is a Gal',
            alt: ['Hajimete no Gal'],
            year: 2017,
            episodes: 10,
          ),
        ],
        98444,
      ),
      (
        'Kimetsu no Yaiba: Hashira Geiko-hen',
        2024,
        8,
        [
          _cand(
            166240,
            'Demon Slayer: Kimetsu no Yaiba Hashira Training Arc',
            alt: ['Kimetsu no Yaiba: Hashira Geiko-hen'],
            year: 2024,
            episodes: 8,
          ),
        ],
        166240,
      ),
      (
        'Dosanko Gal wa Namara Menkoi',
        2024,
        1,
        [
          _cand(
            163132,
            'Hokkaido Gals Are Super Adorable!',
            alt: ['Dosanko Gal wa Namara Menkoi'],
            year: 2024,
            episodes: 12,
          ),
        ],
        163132,
      ),
      (
        'Lord of Vermilion: Guren no Ou',
        2018,
        1,
        [
          _cand(
            101759,
            'Lord of Vermilion: The Crimson King',
            alt: ['Lord of Vermilion: Guren no Ou'],
            year: 2018,
            episodes: 12,
          ),
        ],
        101759,
      ),
      (
        'Lv2 kara Cheat datta Motoyuusha Kouho no Mattari Isekai Life',
        2024,
        6,
        [
          _cand(
            163077,
            'Chillin\' in Another World with Level 2 Super Cheat Powers',
            alt: [
              'Lv2 kara Cheat datta Motoyuusha Kouho no Mattari Isekai Life',
            ],
            year: 2024,
            episodes: 12,
          ),
        ],
        163077,
      ),
      (
        'Tenki no Ko',
        null,
        0,
        [
          _cand(
            106286,
            'Weathering With You',
            alt: ['Tenki no Ko'],
            year: 2019,
            format: 'MOVIE',
            episodes: 1,
          ),
        ],
        106286,
      ),
      (
        'Jujutsu Kaisen 0 Movie',
        null,
        0,
        [
          _cand(113415, 'Jujutsu Kaisen', year: 2020, episodes: 24),
          _cand(
            131573,
            'Jujutsu Kaisen 0',
            year: 2021,
            format: 'MOVIE',
            episodes: 1,
          ),
        ],
        131573,
      ),
      (
        'Black Clover: Mahou Tei no Ken',
        null,
        0,
        [
          _cand(
            145064,
            'Black Clover: Sword of the Wizard King',
            alt: ['Black Clover: Mahou Tei no Ken'],
            year: 2023,
            format: 'MOVIE',
            episodes: 1,
          ),
        ],
        145064,
      ),
      (
        'Shingeki no Kyojin: The Final Season',
        2020,
        2,
        [
          _cand(
            110277,
            'Attack on Titan Final Season',
            alt: ['Shingeki no Kyojin: The Final Season'],
            year: 2020,
            episodes: 16,
          ),
        ],
        110277,
      ),
      (
        'Temple',
        2023,
        5,
        [
          _cand(163135, 'Temple', alt: ['TenPuru'], year: 2023, episodes: 12),
        ],
        163135,
      ),
      // Cloud lists it reversed.
      (
        'Days 91',
        2016,
        12,
        [_cand(21641, '91 Days', year: 2016, episodes: 12)],
        21641,
      ),
      (
        'Youkoso Jitsuryoku Shijou Shugi no Kyoushitsu e',
        2017,
        7,
        [
          _cand(
            98659,
            'Classroom of the Elite',
            alt: ['Youkoso Jitsuryoku Shijou Shugi no Kyoushitsu e'],
            year: 2017,
            episodes: 12,
          ),
        ],
        98659,
      ),
      (
        'Otonari no Tenshi-sama ni Itsunomanika Dame Ningen ni Sareteita Ken',
        2023,
        12,
        [
          _cand(
            147103,
            'The Angel Next Door Spoils Me Rotten',
            alt: [
              'Otonari no Tenshi-sama ni Itsunomanika Dame Ningen ni Sareteita Ken',
            ],
            year: 2023,
            episodes: 12,
          ),
        ],
        147103,
      ),
      (
        'Kage no Jitsuryokusha ni Naritakute!',
        2022,
        20,
        [
          _cand(
            130298,
            'The Eminence in Shadow',
            alt: ['Kage no Jitsuryokusha ni Naritakute!'],
            year: 2022,
            episodes: 20,
          ),
        ],
        130298,
      ),
      (
        'Boku no Kokoro no Yabai Yatsu',
        2023,
        12,
        [
          _cand(
            151806,
            'The Dangers in My Heart',
            alt: ['Boku no Kokoro no Yabai Yatsu'],
            year: 2023,
            episodes: 12,
          ),
        ],
        151806,
      ),
      // The manga of the same name must never win an anime import.
      (
        'Black Clover',
        2017,
        4,
        [
          _cand(
            97986,
            'Black Clover',
            year: 2015,
            format: 'MANGA',
            manga: true,
          ),
          _cand(97940, 'Black Clover', year: 2017, episodes: 170),
        ],
        97940,
      ),
      // Remake vs original: the year decides.
      (
        'Dororo',
        2019,
        24,
        [
          _cand(30001, 'Dororo', year: 1969, episodes: 26),
          _cand(30002, 'Dororo', year: 1967, format: 'MANGA', manga: true),
          _cand(101347, 'Dororo', year: 2019, episodes: 24),
        ],
        101347,
      ),
      (
        'Charlotte',
        2015,
        3,
        [_cand(20965, 'Charlotte', year: 2015, episodes: 13)],
        20965,
      ),
      (
        '"Oshi no Ko"',
        2023,
        11,
        [
          _cand(150672, '', alt: ['Oshi no Ko'], year: 2023, episodes: 11),
        ],
        150672,
      ),
    ];

    test(
      'every screenshot title auto-matches, batched 8 per request',
      () async {
        final byQuery = <String, List<Media>>{
          for (final c in cases) cleanSearchTitle(c.$1): c.$4,
        };
        final batchSizes = <int>[];
        var singleSearches = 0;
        final resolver = TitleResolver(
          searchCatalog: (_) async {
            singleSearches++;
            return const [];
          },
          searchBatch: (queries) async {
            batchSizes.add(queries.length);
            return [for (final q in queries) byQuery[q] ?? const []];
          },
        );
        final matcher = ImportMatcher(
          resolver,
          anivioStatusOf: (_) => null,
          sleeper: (_) async {},
        );
        final items = await matcher.matchHistory(
          ImportedHistory(
            provider: ImportProvider.animeCloud,
            items: [
              for (final c in cases) _imp(c.$1, year: c.$2, watched: c.$3),
            ],
            fetchedAt: DateTime(2026, 12, 14),
          ),
        );
        for (var i = 0; i < cases.length; i++) {
          expect(
            items[i].confidence,
            MatchConfidence.titleYearMatch,
            reason: cases[i].$1,
          );
          expect(items[i].media?.id, cases[i].$5, reason: cases[i].$1);
          expect(items[i].media?.manga, isFalse, reason: cases[i].$1);
        }
        // 27 titles = 4 batched requests, no one-by-one searches.
        expect(batchSizes, [8, 8, 8, 3]);
        expect(singleSearches, 0);
      },
    );
  });

  group('lookup failure is not "not found"', () {
    ImportMatcher matcherWith(CatalogSearchBatch batch) => ImportMatcher(
      TitleResolver(searchBatch: batch),
      anivioStatusOf: (_) => null,
      sleeper: (_) async {},
      retryDelays: const [Duration(milliseconds: 1)],
    );

    test('rate-limited lookup retries, then reports lookupFailed', () async {
      var attempts = 0;
      final matcher = matcherWith((_) async {
        attempts++;
        throw ApiException('HTTP 429', status: 429);
      });
      final items = await matcher.matchHistory(
        ImportedHistory(
          provider: ImportProvider.animeCloud,
          items: [_imp('Blue Lock', year: 2022, watched: 24)],
          fetchedAt: DateTime(2026, 12, 14),
        ),
      );
      expect(attempts, 2); // first try + one backoff retry
      expect(items.single.confidence, MatchConfidence.lookupFailed);
      expect(items.single.media, isNull);
    });

    test('a retry that succeeds matches normally', () async {
      var attempts = 0;
      final matcher = matcherWith((queries) async {
        attempts++;
        if (attempts == 1) throw ApiException('HTTP 429', status: 429);
        return [
          [_cand(137822, 'Blue Lock', year: 2022, episodes: 24)],
        ];
      });
      final items = await matcher.matchHistory(
        ImportedHistory(
          provider: ImportProvider.animeCloud,
          items: [_imp('Blue Lock', year: 2022, watched: 24)],
          fetchedAt: DateTime(2026, 12, 14),
        ),
      );
      expect(items.single.confidence, MatchConfidence.titleYearMatch);
      expect(items.single.media?.id, 137822);
    });

    test('sustained failure trips the circuit breaker', () async {
      var attempts = 0;
      final matcher = matcherWith((_) async {
        attempts++;
        throw ApiException('HTTP 429', status: 429);
      });
      final items = await matcher.matchHistory(
        ImportedHistory(
          provider: ImportProvider.animeCloud,
          items: [
            for (var i = 0; i < 40; i++) _imp('Work Number $i', year: 2020),
          ],
          fetchedAt: DateTime(2026, 12, 14),
        ),
      );
      // 3 chunks attempted (2 tries each with the test backoff);
      // the remaining chunks are marked failed without more calls.
      expect(attempts, 6);
      expect(
        items.every((i) => i.confidence == MatchConfidence.lookupFailed),
        isTrue,
      );
    });

    test('successful lookup with no match stays unmatched', () async {
      final matcher = matcherWith(
        (queries) async => [for (final _ in queries) const <Media>[]],
      );
      final items = await matcher.matchHistory(
        ImportedHistory(
          provider: ImportProvider.animeCloud,
          items: [_imp('No Such Work At All', year: 2020)],
          fetchedAt: DateTime(2026, 12, 14),
        ),
      );
      expect(items.single.confidence, MatchConfidence.unmatched);
    });

    test('variant query rescues a title the full search missed', () async {
      final queries = <String>[];
      final matcher = matcherWith((batch) async {
        queries.addAll(batch);
        return [
          for (final q in batch)
            if (q == 'Bleach')
              [
                _cand(
                  116674,
                  'BLEACH: Thousand-Year Blood War',
                  alt: ['Bleach: Sennen Kessen-hen'],
                  year: 2022,
                  episodes: 13,
                ),
              ]
            else
              const <Media>[],
        ];
      });
      final items = await matcher.matchHistory(
        ImportedHistory(
          provider: ImportProvider.animeCloud,
          items: [_imp('Bleach: Sennen Kessen-hen', year: 2022, watched: 13)],
          fetchedAt: DateTime(2026, 12, 14),
        ),
      );
      expect(queries, ['Bleach: Sennen Kessen-hen', 'Bleach']);
      expect(items.single.confidence, MatchConfidence.titleYearMatch);
    });
  });

  group('exact title still needs year/format evidence', () {
    test(
      'unique exact title with a far-off year is only a suggestion',
      () async {
        final matcher = ImportMatcher(
          TitleResolver(
            searchBatch: (_) async => [
              [_cand(101347, 'Dororo', year: 2019, episodes: 24)],
            ],
          ),
          anivioStatusOf: (_) => null,
          sleeper: (_) async {},
        );
        final items = await matcher.matchHistory(
          ImportedHistory(
            provider: ImportProvider.animeCloud,
            items: [_imp('Dororo', year: 1969, watched: 24)],
            fetchedAt: DateTime(2026, 12, 14),
          ),
        );
        expect(items.single.confidence, MatchConfidence.fuzzySuggested);
        expect(items.single.media, isNull);
        expect(items.single.suggestedMedia?.id, 101347);
      },
    );

    test('same-title works with no year evidence are not guessed', () async {
      final matcher = ImportMatcher(
        TitleResolver(
          searchBatch: (_) async => [
            [
              _cand(30001, 'Dororo', year: 1969, episodes: 26),
              _cand(101347, 'Dororo', year: 2019, episodes: 24),
            ],
          ],
        ),
        anivioStatusOf: (_) => null,
        sleeper: (_) async {},
      );
      final items = await matcher.matchHistory(
        ImportedHistory(
          provider: ImportProvider.animeCloud,
          items: [_imp('Dororo', watched: 24)],
          fetchedAt: DateTime(2026, 12, 14),
        ),
      );
      expect(items.single.confidence, MatchConfidence.fuzzySuggested);
      expect(items.single.media, isNull);
    });
  });

  group('MAL ids resolve in batches', () {
    test('malId match needs no title search', () async {
      var searches = 0;
      final matcher = ImportMatcher(
        TitleResolver(
          searchBatch: (_) async {
            searches++;
            return const [];
          },
          lookupMalIds: (ids) async => [
            _cand(20, 'Naruto', year: 2002, episodes: 220, idMal: 20),
          ],
        ),
        anivioStatusOf: (_) => null,
        sleeper: (_) async {},
      );
      final items = await matcher.matchHistory(
        ImportedHistory(
          provider: ImportProvider.animeWitcher,
          items: const [
            ImportedAnime(
              sourceId: 'x',
              titleAr: '',
              titleEn: '',
              malId: 20,
              watchedEpisodes: {1},
            ),
          ],
          fetchedAt: DateTime(2026, 12, 14),
        ),
      );
      expect(items.single.confidence, MatchConfidence.idMatch);
      expect(items.single.media?.id, 20);
      expect(searches, 0);
    });
  });

  group('AniList batched import queries', () {
    test(
      'searchAnimeBatch aliases anime-only pages and keeps alt titles',
      () async {
        final api = _FakeApi({
          'data': {
            'a0': {
              'media': [
                {
                  'id': 116674,
                  'idMal': 41467,
                  'type': 'ANIME',
                  'synonyms': ['Bleach TYBW'],
                  'title': {
                    'romaji': 'Bleach: Sennen Kessen-hen',
                    'english': 'BLEACH: Thousand-Year Blood War',
                  },
                  'seasonYear': 2022,
                  'episodes': 13,
                  'format': 'TV',
                  'coverImage': {'large': 'x.jpg', 'medium': 'y.jpg'},
                },
              ],
            },
            'a1': {'media': []},
          },
        });
        final source = AniListSource(api);
        final results = await source.searchAnimeBatch(['Bleach', 'Nothing']);
        expect(api.body['variables'], {'q0': 'Bleach', 'q1': 'Nothing'});
        final query = api.body['query'] as String;
        expect(query, contains('a0: Page'));
        expect(query, contains('a1: Page'));
        expect(query, contains('type: ANIME'));
        expect(query, contains('synonyms'));
        expect(results[0].single.name, 'BLEACH: Thousand-Year Blood War');
        expect(
          results[0].single.altTitles,
          containsAll(['Bleach: Sennen Kessen-hen', 'Bleach TYBW']),
        );
        expect(results[0].single.idMal, 41467);
        expect(results[1], isEmpty);
      },
    );

    test('byMalIds asks idMal_in for anime only', () async {
      final api = _FakeApi({
        'data': {
          'Page': {
            'media': [
              {
                'id': 20,
                'idMal': 20,
                'type': 'ANIME',
                'synonyms': [],
                'title': {'romaji': 'Naruto', 'english': 'Naruto'},
                'seasonYear': 2002,
                'episodes': 220,
                'format': 'TV',
                'coverImage': {'large': '', 'medium': ''},
              },
            ],
          },
        },
      });
      final found = await AniListSource(api).byMalIds([20, 21]);
      expect(api.body['query'], contains('idMal_in'));
      expect(api.body['variables'], {
        'ids': [20, 21],
      });
      expect(found.single.id, 20);
    });
  });

  group('apply result counts lookup failures separately', () {
    test('failedTitles is a subset of skipped', () async {
      final service = ImportService(
        store: ImportStore(store: MemoryCredentialStore()),
        searchCatalog: (_) async => const [],
        apply: (
          media,
          maxEpisode,
          status, {
          watchedEpisodes = const {},
        }) async {},
      );
      final result = await service.applyConfirmed([
        MatchedImportItem(
          imported: _imp('Blue Lock', year: 2022),
          confidence: MatchConfidence.titleYearMatch,
          media: _cand(137822, 'Blue Lock', year: 2022),
          confirmed: true,
        ),
        MatchedImportItem(
          imported: _imp('Lycoris Recoil', year: 2022),
          confidence: MatchConfidence.lookupFailed,
        ),
        MatchedImportItem(
          imported: _imp('No Such Work', year: 2020),
          confidence: MatchConfidence.unmatched,
        ),
      ]);
      expect(result.appliedTitles, 1);
      expect(result.skippedTitles, 2);
      expect(result.failedTitles, 1);
    });
  });

  group('background import job', () {
    test('runs to review, refuses duplicates, applies, reports done', () async {
      final importer = _FakeImporter();
      final job = ImportJob();
      expect(
        job.start(importer: importer, provider: ImportProvider.animeCloud),
        isTrue,
      );
      // A second start while running is a duplicate: refused.
      expect(
        job.start(importer: importer, provider: ImportProvider.animeCloud),
        isFalse,
      );
      expect(job.isRunning, isTrue);
      importer.fetchGate.complete();
      await pumpEventQueue();
      expect(job.phase, ImportJobPhase.reviewReady);
      expect(job.reviewItems, hasLength(30));
      expect(job.reviewItems.where((i) => i.confirmed), hasLength(29));
      // Still refused while the review waits.
      expect(
        job.start(importer: importer, provider: ImportProvider.animeCloud),
        isFalse,
      );
      expect(job.applyReview(), isTrue);
      await pumpEventQueue();
      expect(job.phase, ImportJobPhase.done);
      expect(job.result?.appliedTitles, 29);
      expect(job.result?.failedTitles, 1);
      expect(importer.calls, contains('lastImport'));
    });

    test('discard clears a pending review and frees the job', () async {
      final importer = _FakeImporter()..fetchGate.complete();
      final job = ImportJob();
      job.start(importer: importer, provider: ImportProvider.animeCloud);
      await pumpEventQueue();
      expect(job.reviewPending, isTrue);
      job.discardReview();
      expect(job.phase, ImportJobPhase.idle);
      expect(
        job.start(importer: importer, provider: ImportProvider.animeCloud),
        isTrue,
      );
      await pumpEventQueue();
      expect(job.reviewPending, isTrue);
    });
  });

  testWidgets(
    'import runs in background, review waits on the card, footer sticks',
    (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final importer = _FakeImporter();
      final job = ImportJob();

      Future<void> pumpScreen() async {
        await t.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            debugShowCheckedModeBanner: false,
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: ReferenceSyncScreen(importer: importer, job: job),
          ),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 500));
      }

      await pumpScreen();
      expect(find.text('مزامنة الآن'), findsOneWidget);
      await t.tap(find.text('مزامنة الآن'));
      await t.pump();
      // Running: progress on the card plus the background hint.
      expect(find.text('جارٍ جلب سجلك…'), findsOneWidget);
      expect(find.textContaining('تكمل في الخلفية'), findsOneWidget);

      // Leave the screen entirely; the run keeps going in the job.
      await t.pumpWidget(const SizedBox());
      importer.fetchGate.complete();
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(job.phase, ImportJobPhase.reviewReady);

      // Return: the review waits on the card instead of being lost.
      await pumpScreen();
      expect(find.text('مراجعة الاستيراد (30 عملًا)'), findsOneWidget);
      await t.tap(find.text('مراجعة الاستيراد (30 عملًا)'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));

      // Sticky footer: import/cancel reachable without scrolling
      // the 30-row list, above where the capsule bar floats
      // (bottom 14 + height 70 = top edge at 874-84=790).
      expect(find.text('استيراد 29 عملًا'), findsOneWidget);
      expect(find.text('إلغاء'), findsOneWidget);
      final importBottom = t.getBottomRight(find.text('استيراد 29 عملًا')).dy;
      expect(importBottom, lessThan(790));
      // Honest summary + lookup-failed row copy (first row).
      expect(find.textContaining('تعذّر التحقق من 1'), findsOneWidget);
      expect(
        find.textContaining('ما قدرنا نتحقق من العمل توا'),
        findsOneWidget,
      );

      // Scrolling the list does not move the footer.
      await t.drag(find.text('Lycoris Recoil'), const Offset(0, -400));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(t.getBottomRight(find.text('استيراد 29 عملًا')).dy, importBottom);

      await t.tap(find.text('استيراد 29 عملًا'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(job.phase, ImportJobPhase.done);
      expect(find.textContaining('استُورد 29 عملًا'), findsOneWidget);
      expect(find.textContaining('ما قدرنا نتحقق منهم'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 3300));
    },
  );
}

class _FakeApi extends ApiClient {
  _FakeApi(this.response);
  final Map<String, dynamic> response;
  Map<String, dynamic> body = {};

  @override
  Future<dynamic> postJson(
    String url,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    this.body = body;
    return response;
  }
}

/// Connected Cloud importer with 30 review items (29 matched, 1
/// lookup-failed) and a gate on fetch so tests can leave mid-run.
class _FakeImporter implements SyncImporter {
  final Completer<void> fetchGate = Completer<void>();
  final List<String> calls = [];

  @override
  bool get slayerConfigured => false;
  @override
  bool get witcherConfigured => false;

  @override
  Future<ImportConnection> connection(ImportProvider p) async =>
      ImportConnection(
        provider: p,
        connected: p == ImportProvider.animeCloud,
        displayName: 'tester',
      );

  @override
  Future<ImportConnection> connect(
    ImportProvider p, {
    required String login,
    required String password,
  }) async => connection(p);

  @override
  Future<void> disconnect(ImportProvider p) async {}

  @override
  Future<ImportedHistory> fetchHistory(ImportProvider p) async {
    calls.add('fetch');
    await fetchGate.future;
    return ImportedHistory(
      provider: p,
      items: const [],
      fetchedAt: DateTime(2026, 12, 14),
    );
  }

  @override
  Future<List<MatchedImportItem>> matchHistory(ImportedHistory history) async {
    calls.add('match');
    return [
      MatchedImportItem(
        imported: _imp('Lycoris Recoil', year: 2022, watched: 2),
        confidence: MatchConfidence.lookupFailed,
      ),
      for (var i = 0; i < 29; i++)
        MatchedImportItem(
          imported: _imp('Work $i', year: 2020, watched: 3),
          confidence: MatchConfidence.titleYearMatch,
          media: _cand(1000 + i, 'Work $i', year: 2020, episodes: 12),
        ),
    ];
  }

  @override
  Future<ImportApplyResult> applyConfirmed(
    List<MatchedImportItem> items,
  ) async {
    calls.add('apply');
    return const ImportApplyResult(
      appliedTitles: 29,
      appliedEpisodes: 87,
      skippedTitles: 1,
      failedTitles: 1,
    );
  }

  @override
  Future<void> setLastImport(ImportProvider p, DateTime when, {int? titles, int? episodes}) async {
    calls.add('lastImport');
  }
}
