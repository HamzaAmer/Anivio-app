// Bottom sheets vs the capsule bar: sheets are built inside their
// screens, under the shell chrome (capsule + Mia), so the shell hides
// that chrome while any sheet is open. These tests open the two
// list-status sheets from the screenshot report — the details sheet
// and the long-pressed-poster sheet — and tap their last option,
// which sits exactly where the capsule bar was.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/design/anivio_sheet.dart';
import 'package:anivio/glass/glass_tab_bar.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/screens/real_data_widgets.dart' show PosterCard;

import 'fake_auth.dart';
import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

/// The app's real faces, so text measures as it does on device.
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

Future<void> _seedHome() async {
  for (final e in [...myList.entries]) {
    await myList.remove(e.id);
  }
  lastEpisode.value = const {};
  final trending = [fakeMedia(42, 'Wired Season Show', meta: '8.7')];
  catalog.value = CatalogState(
    LoadStatus.ready,
    snapshot: CatalogSnapshot(
      trending: trending,
      popular: trending,
      source: CatalogSource.anilist,
    ),
  );
  trendingFeed.seed(trending, more: false);
  popularFeed.seed(trending, more: false);
  topRatedFeed.seed(trending, more: false);
  mangaFeed.seed(const [], more: false);
  manhwaFeed.seed(const [], more: false);
  airedFeed.items.value = [AiredEpisode(trending.first, 1, DateTime.now())];
  airedFeed.ended.value = true;
  airedFeed.failed.value = false;
}

Future<void> _pumpShell(WidgetTester t) async {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final browse = FakeBrowseSource()
    ..browseResults = [fakeMedia(42, 'Wired Season Show', meta: '8.7')];
  browse.detailsById[42] = fakeDetail(42, 'Wired Season Show', episodes: 12);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: NewShell(
        onToggleLocale: () {},
        onToggleTheme: () {},
        browseSource: browse,
        arabicSource: FakeArabicSource()..episodesResult = const [1, 2],
        commentsSource: FakeCommentsSource()..signedIn = false,
        communitySource: FakeCommunitySource()..signedIn = false,
        importer: FakeImporter(),
        auth: FakeAuthGateway()..signedIn = true,
        airedLoader: () async => const [],
        playerSource: FakeStreamSource()
          ..episodeNumbers = const [1, 2]
          ..variants = [fakeVariant('720p')],
        playerBackend: FakePlayerBackend(),
      ),
    ),
  );
  await t.pump();
}

/// The capsule bar and Mia, as the shell wraps them: pointer-ignoring
/// and slid off by layout while a sheet is open, live otherwise.
/// Mia has no opacity wrapper — a compositing layer put her under
/// native Apple glass on iOS (Hamza); she hides by position only.
void _expectChrome(WidgetTester t, {required bool hidden}) {
  for (final (finder, isBar) in [
    (find.byType(GlassTabBar), true),
    (find.byKey(const ValueKey('ai-fab')), false),
  ]) {
    final ignore = t.widget<IgnorePointer>(
      find.ancestor(of: finder, matching: find.byType(IgnorePointer)).first,
    );
    expect(ignore.ignoring, hidden);
    if (isBar) {
      final pos = t.widget<AnimatedPositionedDirectional>(
        find
            .ancestor(
              of: finder,
              matching: find.byType(AnimatedPositionedDirectional),
            )
            .first,
      );
      expect((pos.bottom ?? 0) < 0, hidden);
    } else {
      expect(
        find.ancestor(of: finder, matching: find.byType(AnimatedOpacity)),
        findsNothing,
      );
      final pos = t.widget<Positioned>(
        find.ancestor(of: finder, matching: find.byType(Positioned)).first,
      );
      expect((pos.bottom ?? 0) < 0, hidden, reason: 'mia bottom=${pos.bottom} left=${pos.left} top=${pos.top}');
    }
  }
}

Future<void> _tapText(WidgetTester t, String text) async {
  final finder = find.text(text).first;
  await t.ensureVisible(finder);
  await t.pump();
  await t.tap(finder);
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({FirstRun.key: true, 'guest_assistant_name_chosen_v1': true});
    await FirstRun.load();
    await Prefs.load();
    await _seedHome();
    expect(anivioOpenSheetCount.value, 0);
  });

  testWidgets('gate counts while mounted and releases on unmount', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: AnivioSheetChromeGate(child: SizedBox.expand()),
      ),
    );
    await t.pump();
    expect(anivioOpenSheetCount.value, 1);
    await t.pumpWidget(const MaterialApp(home: SizedBox.expand()));
    await t.pump();
    expect(anivioOpenSheetCount.value, 0);
  });

  testWidgets('details status sheet hides chrome, last option tappable', (
    t,
  ) async {
    await _pumpShell(t);
    _expectChrome(t, hidden: false);

    await _tapText(t, 'Wired Season Show');
    await _tapText(t, 'أضف لمكتبتي');
    expect(find.text('حالة العمل في مكتبتك'), findsOneWidget);
    // Mia slides off by layout (300ms); let it land before asserting.
    await t.pump(const Duration(milliseconds: 400));
    _expectChrome(t, hidden: true);

    // The last option sits where the capsule bar was; the tap must
    // land on the sheet, not the bar.
    await _tapText(t, 'تركته');
    expect(myList.of(42)?.status, 'dropped');
    expect(find.text('حالة العمل في مكتبتك'), findsNothing);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump();
    _expectChrome(t, hidden: false);
    expect(anivioOpenSheetCount.value, 0);
  });

  testWidgets('poster long-press sheet hides chrome, last option tappable', (
    t,
  ) async {
    await _pumpShell(t);
    _expectChrome(t, hidden: false);

    // Poster rows are lazy slivers below the hero: scroll them in.
    for (
      var i = 0;
      i < 6 && find.byType(PosterCard).evaluate().isEmpty;
      i++
    ) {
      await t.drag(find.byType(CustomScrollView).first, const Offset(0, -500));
      await t.pump(const Duration(milliseconds: 300));
    }
    final poster = find.byType(PosterCard).first;
    await t.ensureVisible(poster);
    await t.pump();
    await t.longPress(poster);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    expect(find.text('حالة العمل في مكتبتك'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 400));
    _expectChrome(t, hidden: true);

    await _tapText(t, 'تركته');
    expect(myList.of(42)?.status, 'dropped');
    expect(find.text('حالة العمل في مكتبتك'), findsNothing);
    // The dialog route's reverse transition must finish before the
    // gate unmounts and releases the chrome, and Mia's 300ms layout
    // slide back must land.
    await t.pump(const Duration(milliseconds: 700));
    await t.pump(const Duration(milliseconds: 500));
    _expectChrome(t, hidden: false);
    expect(anivioOpenSheetCount.value, 0);
  });

  testWidgets('sheet drags closed from anywhere, taps still work', (t) async {
    var dismissed = 0;
    var tapped = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            AnivioSheetLayer(
              onDismiss: () => dismissed++,
              child: Container(
                height: 420,
                color: const Color(0xFF141418),
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      const SizedBox(height: 60),
                      GestureDetector(
                        onTap: () => tapped++,
                        child: const SizedBox(
                          height: 60,
                          child: Center(child: Text('زر داخل الورقة')),
                        ),
                      ),
                      const SizedBox(height: 240),
                      const Text('آخر الورقة'),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 350));
    // Tap inside still taps.
    await t.tap(find.text('زر داخل الورقة'));
    await t.pump();
    expect(tapped, 1);
    expect(dismissed, 0);
    // Short drag from the body springs back.
    await t.timedDrag(find.text('زر داخل الورقة'), const Offset(0, 60), const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 400));
    expect(dismissed, 0);
    // A sideways swipe drifting down is not a dismissal.
    await t.timedDrag(find.text('زر داخل الورقة'), const Offset(260, 140), const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 400));
    expect(dismissed, 0);
    // Long drag from the body (not the handle) dismisses.
    await t.timedDrag(find.text('زر داخل الورقة'), const Offset(0, 220), const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
    expect(dismissed, 1);
  });

  testWidgets('sheet enters and scrim-tap dismisses smoothly, no snap',
      (t) async {
    var dismissed = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            AnivioSheetLayer(
              onDismiss: () => dismissed++,
              child: Container(
                height: 300,
                color: const Color(0xFF141418),
                child: const Center(child: Text('ورقة')),
              ),
            ),
          ],
        ),
      ),
    );
    // Entrance: still rising shortly after mount, settled by 300ms.
    final startY = t.getTopLeft(find.text('ورقة')).dy;
    await t.pump(const Duration(milliseconds: 350));
    final settledY = t.getTopLeft(find.text('ورقة')).dy;
    expect(startY, greaterThan(settledY));
    // Scrim tap: dismissal animates out, not instant.
    await t.tapAt(const Offset(200, 60));
    await t.pump(const Duration(milliseconds: 60));
    expect(dismissed, 0);
    await t.pump(const Duration(milliseconds: 1200));
    expect(dismissed, 1);
  });
}
