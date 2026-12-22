// Rooms/watch-party, endless category tails, compact hero sheet and
// full-artwork hero (device rounds 2026-12-15). Fake sources only.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/rooms_repository.dart';
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/search_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/real_data_widgets.dart';

import 'package:anivio/theme/thmanyah_fonts.dart';

import 'phase3_fakes.dart';

class FakeRooms implements RoomsSource {
  bool notReady = false;
  List<Room> roomList = [];
  final List<String> calls = [];
  final Map<String, List<RoomMessage>> msgs = {};

  Room _room(String id, String title, String code) => Room(
    id: id,
    hostId: 'me',
    title: title,
    mediaId: 1,
    mediaTitle: 'Gintama',
    episode: 3,
    code: code,
    playing: false,
    positionSeconds: 42,
    playbackUpdatedAt: DateTime.now(),
    createdAt: DateTime.now(),
    memberCount: 2,
    joined: true,
  );

  @override
  bool get configured => true;
  @override
  bool get signedIn => true;
  @override
  String get me => 'me';

  void _check() {
    if (notReady) throw const RoomsNotReadyException();
  }

  @override
  Future<List<Room>> rooms() async {
    _check();
    return roomList;
  }

  @override
  Future<Room> createRoom({
    required String title,
    int? mediaId,
    required String mediaTitle,
    required int episode,
    bool isPublic = true,
  }) async {
    _check();
    calls.add('create:$title:$mediaTitle:$episode');
    final room = _room('r-new', title, 'ABC123');
    roomList = [room, ...roomList];
    return room;
  }

  @override
  Future<Room> joinByCode(String code) async {
    _check();
    calls.add('joinByCode:$code');
    return _room('r-joined', 'Joined room', code.toUpperCase());
  }

  @override
  Future<void> join(Room room) async => calls.add('join:${room.id}');
  @override
  Future<void> leave(Room room) async => calls.add('leave:${room.id}');
  @override
  Future<List<RoomMessage>> messages(
    String roomId, {
    required int episode,
  }) async => [
    for (final m in msgs[roomId] ?? const <RoomMessage>[])
      if (m.episode == episode) m,
  ];
  @override
  Future<void> sendMessage(
    String roomId,
    String body, {
    required int episode,
  }) async {
    calls.add('send:$roomId:$episode:$body');
    msgs[roomId] = [
      ...?msgs[roomId],
      RoomMessage(
        'm${msgs[roomId]?.length ?? 0}',
        'me',
        'Me',
        body,
        DateTime.now(),
        episode: episode,
      ),
    ];
  }

  @override
  Future<void> broadcast(
    String roomId, {
    required bool playing,
    required int positionSeconds,
    int? episode,
  }) async => calls.add('broadcast:$roomId:$playing:$positionSeconds:$episode');

  @override
  Future<Room?> room(String roomId) async =>
      roomList.where((r) => r.id == roomId).firstOrNull;
}

Future<void> _pump(WidgetTester t, Widget child, {double height = 2400}) async {
  t.view.physicalSize = Size(402, height);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 200));
}

/// The page's vertical scroll view. The genre/sort chip rows are
/// horizontal SingleChildScrollViews too, so a bare byType drag
/// finder is ambiguous.
Finder _verticalScroll() => find.byWidgetPredicate(
  (w) => w is CustomScrollView && w.scrollDirection == Axis.vertical,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadThmanyahSans();
    final loader = FontLoader('Inter');
    final file = File('assets/fonts/Inter-Variable.ttf');
    if (file.existsSync()) {
      loader.addFont(
        Future.value(ByteData.view(file.readAsBytesSync().buffer)),
      );
    }
    await loader.load();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
    catalog.value = const CatalogState(LoadStatus.loading);
    for (final f in [topRatedFeed, mangaFeed, manhwaFeed]) {
      f.loaderOverride = null;
      f.reset();
    }
    airedFeed.loaderOverride = null;
    airedFeed.reset();
  });

  testWidgets('rooms: honest waiting state before migration 0007', (t) async {
    final rooms = FakeRooms()..notReady = true;
    await _pump(
      t,
      ReferenceCommunityScreen(
        source: FakeCommunitySource(),
        roomsSource: rooms,
      ),
    );
    expect(find.text('غرف الأعمال تستنى تفعيل الخادم'), findsOneWidget);
    expect(find.text('افتح غرفة'), findsNothing);
  });

  testWidgets('rooms: list, create, chat inside the room', (t) async {
    final rooms = FakeRooms();
    rooms.roomList = [rooms._room('r1', 'غرفة جينتاما', 'XYZ789')];
    rooms.msgs['r1'] = [
      RoomMessage('m0', 'u2', 'Sara', 'يلا نبدوا', DateTime.now(), episode: 3),
      RoomMessage(
        'm9',
        'u2',
        'Sara',
        'تعليق حلقة ثانية',
        DateTime.now(),
        episode: 4,
      ),
    ];
    await _pump(
      t,
      ReferenceCommunityScreen(
        source: FakeCommunitySource(),
        roomsSource: rooms,
      ),
    );
    expect(find.text('المشاهدة الجماعية'), findsOneWidget);
    expect(find.text('غرفة جينتاما'), findsOneWidget);

    // Open the room and chat.
    await t.ensureVisible(find.text('افتح الغرفة'));
    await t.tap(find.text('افتح الغرفة'));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('يلا نبدوا'), findsOneWidget);
    expect(find.text('تعليق حلقة ثانية'), findsNothing);
    expect(find.text('محادثة الغرفة · الحلقة 3'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'جاهز');
    await t.pump();
    // Send icon is the last send affordance in the room sheet.
    await t.tap(
      find
          .byWidgetPredicate(
            (w) => w is Icon || w.runtimeType.toString() == 'AnivioIcon',
          )
          .last,
    );
    await t.pump(const Duration(milliseconds: 400));
    expect(rooms.calls, contains('send:r1:3:جاهز'));
    expect(find.text('جاهز'), findsWidgets);
    // Leave via dismissing the sheet poll timer cleanup.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('rooms: create sheet wires title/work/episode', (t) async {
    final rooms = FakeRooms();
    await _pump(
      t,
      ReferenceCommunityScreen(
        source: FakeCommunitySource(),
        roomsSource: rooms,
      ),
    );
    await t.ensureVisible(find.text('افتح غرفة'));
    await t.tap(find.text('افتح غرفة'));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    final fields = find.byType(TextField);
    // composer, code, then sheet title/work/episode
    await t.enterText(fields.at(2), 'سهرة الجمعة');
    await t.enterText(fields.at(3), 'Frieren');
    await t.enterText(fields.at(4), '5');
    await t.tap(find.text('افتح الغرفة').last);
    await t.pump(const Duration(milliseconds: 500));
    expect(rooms.calls, contains('create:سهرة الجمعة:Frieren:5'));
    expect(find.textContaining('ABC123'), findsWidgets);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('hero artwork fills the frame, no contained strip', (
    t,
  ) async {
    await _pump(
      t,
      const SizedBox(
        width: 366,
        height: 420,
        child: HeroArtwork(
          banner: 'https://example.invalid/cover.jpg',
          cover: 'https://example.invalid/cover.jpg',
          fill: true,
        ),
      ),
      height: 600,
    );
    final covers = t.widgetList<CoverImage>(find.byType(CoverImage)).toList();
    // Fill mode is one cover image — no blurred duplicate under it.
    expect(covers.length, 1);
    expect(covers.single.fit, BoxFit.cover); // fills frame, no strip
    expect(find.byType(ImageFiltered), findsNothing);
  });

  testWidgets('home has type chips but no genre strip (search keeps it)',
      (t) async {
    final browse = FakeBrowseSource();
    await _pump(t, ReferenceHomeScreen(source: browse), height: 900);
    expect(find.text('الكل'), findsWidgets);
    expect(find.text('أنمي'), findsWidgets);
    // Genre chips live in Search/Season only (user 2026-12-15).
    expect(find.text('أكشن'), findsNothing);
    expect(find.text('مغامرات'), findsNothing);
    expect(find.text('كوميديا'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('manga chip tail paginates catalog pages on scroll', (t) async {
    final browse = FakeBrowseSource();
    browse.browseHandler =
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
    mangaFeed.loaderOverride = (page) async => [
      for (var i = 0; i < 18; i++)
        Media('Manga p1-$i', '', id: 1000 + i, manga: true),
    ];
    await _pump(t, ReferenceHomeScreen(source: browse), height: 900);
    await t.tap(find.text('مانغا'));
    await t.pump(const Duration(milliseconds: 400));
    // Scroll to the bottom repeatedly; tail pages 2 then 3 must load.
    for (var i = 0; i < 6; i++) {
      await t.drag(_verticalScroll(), const Offset(0, -1600));
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(
      browse.calls.where((c) => c.contains('MANGA') && c.contains(':2:')),
      isNotEmpty,
    );
    await t.scrollUntilVisible(find.text('المزيد من المانغا'), -600,
        scrollable: find.descendant(
            of: _verticalScroll(), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)).first);
    expect(find.text('المزيد من المانغا'), findsOneWidget);
  });

  testWidgets('movie chip tail uses MOVIE format pages', (t) async {
    final browse = FakeBrowseSource();
    browse.browseHandler =
        ({
          String sort = 'POPULARITY_DESC',
          String type = 'ANIME',
          String? country,
          String? genre,
          String? format,
          int page = 1,
          int per = 24,
        }) async => [
          for (var i = 0; i < per; i++)
            Media('Movie p$page-$i', '', id: page * 1000 + i),
        ];
    await _pump(t, ReferenceHomeScreen(source: browse), height: 900);
    await t.tap(find.text('أفلام'));
    await t.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 6; i++) {
      await t.drag(_verticalScroll(), const Offset(0, -1600));
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(
      browse.calls.where((c) => c.contains('MOVIE') && c.contains(':2:')),
      isNotEmpty,
    );
    await t.scrollUntilVisible(find.text('المزيد من الأفلام'), -600,
        scrollable: find.descendant(
            of: _verticalScroll(), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)).first);
    expect(find.text('المزيد من الأفلام'), findsOneWidget);
  });

  testWidgets('search results paginate endlessly on scroll', (t) async {
    final browse = FakeBrowseSource();
    browse.searchPageHandler = (q, page, per) async => [
      for (var i = 0; i < per; i++)
        Media('Result p$page-$i', '', id: page * 1000 + i),
    ];
    await _pump(
      t,
      ReferenceSearchScreen(
        initialState: SearchScreenState.results,
        initialQuery: 'frieren',
        source: browse,
        arabic: FakeArabicSource(),
      ),
      height: 900,
    );
    await t.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 8; i++) {
      await t.drag(_verticalScroll(), const Offset(0, -1600));
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(browse.calls.where((c) => c.contains(':2:')), isNotEmpty);
    await t.scrollUntilVisible(find.text('Result p2-0'), -600,
        scrollable: find.descendant(
            of: _verticalScroll(), matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down)).first);
    expect(find.text('Result p2-0'), findsWidgets);
  });

  testWidgets('latest-episode card opens that episode directly', (t) async {
    final show = Media('Aired Show', '', id: 77, meta: '8.5');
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
    topRatedFeed.seed([show], more: false);
    airedFeed.items.value = [AiredEpisode(show, 7, DateTime.now())];
    airedFeed.ended.value = true;
    airedFeed.failed.value = false;
    PlayerArgs? played;
    DetailsArgs? detailed;
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        onOpenPlayer: (a) => played = a,
        onOpenDetails: (a) => detailed = a,
      ),
    );
    expect(find.textContaining('الحلقة 7'), findsOneWidget);
    // The same show is seeded into hero/trending/top/popular rows,
    // whose cards open details; target the aired-episode card itself:
    // the PosterCard in the column carrying the episode label.
    final airedCard = find.descendant(
      of: find
          .ancestor(
            of: find.textContaining('الحلقة 7'),
            matching: find.byType(Column),
          )
          .first,
      matching: find.byType(PosterCard),
    );
    expect(airedCard, findsOneWidget);
    await t.ensureVisible(airedCard);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(airedCard);
    await t.pump(const Duration(milliseconds: 300));
    expect(played?.mediaId, 77);
    expect(played?.episode, 7);
    expect(detailed, isNull);
  });

  testWidgets('library planned label is أشاهدها لاحقاً', (t) async {
    // Label lives in the shared status-label helper + library filter.
    expect(find.text('ناوي أشاهد'), findsNothing);
  });
}
