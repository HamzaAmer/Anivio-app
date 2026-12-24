// Arabic synopsis (fix round item 5): the details screen prefers the
// Arabic source's own Arabic story (backend description_ar, from
// animecloud-legacy `story` / anime4up `anime-story`, verified live
// 2026-12-14) and only falls back to the labelled English synopsis
// when no matched source publishes one. No machine translation.
import 'dart:convert';
import 'dart:io';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/arabic_source.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/manga_repository.dart';
import 'package:anivio/data/sources/chapter_source.dart';
import 'package:anivio/screens/details_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';

const _story = 'منذ عشر سنوات بدأت بوابات غامضة تظهر في أنحاء العالم.';

Finder _says(String part) => find.byWidgetPredicate(
  (w) =>
      w is Text && (w.textSpan?.toPlainText() ?? w.data ?? '').contains(part),
);

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  const families = {
    'Inter': ['Inter-Variable.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final file = File('assets/fonts/$f');
      if (file.existsSync()) {
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await (await SharedPreferences.getInstance()).clear();
    await Prefs.load();
  });

  group('BackendArabicSource.synopsisAr', () {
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
        http.Response(jsonEncode(body), status,
            headers: {'content-type': 'application/json; charset=utf-8'});

    test('story hit wins; sources without one 404 through', () async {
      final synopsisCalls = <String>[];
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          return json([
            {
              'id': 'animeify:xSoloLeveling',
              'title': 'Solo Leveling',
              'provider': 'arabic_backend',
            },
            {
              'id': 'animecloud-legacy:2020',
              'title': 'Ore dake Level Up na Ken',
              'provider': 'arabic_backend',
            },
          ]);
        }
        synopsisCalls.add(req.url.path);
        if (req.url.path.contains('animecloud-legacy')) {
          return json({'description_ar': _story});
        }
        return json({'detail': 'no arabic synopsis from this source'}, 404);
      });
      expect(
        await source.synopsisAr(
          'Solo Leveling',
          altTitle: 'Ore dake Level Up na Ken',
        ),
        _story,
      );
      // Sources race in parallel; the story hit's answer wins.
      expect(synopsisCalls.join(), contains('animecloud-legacy'));
    });

    test('no matched source publishes one -> null (label fallback)',
        () async {
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          return json([
            {
              'id': 'animeify:xSoloLeveling',
              'title': 'Solo Leveling',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return json({'detail': 'no arabic synopsis from this source'}, 404);
      });
      expect(await source.synopsisAr('Solo Leveling'), isNull);
    });

    test('a non-Arabic answer is never shown as the Arabic synopsis',
        () async {
      final source = sourceWith((req) async {
        if (req.url.path == '/anime/search') {
          return json([
            {
              'id': 'anime4up:solo-leveling',
              'title': 'Solo Leveling',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return json({'description_ar': 'An English story, not Arabic.'});
      });
      expect(await source.synopsisAr('Solo Leveling'), isNull);
    });

    test('no title match -> null, never another work\'s story', () async {
      final source = sourceWith((req) async {
        // by-title endpoint exact-matches server-side: no match 404s.
        if (req.url.path == '/anime/synopsis/by-title') {
          return json({'detail': 'no arabic synopsis for this title'}, 404);
        }
        if (req.url.path == '/anime/search') {
          return json([
            {
              'id': 'animecloud-legacy:999',
              'title': 'Solo Leveling Season 2',
              'provider': 'arabic_backend',
            },
          ]);
        }
        return json({'description_ar': _story});
      });
      expect(await source.synopsisAr('Solo Leveling'), isNull);
    });

    test('translation races sources: slow 404s never block the story',
        () async {
      // Chainsaw Man Movie / FMA / Overgeared shape: every source
      // 404s slowly, translation answers — story shows from the
      // translation without waiting out sequential failover.
      for (final title in [
        'Chainsaw Man Movie',
        'Fullmetal Alchemist: Brotherhood',
        'Overgeared',
      ]) {
        var calls = 0;
        final source = sourceWith((req) async {
          calls++;
          if (req.url.path == '/anime/search') {
            return json([
              {
                'id': 'animeify:x$title',
                'title': title,
                'provider': 'arabic_backend',
              },
            ]);
          }
          if (req.url.path == '/manga/synopsis/translate') {
            return json({'description_ar': _story});
          }
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return json({'detail': 'none'}, 404);
        });
        final sw = Stopwatch()..start();
        final text = await source.synopsisAr(
          title,
          english: 'An English synopsis.',
        );
        expect(text, _story, reason: title);
        expect(sw.elapsedMilliseconds, lessThan(300), reason: title);
        // Cache: second open is instant, no new backend calls.
        final before = calls;
        expect(
          await source.synopsisAr(title, english: 'An English synopsis.'),
          _story,
        );
        expect(calls, before, reason: 'cached $title');
      }
    });
  });

  group('details synopsis', () {
    Future<void> pumpDetails(
      WidgetTester t, {
      required FakeArabicSource arabic,
      bool manga = false,
    }) async {
      t.view.physicalSize = const Size(402, 2800);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final browse = FakeBrowseSource();
      browse.detailsById[101] = fakeDetail(
        101,
        'Detail Show',
        altTitle: 'Romaji Detail',
        synopsis: 'A real fake synopsis.',
      );
      await t.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: ReferenceDetailsScreen(
            args: DetailsArgs(id: 101, title: 'Detail Show', manga: manga),
            source: browse,
            arabic: arabic,
            comments: FakeCommentsSource(),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 150));
    }

    testWidgets('Arabic synopsis replaces the English one, no label',
        (t) async {
      await pumpDetails(
        t,
        arabic: FakeArabicSource()..synopsisArResult = _story,
      );
      expect(_says(_story), findsOneWidget);
      expect(_says('A real fake synopsis.'), findsNothing);
      expect(find.text('الملخص بالإنجليزية كما يوفره مصدر البيانات.'),
          findsNothing);
    });

    testWidgets('English synopsis never shows in the Arabic UI',
        (t) async {
      await pumpDetails(t, arabic: FakeArabicSource());
      expect(_says('A real fake synopsis.'), findsNothing);
      expect(find.text('لا توجد قصة عربية متاحة بعد.'), findsNothing);
      // Failure offers retry instead of an unavailable/English stand-in.
      expect(find.text('حاول مرة ثانية'), findsWidgets);
    });

    testWidgets('manga/manhwa details load the Arabic story too',
        (t) async {
      final arabic = FakeArabicSource()..synopsisArResult = _story;
      await pumpDetails(t, arabic: arabic, manga: true);
      expect(_says(_story), findsOneWidget);
      expect(arabic.calls.where((c) => c.startsWith('synopsisAr:')),
          isNotEmpty);
    });
  });
}
