// Perf regression: long unit/library lists must build lazily.
// A 1200-chapter details tab and a 300-row library used to build
// every row up front (SingleChildScrollView + Column); now only
// rows near the viewport exist in the tree.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/models.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/screens/details_reference.dart';
import 'package:anivio/screens/library_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'phase3_fakes.dart';

Future<void> _pump(WidgetTester t, Widget child, {double width = 402}) async {
  t.view.physicalSize = Size(width, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 150));
}

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  final loader = FontLoader('Inter');
  final file = File('assets/fonts/Inter-Variable.ttf');
  if (file.existsSync()) {
    loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
  }
  await loader.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
    for (final e in [...myList.entries]) {
      await myList.remove(e.id);
    }
  });

  testWidgets('details 1200 chapters build only near-viewport rows', (t) async {
    final browse = FakeBrowseSource();
    browse.detailsById[900] = fakeDetail(
      900,
      'Huge Manga',
      episodes: null,
      chapters: 1200,
    );
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(id: 900, title: 'Huge Manga', manga: true),
        source: browse,
        arabic: FakeArabicSource()
          ..chaptersResult = [
            for (var i = 1; i <= 1200; i++)
              Chapter('c$i', '$i', '', 10, language: 'ar'),
          ],
        comments: FakeCommentsSource(),
      ),
      // Wider than a phone: the pre-existing rating-card row
      // overflows by 15px at 402 in the test font metrics
      // (also on the unmodified screen); width does not affect
      // the laziness being proven.
      width: 800,
    );
    final tab = find.text('الفصول');
    await t.ensureVisible(tab);
    await t.pump();
    await t.tap(tab);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));

    // Oldest first: chapter 1 is built, the far end is not, and
    // only a viewport's worth of rows exists.
    expect(find.text('الفصل 1'), findsOneWidget);
    expect(find.text('الفصل 1200'), findsNothing);
    expect(find.text('ترجمة عربية').evaluate().length, lessThan(50));
    expect(find.byType(SliverList), findsWidgets);
  });

  testWidgets('library 300 rows build only near-viewport rows', (t) async {
    for (var i = 0; i < 300; i++) {
      await myList.set(
        ListEntry(
          id: 1000 + i,
          manga: false,
          title: 'Lib $i',
          cover: '',
          status: 'watching',
          totalUnits: 12,
        ),
      );
    }
    await _pump(t, const ReferenceLibraryScreen());
    await t.pump(const Duration(milliseconds: 1000));

    // Newest first: the last added row leads, the first added is
    // far below and not built.
    expect(find.text('Lib 299'), findsOneWidget);
    expect(find.text('Lib 0'), findsNothing);
    final built = find
        .byWidgetPredicate(
          (w) => w is Text && (w.data ?? '').startsWith('Lib '),
        )
        .evaluate()
        .length;
    expect(built, lessThan(50));
  });
}
