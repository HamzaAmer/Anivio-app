// The appearance screen's bottom-bar choice reaches the one shared bar.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/nav_colour.dart';
import 'package:anivio/glass/app_glass.dart'
    show liquidGlassN, liquidGlassStyleN;
import 'package:anivio/screens/appearance_reference.dart';
import 'package:anivio/screens/new_shell.dart';

import 'fake_auth.dart';
import 'phase3_fakes.dart';

Finder _fill(Color c) =>
    find.byWidgetPredicate((w) => w is ColoredBox && w.color == c);

/// The shell draws with Thmanyah Sans and Inter; without them its rows overflow and
/// the test would fail on a font, not on the bar.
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
  setUpAll(_loadFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    navColourN.value = NavColour.glass;
    liquidGlassN.value = false;
    liquidGlassStyleN.value = 1;
  });

  test('the choice is remembered on the device', () async {
    await NavColourSetting.load();
    expect(navColourN.value, NavColour.black);

    await NavColourSetting.save(NavColour.crimson);
    expect(navColourN.value, NavColour.crimson);

    navColourN.value = NavColour.glass;
    await NavColourSetting.load();
    expect(navColourN.value, NavColour.crimson);
  });

  testWidgets('the appearance swatches write the shared setting', (t) async {
    await t.pumpWidget(const MaterialApp(home: ReferenceAppearanceScreen()));
    await t.pump();
    await t.ensureVisible(find.text('قرمزي'));
    await t.pump();
    await t.tap(find.text('قرمزي'));
    await t.pump();
    expect(navColourN.value, NavColour.crimson);

    await t.ensureVisible(find.text('أسود صلب'));
    await t.pump();
    await t.tap(find.text('أسود صلب'));
    await t.pump();
    expect(navColourN.value, NavColour.black);
  });

  testWidgets('the bar paints the chosen colour and keeps its shape', (
    t,
  ) async {
    // A finished install, so the shell shows its tabs and its bar.
    SharedPreferences.setMockInitialValues({FirstRun.key: true, 'guest_assistant_name_chosen_v1': true});
    await FirstRun.load();
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final works = [fakeMedia(1, 'Seeded Show')];
    catalog.value = CatalogState(
      LoadStatus.ready,
      snapshot: CatalogSnapshot(
        trending: works,
        popular: works,
        source: CatalogSource.anilist,
      ),
    );
    trendingFeed.seed(works, more: false);
    popularFeed.seed(works, more: false);
    topRatedFeed.seed(works, more: false);
    mangaFeed.seed(const [], more: false);
    manhwaFeed.seed(const [], more: false);
    airedFeed.items.value = [AiredEpisode(works.first, 1, DateTime.now())];
    airedFeed.ended.value = true;
    airedFeed.failed.value = false;
    await t.pumpWidget(
      MaterialApp(
        home: NewShell(
          onToggleLocale: _noop,
          onToggleTheme: _noop,
          browseSource: FakeBrowseSource(),
          arabicSource: FakeArabicSource(),
          commentsSource: FakeCommentsSource()..signedIn = false,
          communitySource: FakeCommunitySource()..signedIn = false,
          importer: FakeImporter(),
          auth: FakeAuthGateway()..signedIn = true,
          airedLoader: () async => const [],
        ),
      ),
    );
    await t.pump();

    // Glassy colour with Liquid Glass off (the approved default) paints
    // the solid black capsule. With glass on, every colour frosts —
    // covered in glass_light_sheet_test.dart.
    expect(_fill(navSwatchBlack), findsOneWidget);

    navColourN.value = NavColour.black;
    await t.pump();
    expect(_fill(navSwatchBlack), findsOneWidget);

    navColourN.value = NavColour.crimson;
    await t.pump();
    expect(_fill(navSwatchCrimson), findsOneWidget);
    expect(_fill(navSwatchBlack), findsNothing);

    // Back to glass with Liquid Glass on leaves the bar's own (frosted)
    // surface alone: no flat fill at all.
    liquidGlassN.value = true;
    navColourN.value = NavColour.glass;
    await t.pump();
    expect(_fill(navSwatchCrimson), findsNothing);
    expect(_fill(navSwatchBlack), findsNothing);
  });
}

void _noop() {}
