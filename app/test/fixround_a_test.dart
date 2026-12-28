// Fix round A: shell/bar/settings/Mia/transitions.
// - real Navigator: bar + Mia stay on pushed routes (except player/reader/
//   AI/auth/onboarding), bar tap pops back to the tab
// - capsule defaults solid black, brightness from the app theme
// - More screen carries no duplicate toggles
// - Appearance light/glass toggles persist and apply
// - Mia replaces the sparkles FAB and opens the AI screen
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/nav_colour.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/design/anivio_motion.dart';
import 'package:anivio/design/mia_assistant_icon.dart';
import 'package:anivio/glass/app_glass.dart';
import 'package:anivio/glass/glass_tab_bar.dart';
import 'package:anivio/screens/appearance_reference.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/screens/playback_quality_reference.dart';
import 'package:anivio/screens/profile_reference.dart';

import 'fake_auth.dart';
import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

class _FakeSeason implements SeasonSource {
  @override
  Future<List<Media>> season({
    required SeasonKind season,
    required int year,
    String sort = 'POPULARITY_DESC',
    String? genre,
    int per = 30,
    int page = 1,
  }) async => const [];

  @override
  Future<List<Media>> upcoming({
    required String type,
    String? country,
    int per = 20,
    int page = 1,
  }) async => const [];
}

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
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: NewShell(
        onToggleLocale: () {},
        onToggleTheme: () {},
        seasonSource: _FakeSeason(),
        browseSource: FakeBrowseSource(),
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

Future<void> _tapText(WidgetTester t, String text) async {
  final finder = find.text(text).last;
  await t.ensureVisible(finder);
  await t.pump();
  await t.tap(finder);
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({FirstRun.key: true, 'guest_assistant_name_chosen_v1': true});
    await FirstRun.load();
    await Prefs.load();
    navColourN.value = NavColour.black;
    liquidGlassN.value = false;
    liquidGlassStyleN.value = 1;
    themeModeN.value = ThemeMode.dark;
    await _seedHome();
  });

  test('page route transition is 380ms slide, 320ms reverse', () {
    // Shortened from 600/450 in the native-glass ghosting fix
    // (2eafb7b): the longer fade kept both pages' native glass
    // views compositing over each other on device.
    final route = AnivioPageRoute<void>(builder: (_) => const SizedBox());
    expect(route.transitionDuration, const Duration(milliseconds: 380));
    expect(
      route.reverseTransitionDuration,
      const Duration(milliseconds: 320),
    );
  });

  test('glass setting defaults off and persists', () async {
    await LiquidGlassSetting.load();
    expect(liquidGlassN.value, isFalse);
    await LiquidGlassSetting.save(on: true, style: 2);
    expect(liquidGlassN.value, isTrue);
    liquidGlassN.value = false;
    liquidGlassStyleN.value = 1;
    await LiquidGlassSetting.load();
    expect(liquidGlassN.value, isTrue);
    expect(liquidGlassStyleN.value, 2);
  });

  testWidgets('capsule is solid black in the dark app even when the '
      'platform is light', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: MediaQuery(
          data: const MediaQueryData(platformBrightness: Brightness.light),
          child: AppGlassLayer(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: GlassTabBar(index: 0, onChanged: (_) {}),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    expect(
      find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == const Color(0xFF000000),
      ),
      findsOneWidget,
    );
  });

  testWidgets('More screen has no duplicate settings toggles', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(home: ReferenceProfileScreen(auth: FakeAuthGateway())),
    );
    await t.pump();
    expect(find.text('تخطي المقدمة تلقائيًا'), findsNothing);
    expect(find.text('التشغيل التلقائي للحلقة التالية'), findsNothing);
    expect(find.text('وضع توفير البيانات'), findsNothing);
    expect(find.text('إشعارات الحلقات الجديدة'), findsNothing);
    expect(find.text('التشغيل والجودة'), findsOneWidget);
  });

  testWidgets('appearance light and glass toggles apply and persist', (
    t,
  ) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      const MaterialApp(home: ReferenceAppearanceScreen()),
    );
    await t.pump();

    await _tapText(t, 'فاتح');
    expect(themeModeN.value, ThemeMode.light);
    await _tapText(t, 'مظلم');
    expect(themeModeN.value, ThemeMode.dark);

    expect(liquidGlassN.value, isFalse);
    await _tapText(t, 'زجاج Liquid Glass');
    expect(liquidGlassN.value, isTrue);
    liquidGlassN.value = false;
    await LiquidGlassSetting.load();
    expect(liquidGlassN.value, isTrue);
  });

  testWidgets('bar and Mia stay on a pushed settings route; a bar tap '
      'pops back to the tab', (t) async {
    await _pumpShell(t);
    expect(find.byType(MiaAssistantIcon), findsOneWidget);
    expect(find.byType(GlassTabBar), findsOneWidget);

    await _tapText(t, 'المزيد');
    await _tapText(t, 'التشغيل والجودة');
    expect(find.byType(ReferencePlaybackQualityScreen), findsOneWidget);
    // The real capsule (not a fake painted bar) and Mia are still there.
    expect(find.byType(GlassTabBar), findsOneWidget);
    expect(find.byType(MiaAssistantIcon), findsOneWidget);

    await _tapText(t, 'الرئيسية');
    expect(find.byType(ReferencePlaybackQualityScreen), findsNothing);
    expect(find.byType(GlassTabBar), findsOneWidget);
  });

  testWidgets('tapping Mia opens the AI screen with no bar or Mia', (
    t,
  ) async {
    await _pumpShell(t);
    await t.tap(find.byKey(const ValueKey('ai-fab')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(GlassTabBar), findsNothing);
    // The floating Mia hides; her header portrait inside the chat is
    // part of the screen, not shell chrome.
    expect(find.byKey(const ValueKey('ai-fab')), findsNothing);
  });
}
