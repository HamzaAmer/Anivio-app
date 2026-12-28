// Perf regression guards for the lazy-sliver pass: the endless
// tails/grids/feeds on Home, Season, Search, Community and
// Notifications must not build their far-off items up front (the
// old eager Column/Wrap built every accumulated row on every
// rebuild), and those items must still appear — with their
// footers — once scrolled to. Fake sources only, no network.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/community_repository.dart';
import 'package:anivio/data/repositories/rooms_repository.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/notifications_reference.dart';
import 'package:anivio/screens/search_reference.dart';
import 'package:anivio/screens/season_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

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

/// In this checkout some bundled images are base64 text, not
/// binary (pre-existing; home_category_test drains the same
/// exception). Drain exactly that; anything else still fails.
void _drainInvalidImages(WidgetTester t) {
  Object? e;
  while ((e = t.takeException()) != null) {
    expect('$e', contains('Invalid image data'));
  }
}

Widget _app(Widget home) =>
    MaterialApp(debugShowCheckedModeBanner: false, home: home);

/// Jump the page scrollable (the first Scrollable in the tree;
/// horizontal rows/strips come after it) to its bottom a few
/// times — lazy extents are estimates until laid out.
Future<void> _jumpToBottom(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    final pos = t
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    pos.jumpTo(pos.maxScrollExtent);
    await t.pump(const Duration(milliseconds: 120));
  }
}

class _FakeSeason implements SeasonSource {
  _FakeSeason(this.works, this.upcomingWorks);
  final List<Media> works;
  final List<Media> upcomingWorks;

  @override
  Future<List<Media>> season({
    required SeasonKind season,
    required int year,
    String sort = 'POPULARITY_DESC',
    String? genre,
    int per = 30,
    int page = 1,
  }) async => works;

  @override
  Future<List<Media>> upcoming({
    required String type,
    String? country,
    int per = 20,
    int page = 1,
  }) async => upcomingWorks;
}

class _FakeRooms implements RoomsSource {
  _FakeRooms(this.roomList);
  final List<Room> roomList;

  @override
  bool get configured => true;
  @override
  bool get signedIn => true;
  @override
  String get me => 'me';

  @override
  Future<List<Room>> rooms() async => roomList;
  @override
  Future<Room> createRoom({
    required String title,
    int? mediaId,
    required String mediaTitle,
    required int episode,
    bool isPublic = true,
    Duration duration = const Duration(days: 1),
  }) async => roomList.first;
  @override
  Future<Room> joinByCode(String code) async => roomList.first;
  @override
  Future<void> join(Room room) async {}
  @override
  Future<void> leave(Room room) async {}
  @override
  Future<List<RoomMessage>> messages(
    String roomId, {
    required int episode,
  }) async => const [];
  @override
  Future<void> sendMessage(
    String roomId,
    String body, {
    required int episode,
  }) async {}
  @override
  Future<void> broadcast(
    String roomId, {
    required bool playing,
    required int positionSeconds,
    int? episode,
  }) async {}
  @override
  Future<Room?> room(String roomId) async => null;
}

Room _room(int i) => Room(
  id: 'r$i',
  hostId: 'host$i',
  title: 'Room $i',
  mediaId: i,
  mediaTitle: 'Show $i',
  episode: 1,
  code: 'CODE$i',
  playing: false,
  positionSeconds: 0,
  playbackUpdatedAt: DateTime.now(),
  createdAt: DateTime.now(),
  memberCount: 1,
  joined: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'home_hint_dismissed': true,
      'support_card_dismissed_v1': true,
    });
    await Prefs.load();
    await historyStore.load(force: true);
    for (final e in [...myList.entries]) {
      await myList.remove(e.id);
    }
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(402, 874);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
  });

  testWidgets('home older-episode day rows build lazily', (t) async {
    final show = fakeMedia(42, 'Home Show', banner: 'https://x/b.jpg');
    final show2 = fakeMedia(43, 'Second Show', banner: 'https://x/c.jpg');
    catalog.value = CatalogState(
      LoadStatus.ready,
      snapshot: CatalogSnapshot(
        trending: [show],
        popular: [show],
        source: CatalogSource.anilist,
      ),
    );
    trendingFeed.seed([show], more: false);
    popularFeed.seed([show], more: false);
    topRatedFeed.seed([show, show2], more: false);
    mangaFeed.seed([fakeMedia(44, 'Manga Show', manga: true)], more: false);
    manhwaFeed.seed([fakeMedia(45, 'Manhwa Show', manga: true)], more: false);
    final now = DateTime.now();
    airedFeed.items.value = [
      for (var i = 0; i < 20; i++)
        AiredEpisode(fakeMedia(100 + i, 'Aired $i'), 1, now),
      // 40 older days, one episode each: 40 lazy day rows.
      for (var d = 1; d <= 40; d++)
        AiredEpisode(
          fakeMedia(200 + d, 'Older $d'),
          1,
          now.subtract(Duration(days: d)),
        ),
    ];
    airedFeed.ended.value = true;
    airedFeed.failed.value = false;
    airedFeed.busy.value = false;

    await t.pumpWidget(_app(ReferenceHomeScreen(source: FakeBrowseSource())));
    await t.pump(const Duration(milliseconds: 300));
    // Far tail rows are not built while at the top.
    expect(find.text('Older 40'), findsNothing);
    expect(find.text('حلقات أقدم'), findsNothing);

    await _jumpToBottom(t);
    expect(find.text('Older 40'), findsOneWidget);
    expect(find.text('وصلت لآخر الحلقات المتاحة'), findsOneWidget);

    // Dispose so the hero rotation timer does not outlive the test.
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home hero rotation rebuilds only the hero', (t) async {
    final show = fakeMedia(42, 'Home Show', banner: 'https://x/b.jpg');
    final show2 = fakeMedia(43, 'Second Show', banner: 'https://x/c.jpg');
    catalog.value = CatalogState(
      LoadStatus.ready,
      snapshot: CatalogSnapshot(
        trending: [show],
        popular: [show],
        source: CatalogSource.anilist,
      ),
    );
    topRatedFeed.seed([show, show2], more: false);
    airedFeed.items.value = [AiredEpisode(show, 1, DateTime.now())];
    airedFeed.ended.value = true;

    await t.pumpWidget(_app(ReferenceHomeScreen(source: FakeBrowseSource())));
    // Let name/hint/bell loads settle so only the timer can rebuild.
    await t.pump(const Duration(seconds: 2));
    final headBefore = t.widget(find.text('رائج الآن').first);

    await t.pump(const Duration(seconds: 9));
    await t.pump(const Duration(milliseconds: 700));
    // The section head below the hero is the identical widget
    // instance: the page did not rebuild for the rotation tick.
    expect(
      identical(t.widget(find.text('رائج الآن').first), headBefore),
      isTrue,
    );

    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('season grid and upcoming rows build lazily', (t) async {
    final fake = _FakeSeason(
      [for (var i = 0; i < 90; i++) fakeMedia(i, 'Season $i')],
      [
        for (var i = 0; i < 60; i++)
          Media(
            'Upcoming $i',
            '',
            id: 1000 + i,
            startDate: DateTime(2027, 2, 1),
          ),
      ],
    );
    await t.pumpWidget(
      _app(
        ReferenceSeasonScreen(source: fake, now: () => DateTime(2026, 12, 14)),
      ),
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.text('Season 0'), findsOneWidget);
    expect(find.text('Season 89'), findsNothing);
    expect(find.text('Upcoming 59'), findsNothing);

    await _jumpToBottom(t);
    expect(find.text('Upcoming 59'), findsOneWidget);
  });

  testWidgets('search results grid builds lazily', (t) async {
    final fake = FakeBrowseSource()
      ..browseResults = [fakeMedia(1, 'Trending One')]
      ..searchResults = [
        for (var i = 0; i < 72; i++) fakeMedia(i, 'Result $i'),
      ];
    await t.pumpWidget(
      _app(
        ReferenceSearchScreen(
          initialState: SearchScreenState.results,
          initialQuery: 'result',
          source: fake,
          arabic: FakeArabicSource(),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(SliverGrid), findsOneWidget);
    expect(find.text('Result 0'), findsOneWidget);
    expect(find.text('Result 71'), findsNothing);

    await _jumpToBottom(t);
    expect(find.text('Result 71'), findsOneWidget);
  });

  testWidgets('community rooms, posts and replies build lazily', (t) async {
    final community = FakeCommunitySource()
      ..posts = [
        for (var i = 0; i < 50; i++)
          Post(
            'p$i',
            'u$i',
            'Author $i',
            'Post body $i',
            DateTime.now(),
            0,
            false,
            i == 0 ? 60 : 0,
          ),
      ]
      ..repliesByPost['p0'] = [
        for (var i = 0; i < 60; i++)
          Reply('r$i', 'u$i', 'Replier $i', 'Reply body $i', DateTime.now()),
      ];
    final rooms = _FakeRooms([for (var i = 0; i < 30; i++) _room(i)]);

    await t.pumpWidget(
      _app(ReferenceCommunityScreen(source: community, roomsSource: rooms)),
    );
    await t.pump(const Duration(milliseconds: 400));
    _drainInvalidImages(t);
    expect(find.text('Room 0'), findsOneWidget);
    expect(find.text('Room 29'), findsNothing);
    expect(find.text('Post body 49'), findsNothing);

    // Replies sheet: first page is 30, but only the visible few
    // build inside the capped sheet.
    await t.scrollUntilVisible(
      find.text('Post body 0'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(find.text('60'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Reply body 0'), findsOneWidget);
    expect(find.text('Reply body 29'), findsNothing);

    // Drag the sheet up: more replies build, then the next page
    // loads through the same scroll notification as before.
    for (
      var i = 0;
      i < 10 && find.text('Reply body 59').evaluate().isEmpty;
      i++
    ) {
      await t.drag(find.byType(CustomScrollView).last, const Offset(0, -600));
      await t.pump(const Duration(milliseconds: 300));
    }
    expect(find.text('Reply body 59'), findsOneWidget);
    _drainInvalidImages(t);
  });

  testWidgets('notifications build lazily; counts and mark-all stay exact', (
    t,
  ) async {
    final now = DateTime.now();
    final community = FakeCommunitySource()
      ..notificationsList = [
        for (var i = 0; i < 80; i++)
          AppNotification(
            'n$i',
            'reply',
            'User $i',
            'p$i',
            false,
            now.subtract(Duration(seconds: i)),
          ),
      ];
    await t.pumpWidget(
      _app(
        ReferenceNotificationsScreen(
          source: community,
          airedLoader: () async => const [],
        ),
      ),
    );
    await t.pump(const Duration(seconds: 1));
    expect(find.text('User 0'), findsOneWidget);
    expect(find.text('User 79'), findsNothing);
    // Honest loaded-only counts: first page is 50 of the 80.
    expect(find.text('50'), findsWidgets);

    await _jumpToBottom(t);
    await t.tap(find.text('إشعارات أقدم'));
    await t.pump(const Duration(seconds: 1));
    await _jumpToBottom(t);
    expect(find.text('User 79'), findsOneWidget);

    // Mark-all mutates unread in place; the cache must not serve
    // the stale unread line afterwards.
    final pos = t
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    pos.jumpTo(0);
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(find.text('تعليم الكل كمقروء'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('كل شيء مقروء'), findsOneWidget);
  });

  testWidgets('home manga tail still paginates on scroll', (t) async {
    final show = fakeMedia(42, 'Home Show', banner: 'https://x/b.jpg');
    catalog.value = CatalogState(
      LoadStatus.ready,
      snapshot: CatalogSnapshot(
        trending: [show],
        popular: [show],
        source: CatalogSource.anilist,
      ),
    );
    topRatedFeed.seed([show], more: false);
    airedFeed.items.value = [AiredEpisode(show, 1, DateTime.now())];
    airedFeed.ended.value = true;
    mangaFeed.reset();
    mangaFeed.loaderOverride = (page) async => [
      for (var i = 0; i < 18; i++)
        Media('Manga p1-$i', '', id: 1000 + i, manga: true),
    ];
    final browse = FakeBrowseSource()
      ..browseHandler =
          ({
            String sort = 'POPULARITY_DESC',
            String type = 'ANIME',
            String? country,
            String? genre,
            String? format,
            int page = 1,
            int per = 24,
          }) async {
            if (sort == 'SCORE_DESC') {
              return [Media('Top Manga', '', id: 900, manga: true)];
            }
            return [
              for (var i = 0; i < per; i++)
                Media('Manga p$page-$i', '', id: page * 1000 + i, manga: true),
            ];
          };

    await t.pumpWidget(_app(ReferenceHomeScreen(source: browse)));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('مانغا'));
    await t.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 6; i++) {
      await t.drag(find.byType(CustomScrollView), const Offset(0, -1600));
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(
      browse.calls.where((c) => c.contains('MANGA') && c.contains(':2:')),
      isNotEmpty,
    );
    // Lazy tail: the section head and first tail row have scrolled
    // off and been disposed by now (the eager Column kept them);
    // a later tail page's posters are what is on screen.
    expect(find.textContaining('Manga p'), findsWidgets);

    mangaFeed.loaderOverride = null;
    mangaFeed.reset();
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('search results still paginate on scroll', (t) async {
    final browse = FakeBrowseSource()
      ..searchPageHandler = (q, page, per) async => [
        for (var i = 0; i < per; i++)
          Media('Result p$page-$i', '', id: page * 1000 + i),
      ];
    await t.pumpWidget(
      _app(
        ReferenceSearchScreen(
          initialState: SearchScreenState.results,
          initialQuery: 'frieren',
          source: browse,
          arabic: FakeArabicSource(),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 8; i++) {
      await t.drag(find.byType(CustomScrollView), const Offset(0, -1600));
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(browse.calls.where((c) => c.contains(':2:')), isNotEmpty);
    // Page 2's first poster has scrolled off and been disposed;
    // a later page's posters are on screen instead.
    expect(find.textContaining('Result p'), findsWidgets);
  });
}
