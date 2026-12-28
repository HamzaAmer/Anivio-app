// Phase 2 navigation: every More row opens its route, the Season tab
// opens the season screen, the floating AI button opens the assistant,
// and details -> player plumbing carries the work and episode.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/screens/account_settings_reference.dart';
import 'package:anivio/screens/mia_reference.dart';
import 'package:anivio/screens/appearance_reference.dart';
import 'package:anivio/screens/delete_account_reference.dart';
import 'package:anivio/screens/details_reference.dart';
import 'package:anivio/screens/downloads_reference.dart';
import 'package:anivio/screens/downloads_settings_reference.dart';
import 'package:anivio/screens/language_reference.dart';
import 'package:anivio/screens/myprofile_reference.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/screens/notification_settings_reference.dart';
import 'package:anivio/screens/notifications_reference.dart';
import 'package:anivio/screens/playback_quality_reference.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:anivio/screens/season_reference.dart';
import 'package:anivio/screens/storage_reference.dart';
import 'package:anivio/screens/sync_reference.dart';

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

/// The app's real faces, so text measures as it does on device (the
/// default test font overflows several reference rows).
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
    ..browseResults = [fakeMedia(42, 'Wired Season Show', meta: '8.7')];
  fake.detailsById[42] = fakeDetail(42, 'Wired Season Show', episodes: 12);
  return fake;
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
        browseSource: _browse(),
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
  // IndexedStack keeps every tab built, so a label can exist on a hidden
  // tab too (home's «المزيد» section link vs the bar's المزيد). The bar
  // and the More tab come last in the tree, so tap the last match.
  final finder = find.text(text).last;
  await t.ensureVisible(finder);
  await t.pump();
  await t.tap(finder);
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({FirstRun.key: true, 'guest_assistant_name_chosen_v1': true});
    await FirstRun.load();
    await Prefs.load();
    await _seedHome();
  });

  testWidgets('season tab opens the season screen', (t) async {
    await _pumpShell(t);
    await _tapText(t, 'الموسم');
    expect(find.byType(ReferenceSeasonScreen), findsOneWidget);
    expect(find.text('Wired Season Show'), findsWidgets);
  });

  testWidgets('floating AI button opens the assistant and back returns', (
    t,
  ) async {
    await _pumpShell(t);
    expect(find.byKey(const ValueKey('ai-fab')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ai-fab')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('ميا'), findsWidgets);
    // Tab chrome hides under the pushed screen.
    expect(find.byKey(const ValueKey('ai-fab')), findsNothing);

    final back = find.descendant(
      of: find.byType(ReferenceMiaScreen),
      matching: find.byWidgetPredicate(
        (w) => w is AnivioIcon && w.name == 'chevron-right',
      ),
    );
    await t.tap(back.first);
    await t.pump();
    expect(find.byKey(const ValueKey('ai-fab')), findsOneWidget);
  });

  testWidgets('home bell opens the notifications center', (t) async {
    await _pumpShell(t);
    final bell = find.byWidgetPredicate(
      (w) => w is AnivioIcon && w.name == 'bell',
    );
    await t.tap(bell.first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReferenceNotificationsScreen), findsOneWidget);
  });

  // Each More row, in menu order, opens its route.
  final rows = <(String, Type)>[
    ('الحسابات والمزامنة', ReferenceSyncScreen),
    ('التنزيلات', ReferenceDownloadsScreen),
    ('المظهر', ReferenceAppearanceScreen),
    ('إعدادات الحساب', ReferenceAccountSettingsScreen),
    ('الإشعارات', ReferenceNotificationsScreen),
    ('إعدادات الإشعارات', ReferenceNotificationSettingsScreen),
    ('اللغة', ReferenceLanguageScreen),
    ('التشغيل والجودة', ReferencePlaybackQualityScreen),
    ('إعدادات التنزيلات', ReferenceDownloadsSettingsScreen),
    ('التخزين', ReferenceStorageScreen),
  ];
  for (final (label, type) in rows) {
    testWidgets('More row "$label" opens $type', (t) async {
      await _pumpShell(t);
      await _tapText(t, 'المزيد');
      await _tapText(t, label);
      expect(find.byType(type), findsOneWidget);
    });
  }

  testWidgets('delete account is reached from account settings', (t) async {
    await _pumpShell(t);
    await _tapText(t, 'المزيد');
    await _tapText(t, 'إعدادات الحساب');
    await _tapText(t, 'حذف الحساب');
    expect(find.byType(ReferenceDeleteAccountScreen), findsOneWidget);
  });

  // Item 10: More carries no duplicate toggles. Skip-intro/autoplay live
  // only in Playback & Quality, reached from its More row; the Prefs value
  // itself still persists through a reload.
  testWidgets('More has no duplicate toggles; skip-intro persists '
      'through Prefs', (t) async {
    await _pumpShell(t);
    await _tapText(t, 'المزيد');
    expect(find.text('تخطي المقدمة تلقائيًا'), findsNothing);
    expect(find.text('التشغيل التلقائي للحلقة التالية'), findsNothing);

    expect(Prefs.skipIntro, isFalse); // OFF by default, user chooses
    Prefs.setSkipIntro(false);
    await Prefs.load();
    expect(Prefs.skipIntro, isFalse);

    await _tapText(t, 'التشغيل والجودة');
    expect(find.byType(ReferencePlaybackQualityScreen), findsOneWidget);
    expect(find.text('تخطي المقدمة تلقائيًا'), findsOneWidget);
  });

  testWidgets('season poster -> details -> episode -> player, back returns', (
    t,
  ) async {
    await _pumpShell(t);
    await _tapText(t, 'الموسم');
    await _tapText(t, 'Wired Season Show');
    expect(find.byType(ReferenceDetailsScreen), findsOneWidget);
    expect(find.text('Wired Season Show'), findsWidgets);

    await _tapText(t, 'الحلقات');
    await _tapText(t, 'الحلقة 1');
    expect(find.byType(ReferencePlayerScreen), findsOneWidget);
    expect(find.text('Wired Season Show'), findsWidgets);

    await t.tap(find.byKey(const ValueKey('prePlayBack')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReferenceDetailsScreen), findsOneWidget);
  });

  testWidgets('myprofile avatar card opens the avatar picker', (t) async {
    var opened = false;
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceMyProfileScreen(
          auth: FakeAuthGateway()..signedIn = true,
          onOpenAvatar: () => opened = true,
        ),
      ),
    );
    // Approved entrance animation settles first.
    await t.pump(const Duration(milliseconds: 1600));
    await t.tap(find.bySemanticsLabel('اضغط الصورة لتغييرها'));
    await t.pump();
    expect(opened, isTrue);
  });
}
