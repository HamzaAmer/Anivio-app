// Android back gesture (Hamza, 2026-12-21): it exited the app from
// anywhere instead of going back one step. The shell Navigator is
// nested inside the root Navigator, so system back reached the root
// single route. The shell now handles back stepwise: top sheet,
// one inner route, home tab, and only root home exits. The login
// gate still exits rather than popping through unauthenticated.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/design/anivio_sheet.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/screens/notifications_reference.dart';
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
  }) async => const [Media('Wired Season Show', '', meta: '8.7', id: 42)];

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

final List<String> _platformCalls = [];

Future<void> _pumpShell(WidgetTester t, {bool signedIn = true}) async {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  final browse = FakeBrowseSource()
    ..browseResults = [fakeMedia(42, 'Wired Season Show', meta: '8.7')];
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
        auth: FakeAuthGateway()..signedIn = signedIn,
        airedLoader: () async => const [],
        playerSource: FakeStreamSource()
          ..episodeNumbers = const [1, 2]
          ..variants = [fakeVariant('720p')],
        playerBackend: FakePlayerBackend(),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

Future<void> _systemBack(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    _platformCalls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          _platformCalls.add(call.method);
          return null;
        });
    SharedPreferences.setMockInitialValues({FirstRun.key: true, 'guest_assistant_name_chosen_v1': true});
    await FirstRun.load();
    await Prefs.load();
    for (final e in [...myList.entries]) {
      await myList.remove(e.id);
    }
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
    airedFeed.items.value = const [];
    airedFeed.ended.value = true;
    airedFeed.failed.value = false;
  });

  testWidgets('back pops one inner route instead of exiting', (t) async {
    await _pumpShell(t);
    final bell = find.byWidgetPredicate(
      (w) => w is AnivioIcon && w.name == 'bell',
    );
    await t.tap(bell.first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReferenceNotificationsScreen), findsOneWidget);

    await _systemBack(t);
    expect(find.byType(ReferenceNotificationsScreen), findsNothing);
    expect(find.byKey(const ValueKey('ai-fab')), findsOneWidget);
    expect(_platformCalls, isNot(contains('SystemNavigator.pop')));
  });

  testWidgets('back from a non-home tab returns home, then exits', (t) async {
    await _pumpShell(t);
    await t.tap(find.text('الموسم').last);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReferenceSeasonScreen), findsOneWidget);

    await _systemBack(t);
    expect(_platformCalls, isNot(contains('SystemNavigator.pop')));

    // Root home: back exits.
    await _systemBack(t);
    expect(_platformCalls, contains('SystemNavigator.pop'));
  });

  testWidgets('back at the login gate exits, never reveals tabs', (t) async {
    await _pumpShell(t, signedIn: false);
    await _systemBack(t);
    expect(_platformCalls, contains('SystemNavigator.pop'));
    expect(find.byKey(const ValueKey('ai-fab')), findsNothing);
  });

  testWidgets('top sheet dismisses through the registry', (t) async {
    var dismissed = false;
    await t.pumpWidget(
      MaterialApp(
        home: Stack(
          children: [
            AnivioSheetLayer(
              onDismiss: () => dismissed = true,
              child: const SizedBox(height: 120, width: 200),
            ),
          ],
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(anivioDismissTopSheet(), isTrue);
    for (var i = 0; i < 20 && !dismissed; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(dismissed, isTrue);
  });
}
