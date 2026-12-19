import 'package:anivio/data/account_scope.dart';
// Search screen behaviour against fake AniList/Arabic sources: persisted
// recents, real trending, debounced search, type filters, empty/error
// states, the work sheet, and details navigation. No network.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/search_reference.dart';

import 'phase3_fakes.dart';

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

FakeBrowseSource _browse() {
  final fake = FakeBrowseSource()
    ..browseResults = [
      fakeMedia(11, 'Demon Slayer', meta: '8.7', year: 2019),
      fakeMedia(12, 'Frieren', meta: '9.0', year: 2023, genres: ['Fantasy']),
    ]
    ..searchHandler = (q) async {
      if (q.toLowerCase().contains('naruto')) return const [];
      return [
        fakeMedia(12, 'Frieren', meta: '9.0', year: 2023, genres: ['Fantasy']),
        fakeMedia(
          13,
          'Frieren Manga',
          meta: '8.8',
          year: 2020,
          manga: true,
          country: 'JP',
          chapters: 140,
          episodes: null,
        ),
        fakeMedia(
          14,
          'Solo Leveling',
          meta: '8.9',
          year: 2018,
          manga: true,
          country: 'KR',
          chapters: 200,
          episodes: null,
        ),
      ];
    };
  fake.detailsById[11] = fakeDetail(
    11,
    'Demon Slayer',
    synopsis: 'A boy joins the demon slayers.',
  );
  return fake;
}

Widget _app(
  FakeBrowseSource browse, {
  FakeArabicSource? arabic,
  SearchScreenState initialState = SearchScreenState.idle,
  String initialQuery = '',
  OpenDetails? onOpenDetails,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  home: ReferenceSearchScreen(
    initialState: initialState,
    initialQuery: initialQuery,
    source: browse,
    arabic: arabic ?? FakeArabicSource(),
    onOpenDetails: onOpenDetails,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      AccountScope.key('anivio.search.recent'): ['Jujutsu Kaisen', 'Frieren'],
    });
    await Prefs.load();
    for (final e in [...myList.entries]) {
      await myList.remove(e.id);
    }
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(402, 1400);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
  });

  testWidgets('idle shows persisted recents and real trending', (t) async {
    await t.pumpWidget(_app(_browse()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('عمليات بحث أخيرة'), findsOneWidget);
    expect(find.text('مسح الكل'), findsOneWidget);
    expect(find.text('Jujutsu Kaisen'), findsOneWidget);
    expect(find.text('رائج الآن'), findsOneWidget);
    expect(find.text('Demon Slayer'), findsOneWidget);
  });

  testWidgets('clearing all recent searches persists the empty list', (
    t,
  ) async {
    await t.pumpWidget(_app(_browse()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('مسح الكل'));
    await t.pump();
    expect(find.text('عمليات بحث أخيرة'), findsNothing);
    expect(find.text('رائج الآن'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(AccountScope.key('anivio.search.recent')), isEmpty);
  });

  testWidgets('typing debounces into results; only submit remembers the query', (
    t,
  ) async {
    final browse = _browse();
    await t.pumpWidget(_app(browse));
    await t.pump();
    await t.enterText(find.byType(TextField), 'Frieren');
    await t.pump();
    expect(find.text('جارٍ البحث…'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 520));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(_says('وجدنا 3'), findsOneWidget);
    expect(find.text('الأكثر صلة'), findsOneWidget);
    expect(browse.lastQuery, 'Frieren');
    // Typing alone must not pollute recents with partial queries.
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(AccountScope.key('anivio.search.recent'))?.first, 'Jujutsu Kaisen');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pump(const Duration(milliseconds: 100));
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(AccountScope.key('anivio.search.recent'))?.first, 'Frieren');
  });

  testWidgets('a query with no match shows the empty view and keeps chips', (
    t,
  ) async {
    await t.pumpWidget(
      _app(
        _browse(),
        initialState: SearchScreenState.empty,
        initialQuery: 'naruto',
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('لا نتائج عن'), findsOneWidget);
    expect(find.text('مانهوا'), findsOneWidget);
    expect(_says('وجدنا'), findsNothing);
  });

  testWidgets('the type chips filter anime, manga and manhwa', (t) async {
    await t.pumpWidget(
      _app(
        _browse(),
        initialState: SearchScreenState.results,
        initialQuery: 'a',
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(_says('وجدنا 3'), findsOneWidget);
    await t.tap(find.text('مانهوا').first);
    await t.pump();
    expect(_says('وجدنا 1'), findsOneWidget);
    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('Frieren Manga'), findsNothing);
  });

  // User decision: a card/row tap opens Details directly, not the
  // work sheet (the sheet is long-press only now).
  testWidgets('a trending row opens details, not the sheet', (t) async {
    DetailsArgs? opened;
    await t.pumpWidget(_app(_browse(), onOpenDetails: (a) => opened = a));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.ensureVisible(find.text('Demon Slayer'));
    await t.pump();
    await t.tap(find.text('Demon Slayer'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(opened?.id, 11);
    expect(opened?.title, 'Demon Slayer');
    expect(opened?.manga, isFalse);
    expect(find.text('ترجمة عربية متاحة'), findsNothing);
    expect(find.text('شاهد الآن'), findsNothing);
  });

  testWidgets('search error retries, then a result opens details', (t) async {
    final browse = _browse()..searchError = ApiException('boom', status: 500);
    browse.searchHandler = null;
    DetailsArgs? opened;
    await t.pumpWidget(
      _app(
        browse,
        initialState: SearchScreenState.results,
        initialQuery: 'Frieren',
        onOpenDetails: (a) => opened = a,
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('ما قدرنا نجيب البيانات'), findsOneWidget);
    browse
      ..searchError = null
      ..searchResults = [fakeMedia(12, 'Frieren', meta: '9.0', year: 2023)];
    await t.tap(find.text('حاول مرة ثانية'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(_says('وجدنا 1'), findsOneWidget);
    await t.tap(find.text('Frieren').last);
    await t.pump();
    expect(opened?.id, 12);
    expect(opened?.title, 'Frieren');
    expect(opened?.manga, isFalse);
  });
}
