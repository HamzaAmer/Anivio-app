// Backend manga catalog merged into app search (TBATE device bugs):
// Arabic «البداية بعد النهاية» found nothing (AniList has no Arabic
// titles) and the English title showed only the 2 anime seasons,
// the manhwa missing. Both queries must surface the manhwa, deduped
// against AniList's own manga entry but never against the anime.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/models.dart';
import 'package:anivio/data/search_merge.dart';
import 'package:anivio/screens/details_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/search_reference.dart';

import 'phase3_fakes.dart';

Media _anime(int id, String name) => Media(name, '', id: id);
Media _manhwa(int id, String name, {List<String> alt = const []}) =>
    Media(name, '', id: id, manga: true, country: 'KR', altTitles: alt);

final _backendTbate = backendMangaMedia({
  'id': 'the-beginning-after-the-end',
  'title': 'The Beginning After The End',
  'provider': 'fareeqx',
  'cover': 'https://c/tbate.jpg',
  'alt_titles': ['The Beginning After the End'],
})!;

void main() {
  group('mergeSearchResults', () {
    test('backend hit parses with no fabricated AniList id', () {
      expect(_backendTbate.id, isNull);
      expect(_backendTbate.manga, isTrue);
      expect(_backendTbate.cover, 'https://c/tbate.jpg');
      expect(backendMangaMedia({'title': '  '}), isNull);
      expect(backendMangaMedia('junk'), isNull);
    });

    test('arabic query: backend TBATE first, AniList noise after', () {
      final merged = mergeSearchResults(
        [_anime(1, 'Some Anime')],
        [_backendTbate],
        query: 'البداية بعد النهاية',
      );
      expect(merged.first.name, 'The Beginning After The End');
      expect(merged.first.manga, isTrue);
      expect(merged, hasLength(2));
    });

    test('english query: manhwa joins the 2 anime seasons', () {
      final merged = mergeSearchResults(
        [
          _anime(1, 'The Beginning After the End'),
          _anime(2, 'The Beginning After the End Season 2'),
        ],
        [_backendTbate],
        query: 'The Beginning After the End',
      );
      // Exact-title backend manhwa promoted; anime seasons NOT
      // deduped away by the shared title.
      expect(merged.map((m) => m.id), [null, 1, 2]);
      expect(merged.first.manga, isTrue);
    });

    test('backend duplicate of AniList manhwa collapses (alt title)', () {
      final merged = mergeSearchResults(
        [
          _anime(1, 'The Beginning After the End'),
          _manhwa(3, 'The Beginning After the End'),
        ],
        [_backendTbate],
        query: 'The Beginning After the End',
      );
      expect(merged.map((m) => m.id), [1, 3]);
    });

    test('non-exact backend works append after AniList order', () {
      final merged = mergeSearchResults(
        [_anime(1, 'Naruto')],
        [Media('Naruto Gaiden', '', manga: true)],
        query: 'naruto',
      );
      expect(merged.map((m) => m.name), ['Naruto', 'Naruto Gaiden']);
    });

    test('62 chapter rows collapse to one manhwa (Dark Summoner)', () {
      final backend = [
        for (var n = 1; n <= 62; n++)
          backendMangaMedia({
            'id': 'ds-$n',
            'title': "I'm Dating a Dark Summoner - Chapter $n",
            'provider': 'fareeqx',
            'cover': 'https://c/ds.jpg',
            'alt_titles': <String>[],
          })!,
        backendMangaMedia({
          'id': 'ds',
          'title': 'Im Dating a Dark Summoner (Manhwa)',
          'provider': 'manhwalek',
          'cover': '',
          'alt_titles': <String>[],
        })!,
      ];
      // AniList carries the same manhwa: its entry is kept, once.
      final merged = mergeSearchResults(
        [_manhwa(9, "I'm Dating a Dark Summoner")],
        backend,
        query: 'Dark Summoner',
      );
      expect(merged, hasLength(1));
      expect(merged.single.id, 9);
      // Without AniList, the backend rows still collapse to one,
      // displayed under the clean title.
      final backendOnly = mergeSearchResults(
        const [],
        backend,
        query: 'Dark Summoner',
      );
      expect(backendOnly, hasLength(1));
      expect(backendOnly.single.name, "I'm Dating a Dark Summoner");
    });

    test('season/movie/type variants: duplicates vs distinct works', () {
      final deduped = dedupeSearchResults([
        _anime(1, 'Some Show'),
        _anime(2, 'Some Show Season 1'),
        _anime(3, 'Some Show 2nd Season'),
        _anime(4, 'Some Show Season 2'),
        Media('Some Show', '', id: 5, format: 'MOVIE'),
        _manhwa(6, 'Some Show'),
        _anime(7, 'Some Show (TV)'),
      ]);
      // plain+season1+(TV) collapse; season 2 (both spellings)
      // collapse; movie and manhwa are different works, kept.
      expect(deduped.map((m) => m.id), [1, 3, 5, 6]);
    });

    test('later AniList page does not re-add backend-surfaced work', () {
      final shown = mergeSearchResults(
        [_anime(1, 'The Beginning After the End')],
        [_backendTbate],
        query: 'The Beginning After the End',
      );
      final appended = appendSearchPage(shown, [
        _manhwa(3, 'The Beginning After the End'),
        _anime(4, 'Other Show'),
      ]);
      expect(appended.map((m) => m.id), [null, 1, 4]);
    });
  });

  group('search screen merge', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      final view = TestWidgetsFlutterBinding.ensureInitialized()
          .platformDispatcher
          .views
          .first;
      view.physicalSize = const Size(402, 1400);
      view.devicePixelRatio = 1.0;
      addTearDown(view.resetPhysicalSize);
      addTearDown(view.resetDevicePixelRatio);
    });

    Future<DetailsArgs?> pumpSearch(
      WidgetTester t, {
      required String query,
      required List<Media> anilist,
    }) async {
      DetailsArgs? opened;
      final browse = FakeBrowseSource()..searchHandler = (q) async => anilist;
      await t.pumpWidget(
        MaterialApp(
          home: ReferenceSearchScreen(
            initialState: SearchScreenState.results,
            initialQuery: query,
            source: browse,
            arabic: FakeArabicSource(),
            backendMangaSearch: (q) async => [_backendTbate],
            onOpenDetails: (args) => opened = args,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 100));
      return opened;
    }

    testWidgets('arabic query surfaces TBATE manhwa', (t) async {
      await pumpSearch(t, query: 'البداية بعد النهاية', anilist: const []);
      expect(find.text('The Beginning After The End'), findsOneWidget);
    });

    testWidgets('english query shows anime seasons AND manhwa', (t) async {
      await pumpSearch(
        t,
        query: 'The Beginning After the End',
        anilist: [
          _anime(1, 'The Beginning After the End'),
          _anime(2, 'The Beginning After the End Season 2'),
        ],
      );
      expect(find.text('The Beginning After The End'), findsWidgets);
      expect(find.text('The Beginning After the End'), findsWidgets);
      expect(find.text('The Beginning After the End Season 2'), findsWidgets);
      // 3 works total: manhwa + 2 anime seasons.
      expect(find.textContaining('3'), findsWidgets);
    });
  });

  testWidgets('backend-only manga details opens chapters by title', (t) async {
    SharedPreferences.setMockInitialValues({});
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(402, 2600);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);

    final browse = FakeBrowseSource()..searchHandler = (q) async => const [];
    final arabic = FakeArabicSource()
      ..chaptersResult = const [
        Chapter('ch-260', '260', '', 10, language: 'ar'),
        Chapter('ch-1', '1', '', 10, language: 'ar'),
      ]
      ..synopsisArResult = 'قصة عربية.';
    ReaderArgs? reader;
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceDetailsScreen(
          args: DetailsArgs.fromMedia(_backendTbate),
          source: browse,
          arabic: arabic,
          comments: FakeCommentsSource(),
          onOpenReader: (args) => reader = args,
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    // No AniList match, yet the work opens (not the not-found panel)
    // and chapters resolve by title.
    expect(find.text('ما لقينا هذا العمل'), findsNothing);
    expect(find.text('The Beginning After The End'), findsWidgets);
    expect(arabic.calls, contains('chapters:The Beginning After The End'));
    await t.tap(find.text('الفصول'));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('الفصل 260'), findsOneWidget);
    await t.tap(find.textContaining('الفصل 260'));
    await t.pump(const Duration(milliseconds: 100));
    expect(reader?.title, 'The Beginning After The End');
    expect(reader?.chapter, 260);
    expect(reader?.mediaId, isNull); // no fabricated AniList id
  });
}
