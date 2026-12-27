// Backend manga catalog merged into app search (TBATE device bugs):
// Arabic «البداية بعد النهاية» found nothing (AniList has no Arabic
// titles) and the English title showed only the 2 anime seasons,
// the manhwa missing. Both queries must surface the manhwa, deduped
// against AniList's own manga entry but never against the anime.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/my_list.dart';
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

/// Sheet entrance is a real 340ms full-height rise: a mounting
/// frame first, then stepped time. One pump(300) mounts the sheet
/// at t=0 a full sheet-height below the edge, so option taps miss.
Future<void> _settleSheet(WidgetTester t) async {
  await t.pump();
  for (var i = 0; i < 7; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _resetLocalFor(int id) async {
  SharedPreferences.setMockInitialValues({});
  await myList.remove(id);
  await historyStore.setRating(id, null);
  await historyStore.setRead(id, 260, false);
  await historyStore.setRead(id, 1, false);
}

Future<void> _pumpDetails(
  WidgetTester t, {
  required DetailsArgs args,
  required FakeBrowseSource browse,
  FakeArabicSource? arabic,
  FakeCommentsSource? comments,
  void Function(ReaderArgs)? onOpenReader,
}) async {
  SharedPreferences.setMockInitialValues({});
  final view = TestWidgetsFlutterBinding.ensureInitialized()
      .platformDispatcher
      .views
      .first;
  view.physicalSize = const Size(402, 3400);
  view.devicePixelRatio = 1.0;
  addTearDown(view.resetPhysicalSize);
  addTearDown(view.resetDevicePixelRatio);
  await t.pumpWidget(
    MaterialApp(
      home: ReferenceDetailsScreen(
        args: args,
        source: browse,
        arabic:
            arabic ??
            (FakeArabicSource()
              ..chaptersResult = const [
                Chapter('ch-260', '260', '', 10, language: 'ar'),
                Chapter('ch-1', '1', '', 10, language: 'ar'),
              ]
              ..synopsisArResult = 'قصة عربية.'),
        comments: comments ?? FakeCommentsSource(),
        onOpenReader: onOpenReader,
      ),
    ),
  );
  await t.pump();
}

void main() {
  group('mergeSearchResults', () {
    test('backend hit parses with a synthetic negative id', () {
      expect(_backendTbate.id, isNotNull);
      expect(isSyntheticWorkId(_backendTbate.id), isTrue);
      expect(_backendTbate.id, greaterThanOrEqualTo(syntheticWorkIdMin));
      expect(_backendTbate.id, lessThanOrEqualTo(syntheticWorkIdMax));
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
      expect(merged.map((m) => m.id), [_backendTbate.id, 1, 2]);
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
      expect(appended.map((m) => m.id), [_backendTbate.id, 1, 4]);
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
    view.physicalSize = const Size(402, 3400);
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
    // Synthetic negative id keys reader progress/library/comments;
    // it is never an AniList id.
    expect(reader?.mediaId, _backendTbate.id);
    expect(isSyntheticWorkId(reader?.mediaId), isTrue);
    expect(reader?.cover, 'https://c/tbate.jpg');
  });

  group('synthetic backend-only id', () {
    test('stable across case/punctuation/chapter rows, always negative', () {
      final a = backendMangaSyntheticId('The Beginning After The End');
      expect(a, backendMangaSyntheticId('the beginning after the end!'));
      expect(
        a,
        backendMangaMedia({
          'title': 'The Beginning After The End - Chapter 259',
        })!.id,
      );
      expect(a, lessThanOrEqualTo(syntheticWorkIdMax));
      expect(a, greaterThanOrEqualTo(syntheticWorkIdMin));
      expect(isAniListWorkId(a), isFalse);
    });

    test('distinct by title, medium, season and movie scope', () {
      final manga = backendMangaSyntheticId('The Beginning After The End');
      expect(backendMangaSyntheticId('Solo Leveling'), isNot(manga));
      expect(
        syntheticWorkId('The Beginning After The End', manga: false),
        isNot(manga),
      );
      expect(
        syntheticWorkId('Some Show Season 2', manga: false),
        isNot(syntheticWorkId('Some Show', manga: false)),
      );
      expect(
        syntheticWorkId('Some Show 2nd Season', manga: false),
        syntheticWorkId('Some Show Season 2', manga: false),
      );
      expect(
        syntheticWorkId('Some Show (Movie)', manga: false),
        isNot(syntheticWorkId('Some Show', manga: false)),
      );
    });

    test('arabic display title keys on the latin alternate', () {
      final arabic = backendMangaMedia({
        'title': 'البداية بعد النهاية',
        'alt_titles': ['The Beginning After The End'],
      })!;
      expect(arabic.id, _backendTbate.id);
    });
  });

  testWidgets('backend-only details opens immediately, buttons live', (
    t,
  ) async {
    final id = _backendTbate.id!;
    await _resetLocalFor(id);
    addTearDown(() => _resetLocalFor(id));
    // AniList exact resolve hangs: the page must not wait for it.
    final resolve = Completer<List<Media>>();
    final browse = FakeBrowseSource()..searchHandler = (q) => resolve.future;
    final comments = FakeCommentsSource();
    ReaderArgs? reader;
    await _pumpDetails(
      t,
      args: DetailsArgs.fromMedia(_backendTbate),
      browse: browse,
      comments: comments,
      onOpenReader: (args) => reader = args,
    );
    // Immediate title-based page with live actions.
    expect(find.text('The Beginning After The End'), findsWidgets);
    expect(find.text('أضف لمكتبتي'), findsOneWidget);
    expect(find.text('قيّم'), findsOneWidget);
    expect(find.text('قصة عربية.'), findsOneWidget);

    await t.tap(find.text('أضف لمكتبتي'));
    await _settleSheet(t);
    await t.tap(find.text('أقرأها لاحقاً'));
    await t.pump(const Duration(milliseconds: 300));
    expect(myList.of(id)?.status, 'planned');
    expect(find.text('أقرأها لاحقاً'), findsWidgets);

    await t.ensureVisible(find.text('قيّم'));
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.text('قيّم'));
    await t.pump(const Duration(milliseconds: 900));
    expect(find.text('قيّم هذا العمل'), findsOneWidget);
    await t.ensureVisible(find.text('9'));
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.text('9'));
    await t.pump(const Duration(milliseconds: 350));
    expect(historyStore.ratingOf(id), 9);
    expect(find.text('قيّمته 9'), findsOneWidget);

    await t.tap(find.bySemanticsLabel('التعليقات'));
    await _settleSheet(t);
    expect(find.text('تعليقات الفصل 1'), findsOneWidget);
    expect(comments.calls, contains('list:$id:chapter:1:0'));
    await t.enterText(find.byType(TextField), 'تعليق تجريبي');
    await t.testTextInput.receiveAction(TextInputAction.send);
    await t.pump(const Duration(milliseconds: 300));
    expect(comments.calls, contains('post:$id:chapter:1:تعليق تجريبي'));
    // Close the sheet by dragging it down.
    await t.drag(find.text('تعليقات الفصل 1'), const Offset(0, 700));
    for (var i = 0; i < 24; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    await t.ensureVisible(find.text('الفصول'));
    await t.pump(const Duration(milliseconds: 350));
    await t.tap(find.text('الفصول'));
    await t.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('الفصل 260'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('تعليم الفصل 260 كمُشاهَد'));
    await t.pump(const Duration(milliseconds: 100));
    expect(historyStore.isRead(id, 260), isTrue);
    await t.tap(find.bySemanticsLabel('تعليقات الفصل 260'));
    await _settleSheet(t);
    expect(comments.calls, contains('list:$id:chapter:260:0'));
    await t.drag(find.text('تعليقات الفصل 260'), const Offset(0, 700));
    for (var i = 0; i < 24; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    await t.tap(find.textContaining('الفصل 260'));
    await t.pump(const Duration(milliseconds: 100));
    expect(reader?.mediaId, id);
    expect(reader?.cover, 'https://c/tbate.jpg');

    // AniList answering later merges its metadata in but must not
    // upgrade over the data created under the synthetic key.
    browse.detailsById[777] = fakeDetail(
      777,
      'The Beginning After the End',
      chapters: 260,
      characters: const [CharacterInfo(name: 'Arthur Leywin')],
    );
    resolve.complete([_manhwa(777, 'The Beginning After the End')]);
    await t.pump(const Duration(milliseconds: 300));
    expect(browse.calls, contains('detail:777'));
    expect(myList.of(id), isNotNull);
    expect(myList.of(777), isNull);
    expect(historyStore.ratingOf(id), 9);
  });

  testWidgets('untouched backend-only page upgrades to AniList twin', (
    t,
  ) async {
    final id = _backendTbate.id!;
    await _resetLocalFor(id);
    await _resetLocalFor(777);
    addTearDown(() => _resetLocalFor(id));
    addTearDown(() => _resetLocalFor(777));
    final browse = FakeBrowseSource()
      ..searchHandler = ((q) async => [
        _manhwa(777, 'The Beginning After the End'),
      ])
      ..detailsById[777] = fakeDetail(
        777,
        'The Beginning After the End',
        chapters: 260,
        similar: [fakeMedia(778, 'Similar Work', manga: true)],
      );
    await _pumpDetails(
      t,
      args: DetailsArgs.fromMedia(_backendTbate),
      browse: browse,
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(browse.calls, contains('detail:777'));
    // Rich detail landed: similar works from AniList show.
    expect(find.text('Similar Work'), findsWidgets);
    // Saving now keys on the real AniList id, not the synthetic.
    await t.tap(find.text('أضف لمكتبتي'));
    await _settleSheet(t);
    await t.tap(find.text('أقرأها لاحقاً'));
    await t.pump(const Duration(milliseconds: 300));
    expect(myList.of(777)?.status, 'planned');
    expect(myList.of(id), isNull);
  });

  testWidgets('library tap on negative id merges twin stats/characters', (
    t,
  ) async {
    final id = _backendTbate.id!;
    await _resetLocalFor(id);
    addTearDown(() => _resetLocalFor(id));
    await myList.set(
      ListEntry(
        id: id,
        manga: true,
        title: _backendTbate.name,
        cover: _backendTbate.cover,
        status: 'reading',
      ),
    );
    final browse = FakeBrowseSource()
      ..searchHandler = ((q) async => [_manhwa(777, _backendTbate.name)])
      ..detailsById[777] = fakeDetail(
        777,
        _backendTbate.name,
        chapters: 260,
        characters: const [CharacterInfo(name: 'Arthur Leywin')],
      );
    await _pumpDetails(
      t,
      args: DetailsArgs(
        id: id,
        title: _backendTbate.name,
        manga: true,
        cover: _backendTbate.cover,
      ),
      browse: browse,
    );
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text(_backendTbate.name), findsWidgets);
    expect(find.text('أقرأ الآن'), findsWidgets);
    // Exact twin metadata merged (stats/characters real), library
    // key stays the synthetic id.
    expect(browse.calls, contains('detail:777'));
    expect(find.text('40 صوت'), findsWidgets);
    expect(myList.of(id), isNotNull);
    expect(myList.of(777), isNull);
    await t.ensureVisible(find.text('الشخصيات والطاقم'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('الشخصيات والطاقم'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Arthur Leywin'), findsWidgets);
    expect(find.text('لا بيانات شخصيات بعد'), findsNothing);
    await t.tap(find.text('الفصول'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('الفصل 260'), findsOneWidget);
  });

  // Device regression 2026-12-23: TBATE saved + rated 10, labelled
  // manhwa, but Statistics/Characters empty and no similar works.
  // Root cause: the comic has NO AniList manga entry (English-
  // language original, excluded by AniList policy) — only the
  // anime exists, and the medium filter rejected it, so the
  // 780a543 merge never ran. The exact-title adaptation must
  // merge its metadata in without moving the synthetic key.
  testWidgets(
    'saved+rated synthetic, anime-only twin merges stats/characters',
    (t) async {
      final id = _backendTbate.id!;
      await _resetLocalFor(id);
      addTearDown(() => _resetLocalFor(id));
      await myList.set(
        ListEntry(
          id: id,
          manga: true,
          manhwa: true,
          title: _backendTbate.name,
          cover: _backendTbate.cover,
          status: 'reading',
        ),
      );
      await historyStore.setRating(id, 10);
      final browse = FakeBrowseSource()
        // AniList reality: anime + its season 2, no manga entry.
        ..searchHandler = ((q) async => [
          _anime(777, 'The Beginning After the End'),
          _anime(778, 'The Beginning After the End Season 2'),
        ])
        ..detailsById[777] = fakeDetail(
          777,
          'The Beginning After the End',
          episodes: 12,
          characters: const [CharacterInfo(name: 'Arthur Leywin')],
          similar: [fakeMedia(779, 'Similar Work')],
        );
      await _pumpDetails(
        t,
        args: DetailsArgs(
          id: id,
          title: _backendTbate.name,
          manga: true,
          cover: _backendTbate.cover,
          kind: 'manhwa',
        ),
        browse: browse,
      );
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      // Adaptation metadata landed: votes in the header, similar
      // works, characters — no empty states.
      expect(browse.calls, contains('detail:777'));
      expect(find.text('40 صوت'), findsWidgets);
      expect(find.text('لا أصوات بعد'), findsNothing);
      expect(find.text('Similar Work'), findsWidgets);
      await t.ensureVisible(find.text('الشخصيات والطاقم'));
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('الشخصيات والطاقم'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Arthur Leywin'), findsWidgets);
      expect(find.text('لا بيانات شخصيات بعد'), findsNothing);
      // User data and identity never moved: synthetic key, rating
      // 10, manhwa classification, chapters still this work's.
      expect(myList.of(id), isNotNull);
      expect(myList.of(777), isNull);
      expect(historyStore.ratingOf(id), 10);
      expect(find.text('قيّمته 10'), findsWidgets);
      await t.tap(find.text('الفصول'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('الفصل 260'), findsOneWidget);
      expect(find.textContaining('12 حلقة'), findsNothing);
    },
  );

  testWidgets('backend search prefetches while typing, reused by run', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(402, 1400);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    final backendCalls = <String>[];
    final browse = FakeBrowseSource()..searchHandler = (q) async => const [];
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceSearchScreen(
          source: browse,
          arabic: FakeArabicSource(),
          backendMangaSearch: (q) async {
            backendCalls.add(q);
            return [_backendTbate];
          },
          onOpenDetails: (_) {},
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.enterText(find.byType(TextField), 'البداية بعد النهاية');
    await t.pump(const Duration(milliseconds: 179));
    expect(backendCalls, isEmpty);
    await t.pump(const Duration(milliseconds: 1));
    // Started during suggesting, before the 520ms search run.
    expect(backendCalls, ['البداية بعد النهاية']);
    await t.pump(const Duration(milliseconds: 340));
    await t.pump(const Duration(milliseconds: 200));
    // The run reused the prefetched search: still one backend call,
    // and the merged result shows.
    expect(backendCalls, hasLength(1));
    expect(find.text('The Beginning After The End'), findsWidgets);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('stale backend prefetch is discarded', (t) async {
    SharedPreferences.setMockInitialValues({});
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(402, 1400);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    final backendCalls = <String>[];
    final pending = <String, Completer<List<Media>>>{};
    final browse = FakeBrowseSource()..searchHandler = (q) async => const [];
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceSearchScreen(
          source: browse,
          arabic: FakeArabicSource(),
          backendMangaSearch: (q) {
            backendCalls.add(q);
            return (pending[q] = Completer<List<Media>>()).future;
          },
          onOpenDetails: (_) {},
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.enterText(find.byType(TextField), 'Alpha Work');
    await t.pump(const Duration(milliseconds: 180));
    expect(backendCalls, ['Alpha Work']);
    await t.enterText(find.byType(TextField), 'Beta Work');
    await t.pump(const Duration(milliseconds: 180));
    expect(backendCalls, ['Alpha Work', 'Beta Work']);
    pending['Alpha Work']!.complete([
      Media('Alpha Backend', '', manga: true, id: -1000000002),
    ]);
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Alpha Backend', findRichText: true), findsNothing);
    pending['Beta Work']!.complete([
      Media('Beta Backend', '', manga: true, id: -1000000003),
    ]);
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Beta Backend', findRichText: true), findsWidgets);
    // Debounced run reuses Beta's prefetched search.
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 200));
    expect(backendCalls, ['Alpha Work', 'Beta Work']);
    expect(find.text('Beta Backend', findRichText: true), findsWidgets);
    expect(find.text('Alpha Backend', findRichText: true), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  group('TBATE kind + metadata merge', () {
    test('backend long-strip kind classifies manhwa, not manga', () {
      final m = backendMangaMedia({
        'title': 'The Beginning After The End',
        'kind': 'manhwa',
        'alt_titles': ['The Beginning After the End'],
      })!;
      expect(m.kind, 'manhwa');
      expect(m.medium, 'manhwa');
      final tagged = backendMangaMedia({
        'title': 'The Beginning After The End',
        'tags': ['Long Strip', 'Web Comic'],
      })!;
      expect(tagged.medium, 'manhwa');
      final jp = backendMangaMedia({
        'title': 'One Piece',
        'original_language': 'ja',
      })!;
      expect(jp.medium, 'manga');
    });

    test('twin metadata merges stats/characters, identity kept', () {
      const base = RichDetail(
        title: 'The Beginning After The End',
        cover: 'https://c/tbate.jpg',
        kind: 'manhwa',
      );
      const twin = RichDetail(
        id: 105398,
        title: 'The Beginning After the End',
        format: 'MANGA',
        country: 'US',
        averageScore: 84,
        characters: [CharacterInfo(name: 'Arthur Leywin')],
        similar: [Media('Solo Leveling', '', id: 1, manga: true)],
        scoreDistribution: {80: 100, 90: 50},
        statusDistribution: {'CURRENT': 200},
      );
      final merged = base.withMetadataFrom(twin);
      expect(merged.id, isNull);
      expect(merged.cover, 'https://c/tbate.jpg');
      expect(merged.isManhwa, isTrue);
      expect(merged.voteCount, 150);
      expect(merged.characters.single.name, 'Arthur Leywin');
      expect(merged.similar.single.name, 'Solo Leveling');
      expect(merged.averageScore, 84);
    });
  });
}
