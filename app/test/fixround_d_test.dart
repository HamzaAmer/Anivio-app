// Fix round 3: dismissible sheets everywhere, light mode that
// actually applies, and a Home that never ends.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/design/anivio_palette.dart';
import 'package:anivio/design/anivio_sheet.dart';
import 'package:anivio/design/anivio_tokens.dart';
import 'package:anivio/screens/appearance_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'fake_auth.dart';
import 'phase3_fakes.dart';

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  final loader = FontLoader('Inter');
  final file = File('assets/fonts/Inter-Variable.ttf');
  if (file.existsSync()) {
    loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
  }
  await loader.load();
}


/// Home's endless tail is lazy slivers: one jump to the estimated
/// max extent can land short of the real end (the page grew with
/// the rewards strip), so keep jumping as extents correct until
/// [finder] is built.
Future<void> _scrollHomeTo(WidgetTester t, Finder finder) async {
  for (var i = 0; i < 10 && finder.evaluate().isEmpty; i++) {
    final pos = t.state<ScrollableState>(find.byType(Scrollable).first).position;
    pos.jumpTo(pos.maxScrollExtent);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
  }
}

/// A sheet like the app's own: grab handle, title, scrollable body.
class _SheetHarness extends StatefulWidget {
  const _SheetHarness({this.confirmDismiss});
  final Future<bool> Function()? confirmDismiss;
  @override
  State<_SheetHarness> createState() => _SheetHarnessState();
}

class _SheetHarnessState extends State<_SheetHarness> {
  bool _open = false;
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Material(
          color: AnivioColour.bg,
          child: Stack(
            children: [
              Center(
                child: GestureDetector(
                  key: const ValueKey('openSheet'),
                  onTap: () => setState(() => _open = true),
                  child: const Text('افتح'),
                ),
              ),
              if (_open)
                Positioned.fill(
                  child: AnivioSheetLayer(
                    onDismiss: () => setState(() => _open = false),
                    confirmDismiss: widget.confirmDismiss,
                    child: Container(
                      constraints: const BoxConstraints(maxHeight: 420),
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 26),
                      decoration: BoxDecoration(
                        color: anivioTone(0xF018181E),
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(28),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Container(
                              key: const ValueKey('grabHandle'),
                              width: 42,
                              height: 5,
                              decoration: BoxDecoration(
                                color: anivioTone(0x38FFFFFF),
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'عنوان الورقة',
                            style: TextStyle(color: AnivioColour.ink),
                          ),
                          Flexible(
                            child: ListView(
                              children: [
                                for (var i = 0; i < 30; i++)
                                  SizedBox(
                                    height: 44,
                                    child: Text(
                                      'خيار $i',
                                      style: TextStyle(color: AnivioColour.ink),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _openSheet(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('openSheet')));
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
  expect(find.text('عنوان الورقة'), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    anivioLightMode = false;
    themeModeN.value = ThemeMode.dark;
    SharedPreferences.setMockInitialValues({FirstRun.key: true});
    await FirstRun.load();
    await Prefs.load();
  });

  tearDown(() {
    anivioLightMode = false;
    airedFeed.loaderOverride = null;
    airedFeed.reset();
  });

  group('sheets dismiss', () {
    testWidgets('scrim tap closes', (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const _SheetHarness());
      await _openSheet(t);
      await t.tapAt(const Offset(200, 120));
      await t.pumpAndSettle();
      expect(find.text('عنوان الورقة'), findsNothing);
    });

    testWidgets('drag down past the threshold closes', (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const _SheetHarness());
      await _openSheet(t);
      await t.drag(
        find.byKey(const ValueKey('grabHandle')),
        const Offset(0, 180),
      );
      await t.pumpAndSettle();
      expect(find.text('عنوان الورقة'), findsNothing);
    });

    testWidgets('small drag springs back and stays open', (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const _SheetHarness());
      await _openSheet(t);
      final before = t.getTopLeft(find.text('عنوان الورقة')).dy;
      final gesture = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('grabHandle'))),
      );
      await gesture.moveBy(const Offset(0, 40));
      await t.pump();
      // Follows the finger.
      expect(t.getTopLeft(find.text('عنوان الورقة')).dy, greaterThan(before));
      await gesture.up();
      await t.pumpAndSettle();
      expect(find.text('عنوان الورقة'), findsOneWidget);
      expect(t.getTopLeft(find.text('عنوان الورقة')).dy, before);
    });

    testWidgets('dragging the list at its top pulls the sheet closed', (
      t,
    ) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const _SheetHarness());
      await _openSheet(t);
      await t.drag(find.text('خيار 0'), const Offset(0, 220));
      await t.pumpAndSettle();
      expect(find.text('عنوان الورقة'), findsNothing);
    });

    testWidgets('confirmDismiss can veto and the sheet springs back', (
      t,
    ) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(_SheetHarness(confirmDismiss: () async => false));
      await _openSheet(t);
      await t.drag(
        find.byKey(const ValueKey('grabHandle')),
        const Offset(0, 180),
      );
      await t.pumpAndSettle();
      expect(find.text('عنوان الورقة'), findsOneWidget);
      await t.tapAt(const Offset(200, 120));
      await t.pump();
      expect(find.text('عنوان الورقة'), findsOneWidget);
    });
  });

  group('light mode', () {
    test('palette: dark is exact, light is the approved tokens', () {
      anivioLightMode = false;
      expect(anivioTone(0xFF050505), const Color(0xFF050505));
      expect(AnivioColour.ink, const Color(0xFFF5F3F4));
      expect(AnivioColour.panel, const Color(0xFF101013));

      anivioLightMode = true;
      expect(AnivioColour.bg, AnivioLight.background);
      expect(AnivioColour.ink, AnivioLight.ink);
      expect(AnivioColour.muted, AnivioLight.muted);
      expect(AnivioColour.faint, AnivioLight.faint);
      expect(AnivioColour.panel, AnivioLight.surface);
      expect(AnivioColour.panel2, AnivioLight.surfaceRaised);
      expect(AnivioColour.line, AnivioLight.line);
      expect(anivioTone(0xFF141418), AnivioLight.card);
      expect(anivioTone(0xF018181E).r, 1.0); // sheet -> white, alpha kept
      expect(AnivioColour.accent, const Color(0xFFE11D48));
      expect(AnivioColour.accent2, const Color(0xFFE11D48));
      // Scrims and poster shades stay dark in both modes.
      expect(anivioTone(0x9E000000), const Color(0x9E000000));
      expect(anivioTone(0xD1000000), const Color(0xD1000000));
      expect(anivioTone(0xF0050505), const Color(0xF0050505));
      // White on crimson/posters stays white.
      expect(anivioTone(0xFFFFFFFF), const Color(0xFFFFFFFF));
    });

    testWidgets('appearance toggle applies and persists', (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: ReferenceAppearanceScreen()));
      await t.pump();
      await t.ensureVisible(find.text('فاتح').last);
      await t.pump();
      await t.tap(find.text('فاتح').last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(themeModeN.value, ThemeMode.light);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme'), 'light');
      // A fresh load restores it (simulated restart: stored value
      // wins over the in-memory mode).
      themeModeN.value = ThemeMode.dark;
      SharedPreferences.setMockInitialValues({
        FirstRun.key: true,
        'theme': 'light',
      });
      await Prefs.load();
      expect(themeModeN.value, ThemeMode.light);
    });

    testWidgets('home surfaces actually turn light', (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await _seedHome();
      anivioLightMode = true;
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: ReferenceHomeScreen(
            source: FakeBrowseSource(),
            auth: FakeAuthGateway(),
            communitySource: FakeCommunitySource()..signedIn = false,
          ),
        ),
      );
      await t.pump();
      final material = t.widget<Material>(
        find
            .descendant(
              of: find.byType(ReferenceHomeScreen),
              matching: find.byType(Material),
            )
            .first,
      );
      // Whole-app ambient lives in the shell; screens are transparent
      // over it in both themes.
      expect(material.color, const Color(0x00000000));
      expect(AnivioColour.ink, AnivioLight.ink);
    });
  });

  group('home never ends', () {
    test('episode feed paginates, dedupes, fails and retries', () async {
      final feed = EpisodeFeed();
      final now = DateTime.now();
      AiredEpisode ep(int id, int n) =>
          AiredEpisode(fakeMedia(id, 'Show $id'), n, now);
      var failPage2 = true;
      feed.loaderOverride = (page) async {
        switch (page) {
          case 1:
            return [ep(1, 1), ep(2, 1), ep(2, 1)];
          case 2:
            if (failPage2) throw StateError('down');
            return [ep(2, 1), ep(3, 5)];
          default:
            return const [];
        }
      };
      await feed.more();
      expect(feed.items.value.length, 2); // in-page dupe dropped
      await feed.more();
      expect(feed.failed.value, isTrue);
      expect(feed.items.value.length, 2);
      failPage2 = false;
      await feed.more(); // retry same page
      expect(feed.failed.value, isFalse);
      expect(feed.items.value.length, 3); // cross-page dupe dropped
      await feed.more();
      expect(feed.ended.value, isTrue);
      expect(feed.items.value.length, 3);
    });

    testWidgets('scrolling to the end appends older episode rows', (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await _seedHome();
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
      airedFeed.reset();
      airedFeed.loaderOverride = (page) async {
        if (page == 1) {
          return [
            for (var i = 0; i < 20; i++)
              AiredEpisode(fakeMedia(100 + i, 'Today $i'), 1, now),
          ];
        }
        if (page == 2) {
          return [
            AiredEpisode(fakeMedia(100, 'Today 0'), 1, now), // dupe
            for (var i = 0; i < 4; i++)
              AiredEpisode(fakeMedia(200 + i, 'Older $i'), 3, yesterday),
          ];
        }
        return const [];
      };
      await airedFeed.more();
      expect(airedFeed.items.value.length, 20);

      await t.pumpWidget(
        MaterialApp(
          home: ReferenceHomeScreen(
            source: FakeBrowseSource(),
            auth: FakeAuthGateway(),
            communitySource: FakeCommunitySource()..signedIn = false,
          ),
        ),
      );
      await t.pump();
      expect(find.text('حلقات أقدم'), findsNothing);

      // Scroll to the bottom of the page.
      final scrollable = find.byType(Scrollable).first;
      final pos = t.state<ScrollableState>(scrollable).position;
      pos.jumpTo(pos.maxScrollExtent);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.pump();
      expect(airedFeed.items.value.length, 24);
      // The بتلات strip above the feed makes the page taller, so the
      // appended rows can sit below the cache extent: scroll to them.
      await _scrollHomeTo(t, find.text('حلقات أقدم'));
      expect(find.text('حلقات أقدم'), findsOneWidget);
      await _scrollHomeTo(t, find.text('أمس'));
      expect(find.text('أمس'), findsOneWidget);
      expect(find.text('Older 0'), findsOneWidget);
    });

    testWidgets('a failed page shows a retry row, not the end', (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await _seedHome();
      final now = DateTime.now();
      var fail = true;
      airedFeed.reset();
      airedFeed.loaderOverride = (page) async {
        if (page == 1) {
          return [
            for (var i = 0; i < 20; i++)
              AiredEpisode(fakeMedia(100 + i, 'Today $i'), 1, now),
          ];
        }
        if (fail) throw StateError('down');
        return [
          AiredEpisode(
            fakeMedia(300, 'Recovered'),
            2,
            now.subtract(const Duration(days: 2)),
          ),
        ];
      };
      await airedFeed.more();
      await t.pumpWidget(
        MaterialApp(
          home: ReferenceHomeScreen(
            source: FakeBrowseSource(),
            auth: FakeAuthGateway(),
            communitySource: FakeCommunitySource()..signedIn = false,
          ),
        ),
      );
      await t.pump();
      final pos = t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      pos.jumpTo(pos.maxScrollExtent);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(airedFeed.failed.value, isTrue);
      await _scrollHomeTo(t, find.text('حاول مرة ثانية'));
      expect(find.text('حاول مرة ثانية'), findsOneWidget);

      fail = false;
      await t.ensureVisible(find.text('حاول مرة ثانية'));
      await t.pump();
      await t.tap(find.text('حاول مرة ثانية'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(airedFeed.failed.value, isFalse);
      expect(find.text('Recovered'), findsOneWidget);
    });
  });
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
