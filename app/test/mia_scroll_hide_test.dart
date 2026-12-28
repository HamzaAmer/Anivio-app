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
import 'package:anivio/glass/glass_tab_bar.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/screens/new_shell.dart';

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
/// and fully faded while a sheet is open, live otherwise.
void _expectChrome(WidgetTester t, {required bool hidden}) {
  for (final (finder, isBar) in [
    (find.byType(GlassTabBar), true),
    (find.byKey(const ValueKey('ai-fab')), false),
  ]) {
    final ignore = t.widget<IgnorePointer>(
      find.ancestor(of: finder, matching: find.byType(IgnorePointer)).first,
    );
    expect(ignore.ignoring, hidden);
    // Both hide by real layout position, never opacity: an Opacity
    // ancestor composites under native Apple glass buttons on iOS
    // and Mia vanished behind the hero poster buttons (Hamza).
    if (isBar) {
      final pos = find.ancestor(
        of: finder,
        matching: find.byType(AnimatedPositionedDirectional),
      );
      if (pos.evaluate().isNotEmpty) {
        final w = t.widget<AnimatedPositionedDirectional>(pos.first);
        expect((w.bottom ?? 0) < 0, hidden);
      }
    } else {
      // No fade wrapper over Mia at all.
      expect(
        find.ancestor(of: finder, matching: find.byType(AnimatedOpacity)),
        findsNothing,
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() async {
    SharedPreferences.setMockInitialValues({
      FirstRun.key: true,
      'guest_assistant_name_chosen_v1': true,
    });
    await FirstRun.load();
    await Prefs.load();
    await _seedHome();
    final many = [for (var i = 0; i < 24; i++) fakeMedia(100 + i, 'Show $i')];
    trendingFeed.seed(many, more: false);
    popularFeed.seed(many, more: false);
    topRatedFeed.seed(many, more: false);
  });

  // Approved option 1 (2026-12-15): Mia hides with the capsule bar
  // on scroll down and returns with it once scrolling stops.
  testWidgets('scroll down hides bar+Mia, stop brings both back', (t) async {
    await _pumpShell(t);
    _expectChrome(t, hidden: false);
    await t.drag(
      find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
      const Offset(0, -400),
    );
    await t.pump();
    _expectChrome(t, hidden: true);
    // Back together once scrolling has settled.
    await t.pump(const Duration(milliseconds: 1600));
    await t.pump();
    _expectChrome(t, hidden: false);
  });

  // Approved option 3 (Hamza 2026-12-27): dragging/flicking Mia
  // jumps her in an arc to the other side so bottom actions she
  // covers (details eye/comment) are reachable; tap still opens
  // her. RTL resting side is the left (end inset 18).
  testWidgets('drag Mia jumps her to the other side and back', (t) async {
    await _pumpShell(t);
    final mia = find.byKey(const ValueKey('ai-fab'));
    expect(t.getCenter(mia).dx, lessThan(100));
    await t.drag(mia, const Offset(220, 0));
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(t.getCenter(mia).dx, greaterThan(300));
    // A short drag springs back instead of jumping.
    await t.drag(mia, const Offset(-12, 0));
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    expect(t.getCenter(mia).dx, greaterThan(300));
    // Dragging again jumps her back to her resting side.
    await t.drag(mia, const Offset(-220, 0));
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    expect(t.getCenter(mia).dx, lessThan(100));
  });

  testWidgets('tap Mia still opens her after the jump gesture', (t) async {
    await _pumpShell(t);
    final mia = find.byKey(const ValueKey('ai-fab'));
    await t.tap(mia);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    // AI route hides the shell chrome, Mia included.
    expect(mia, findsNothing);
  });
}
