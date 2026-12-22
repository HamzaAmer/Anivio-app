// Season tab: the screen driven by a fake SeasonSource (no network),
// plus Prefs persistence for the More toggles and reminder marks.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/season_reference.dart';

class FakeSeason implements SeasonSource {
  List<Media> seasonWorks = const [
    Media('Fake Season Show', '', meta: '8.7', id: 42, genres: ['Action']),
    Media('Second Show', '', meta: '7.9', id: 43, genres: ['Drama']),
  ];
  List<Media> upcomingWorks = [
    Media(
      'Upcoming Show',
      '',
      id: 99,
      manga: false,
      startDate: DateTime(2027, 1, 6),
    ),
  ];
  Object? seasonError;
  Completer<void>? gate;
  int seasonCalls = 0;
  SeasonKind? lastSeason;
  int? lastYear;
  String? lastSort;
  String? lastGenre;
  String? lastUpcomingType;
  String? lastUpcomingCountry;

  @override
  Future<List<Media>> season({
    required SeasonKind season,
    required int year,
    String sort = 'POPULARITY_DESC',
    String? genre,
    int per = 30,
    int page = 1,
  }) async {
    seasonCalls++;
    lastSeason = season;
    lastYear = year;
    lastSort = sort;
    lastGenre = genre;
    if (gate != null) await gate!.future;
    final e = seasonError;
    if (e != null) throw e;
    return seasonWorks;
  }

  @override
  Future<List<Media>> upcoming({
    required String type,
    String? country,
    int per = 20,
    int page = 1,
  }) async {
    lastUpcomingType = type;
    lastUpcomingCountry = country;
    return upcomingWorks;
  }
}

final _now = DateTime(2026, 12, 14); // Fall 2026

Widget _screen(FakeSeason fake, {OpenDetails? onOpenDetails}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  home: ReferenceSeasonScreen(
    source: fake,
    now: () => _now,
    onOpenDetails: onOpenDetails,
    // The bell now schedules a real local notification; tests fake
    // the OS schedule succeeding.
    reminderScheduler: (_, _) async => true,
    reminderCanceller: (_) async {},
  ),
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(402, 874);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
  });

  testWidgets('opens on the current season and renders the grid', (t) async {
    final fake = FakeSeason()..gate = Completer<void>();
    await t.pumpWidget(_screen(fake));
    await t.pump();
    // Loading: skeleton, no titles yet.
    expect(find.text('Fake Season Show'), findsNothing);
    expect(fake.lastSeason, SeasonKind.fall);
    expect(fake.lastYear, 2026);

    fake.gate!.complete();
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(
      find.textContaining('Fall 2026', findRichText: true),
      findsOneWidget,
    );
    expect(find.text('Fake Season Show'), findsOneWidget);
    expect(find.text('8.7'), findsOneWidget);
  });

  testWidgets('poster tap reports details args with the AniList id', (t) async {
    DetailsArgs? opened;
    await t.pumpWidget(_screen(FakeSeason(), onOpenDetails: (a) => opened = a));
    await t.pump();
    await t.tap(find.text('Fake Season Show'));
    expect(opened?.id, 42);
    expect(opened?.title, 'Fake Season Show');
    expect(opened?.manga, isFalse);
  });

  testWidgets('sort and genre chips re-query with the chosen filter', (
    t,
  ) async {
    final fake = FakeSeason();
    await t.pumpWidget(_screen(fake));
    await t.pump();

    await t.tap(find.text('الأعلى تقييمًا'));
    await t.pump();
    expect(fake.lastSort, 'SCORE_DESC');

    // First أكشن is the genre chip; posters carry the Arabic genre too.
    await t.tap(find.text('أكشن').first);
    await t.pump();
    expect(fake.lastGenre, 'Action');

    await t.tap(find.text('شتاء'));
    await t.pump();
    expect(fake.lastSeason, SeasonKind.winter);
    expect(fake.lastYear, 2026);
  });

  testWidgets('error state retries and then renders', (t) async {
    final fake = FakeSeason()..seasonError = ApiException('boom', status: 500);
    await t.pumpWidget(_screen(fake));
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('ما قدرناش نجيبوا أعمال الموسم'), findsOneWidget);

    fake.seasonError = null;
    await t.tap(find.text('حاول مرة ثانية').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('Fake Season Show'), findsOneWidget);
  });

  testWidgets('offline and empty states are distinct', (t) async {
    final offline = FakeSeason()..seasonError = ApiException('no route');
    await t.pumpWidget(_screen(offline));
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('ما فيش اتصال'), findsWidgets);

    final empty = FakeSeason()..seasonWorks = const [];
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(_screen(empty));
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('ما فيش أعمال هنا'), findsOneWidget);
  });

  testWidgets('upcoming shows date, countdown and a persisted reminder', (
    t,
  ) async {
    final fake = FakeSeason();
    await t.pumpWidget(_screen(fake));
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));

    await t.ensureVisible(find.text('Upcoming Show'));
    await t.pump();
    expect(find.textContaining('6 Jan 2027'), findsOneWidget);
    expect(find.textContaining('بعد 23 يوم'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('reminder-99')));
    await t.pump();
    expect(Prefs.reminderOn(99), isTrue);

    // The mark survives a reload from the store (restart).
    await Prefs.load();
    expect(Prefs.reminderOn(99), isTrue);

    await t.tap(find.byKey(const ValueKey('reminder-99')));
    await t.pump();
    expect(Prefs.reminderOn(99), isFalse);
  });

  testWidgets('upcoming manhwa tab asks for Korean manga', (t) async {
    final fake = FakeSeason();
    await t.pumpWidget(_screen(fake));
    await t.pump();
    await t.ensureVisible(find.text('مانهوا'));
    await t.tap(find.text('مانهوا'));
    await t.pump();
    expect(fake.lastUpcomingType, 'MANGA');
    expect(fake.lastUpcomingCountry, 'KR');
  });

  testWidgets('الكل mixes all four seasons of the year', (t) async {
    final fake = FakeSeason();
    await t.pumpWidget(_screen(fake));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    final before = fake.seasonCalls;
    await t.tap(find.text('الكل').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    // One query per season, same year/sort/genre, merged + deduped.
    expect(fake.seasonCalls - before, 4);
    expect(find.text('Fake Season Show'), findsOneWidget);
    expect(find.textContaining('أنمي السنة كاملة'), findsOneWidget);
  });

  group('prefs persistence', () {
    test('toggle defaults match the reference screen', () async {
      expect(Prefs.notifyNewEpisodes, isTrue);
      expect(Prefs.skipIntro, isFalse); // OFF by default, user chooses
      expect(Prefs.autoplayNext, isFalse);
      expect(Prefs.dataSaver, isFalse);
    });

    test('toggles survive a reload', () async {
      Prefs.setNotifyNewEpisodes(false);
      Prefs.setSkipIntro(false);
      Prefs.setAutoplayNext(true);
      Prefs.setDataSaver(true);
      await Prefs.load();
      expect(Prefs.notifyNewEpisodes, isFalse);
      expect(Prefs.skipIntro, isFalse);
      expect(Prefs.autoplayNext, isTrue);
      expect(Prefs.dataSaver, isTrue);
    });
  });
}
