// Lag fixes: Mia's ticker stops when she cannot be seen / must not
// move, her writing survives a width change (word-box cache key),
// Mia's bars blur only with Liquid Glass on over a lazy message
// list, and shell tabs build on first visit then stay alive.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/sources/anilist_source.dart' show SeasonSource;
import 'package:anivio/design/mia_character.dart';
import 'package:anivio/design/mia_writing.dart';
import 'package:anivio/glass/app_glass.dart' show liquidGlassN;
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/library_reference.dart';
import 'package:anivio/screens/mia_reference.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/screens/profile_reference.dart';
import 'package:anivio/screens/season_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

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
  }) async => const [Media('Perf Season Show', '', meta: '8.7', id: 42)];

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
  final loader = FontLoader('Inter');
  final file = File('assets/fonts/Inter-Variable.ttf');
  if (file.existsSync()) {
    loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
  }
  await loader.load();
}

Widget _miaHost(Widget child, {bool ticker = true, bool reduced = false}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: TickerMode(
          enabled: ticker,
          child: Scaffold(body: Center(child: child)),
        ),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  testWidgets('Mia ticker runs visible, stops hidden and reduced', (t) async {
    await t.pumpWidget(_miaHost(const MiaCharacter()));
    await t.pump(const Duration(milliseconds: 100));
    expect(
      t.binding.hasScheduledFrame,
      isTrue,
      reason: 'visible idle animates',
    );

    await t.pumpWidget(_miaHost(const MiaCharacter(), ticker: false));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.binding.hasScheduledFrame, isFalse, reason: 'hidden: no ticker');

    await t.pumpWidget(_miaHost(const MiaCharacter(), reduced: true));
    await t.pump(const Duration(milliseconds: 100));
    expect(
      t.binding.hasScheduledFrame,
      isFalse,
      reason: 'reduced motion: still pose, no ticker',
    );

    await t.pumpWidget(_miaHost(const MiaCharacter()));
    await t.pump(const Duration(milliseconds: 100));
    expect(t.binding.hasScheduledFrame, isTrue, reason: 'resumes when visible');
  });

  testWidgets('Mia writing survives a width change and still finishes', (
    t,
  ) async {
    var done = false;
    Widget host(double width) => MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: SizedBox(
              width: width,
              child: MiaWritingText(
                text: 'آخر حلقة شاهدتها كانت الحلقة الثانية عشرة من هذا العمل',
                style: const TextStyle(fontSize: 15, height: 1.75),
                onDone: () => done = true,
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(host(340));
    await t.pump(const Duration(milliseconds: 700));
    expect(find.byType(MiaCharacter), findsOneWidget);
    // Rotation/resize mid-write: boxes re-measure once for the new
    // width, the writing itself carries on and completes.
    await t.pumpWidget(host(220));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(MiaCharacter), findsOneWidget);
    await t.pump(const Duration(seconds: 6));
    await t.pump();
    expect(done, isTrue);
    expect(find.textContaining('الثانية عشرة'), findsWidgets);
  });

  testWidgets('Mia controls blur only with Liquid Glass; messages lazy', (
    t,
  ) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    liquidGlassN.value = false;
    addTearDown(() => liquidGlassN.value = false);
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceMiaScreen(onBack: () {}, repo: FakeMiaRepo()),
      ),
    );
    await t.pump();
    expect(find.byType(ListView), findsOneWidget);
    expect(
      find.byType(BackdropFilter),
      findsNothing,
      reason: 'glass off: no backdrop blur anywhere on the screen',
    );
    liquidGlassN.value = true;
    await t.pump();
    // Header/composer bars no longer blur (the frosted rectangle
    // read as a grey slab over the opaque route — Hamza's photo);
    // glass lives on the controls: the 6 suggestion chips + the
    // context segmented track blur, nothing else.
    expect(
      find.byType(BackdropFilter),
      findsNWidgets(7),
      reason: 'glass on: 6 suggestion chips + segmented track blur',
    );
  });

  testWidgets('shell tabs build on first visit, then stay alive', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({FirstRun.key: true, 'guest_assistant_name_chosen_v1': true});
    await FirstRun.load();
    await Prefs.load();
    for (final e in [...myList.entries]) {
      await myList.remove(e.id);
    }
    lastEpisode.value = const {};
    final trending = [fakeMedia(42, 'Perf Season Show')];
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

    final browse = FakeBrowseSource()..browseResults = trending;
    browse.detailsById[42] = fakeDetail(42, 'Perf Season Show', episodes: 12);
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
    expect(find.byType(ReferenceHomeScreen), findsOneWidget);
    for (final type in [
      ReferenceSeasonScreen,
      ReferenceCommunityScreen,
      ReferenceLibraryScreen,
      ReferenceProfileScreen,
    ]) {
      expect(
        find.byType(type, skipOffstage: false),
        findsNothing,
        reason: '$type must not build at launch',
      );
    }

    await t.tap(find.text('مكتبتي').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    expect(find.byType(ReferenceLibraryScreen), findsOneWidget);

    await t.tap(find.text('الرئيسية').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 350));
    expect(
      find.byType(ReferenceLibraryScreen, skipOffstage: false),
      findsOneWidget,
      reason: 'visited tab stays mounted (state/scroll kept)',
    );
    expect(
      find.byType(ReferenceCommunityScreen, skipOffstage: false),
      findsNothing,
      reason: 'still-unvisited tab still unbuilt',
    );
  });
}
