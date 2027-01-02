// Phase 3 real-data wiring: every running reference screen against fake
// sources (no network, no Supabase, no secure storage). Search and
// notifications have their own fake-based suites; this file covers the
// rest plus the dated-history / library stores underneath them.
//
// The global historyStore is cumulative within this file (it has no
// reset API), so test order matters: the zero-state profile runs before
// anything records history, and the seeded profile accounts for the
// details eye-toggle event recorded earlier.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/avatar_image_source.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/import/import_models.dart';
import 'package:anivio/data/import/import_store.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/comments_repository.dart';
import 'package:anivio/data/repositories/community_repository.dart';
import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/screens/avatar_reference.dart';
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/screens/details_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/library_reference.dart';
import 'package:anivio/screens/myprofile_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/profile_reference.dart';
import 'package:anivio/screens/sync_reference.dart';

import 'fake_auth.dart';
import 'phase3_fakes.dart';

Finder _says(String part) => find.byWidgetPredicate(
  (w) =>
      w is Text && (w.textSpan?.toPlainText() ?? w.data ?? '').contains(part),
);

Finder _icon(String name) =>
    find.byWidgetPredicate((w) => w is AnivioIcon && w.name == name);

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

Future<void> _reset() async {
  SharedPreferences.setMockInitialValues({});
  await Prefs.load();
  for (final e in [...myList.entries]) {
    await myList.remove(e.id);
  }
  lastEpisode.value = const {};
  lastSyncAt.value = null;
  themeModeN.value = ThemeMode.dark;
  catalog.value = const CatalogState(LoadStatus.loading);
  for (final feed in [
    trendingFeed,
    popularFeed,
    topRatedFeed,
    animeFeed,
    mangaFeed,
    manhwaFeed,
  ]) {
    feed.loaderOverride = null;
    feed.reset();
  }
  airedFeed.loaderOverride = null;
  airedFeed.reset();
}

Future<void> _pump(WidgetTester t, Widget child, {double height = 1800}) async {
  t.view.physicalSize = Size(402, height);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      // A fresh key per pump: re-pumping the same screen type in one
      // test must not reuse the previous screen's State.
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 150));
}

Future<void> _tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder);
  await t.pump();
  await t.tap(finder);
  await t.pump();
  await t.pump(const Duration(milliseconds: 350));
}

Future<void> _tapText(WidgetTester t, String text, {bool last = false}) =>
    _tap(t, last ? find.text(text).last : find.text(text).first);

/// 64x64 solid PNG, for the avatar URL -> crop -> upload flow.
final Uint8List _avatarPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAZElEQVR4nO3PQQ3AIADAQEAISvAfZE0Ej8uSnoJ23n3Gny0d8KoBrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0B7QPq5gGiBg7MuAAAAABJRU5ErkJggg==',
);



void _seedCatalog({
  required List<Media> trending,
  required List<Media> popular,
  List<Media> topRated = const [],
  List<AiredEpisode> aired = const [],
}) {
  catalog.value = CatalogState(
    LoadStatus.ready,
    snapshot: CatalogSnapshot(
      trending: trending,
      popular: popular,
      source: CatalogSource.anilist,
    ),
  );
  trendingFeed.seed(trending, more: false);
  popularFeed.seed(popular, more: false);
  topRatedFeed.seed(topRated, more: false);
  airedFeed.items.value = aired;
  airedFeed.ended.value = true;
  airedFeed.failed.value = false;
}

FakeAuthGateway _signedIn() => FakeAuthGateway()
  ..signedIn = true
  ..email = 'hamza@example.com'
  ..usernameValue = 'hamza_test'
  ..user = AuthUser(
    id: 'user-1',
    email: 'hamza@example.com',
    displayName: 'Hamza Test',
    createdAt: DateTime(2023, 5, 1),
  );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(_reset);

  test(
    'dated history, library persistence and post parsing are real',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final yesterday = now.subtract(const Duration(days: 1));
      final store = HistoryStore(prefs);
      await store.record(
        HistoryEvent(
          mediaId: 1,
          manga: false,
          number: 1,
          at: now,
          title: 'One',
          genres: const ['Action'],
        ),
      );
      // Same unit, same day: no second event.
      await store.record(
        HistoryEvent(
          mediaId: 1,
          manga: false,
          number: 1,
          at: now,
          title: 'One',
        ),
      );
      await store.record(
        HistoryEvent(
          mediaId: 1,
          manga: false,
          number: 2,
          at: yesterday,
          title: 'One',
        ),
      );
      await store.record(
        HistoryEvent(
          mediaId: 2,
          manga: true,
          number: 1.5,
          at: now,
          title: 'Two',
        ),
      );
      await store.setRating(1, 9);
      await store.setAvatar(index: 3);

      expect(store.events, hasLength(3));
      expect(store.watchedOf(1), {1, 2});
      expect(store.episodesPerDay().last, 1);
      expect(store.episodesPerDay()[5], 1);
      expect(store.chaptersRead, 1);
      expect(store.streakDays(), 2);
      expect(store.ratingOf(1), 9);

      final reloaded = HistoryStore(prefs);
      await reloaded.load();
      expect(reloaded.events, hasLength(3));
      expect(reloaded.watchedOf(1), {1, 2});
      expect(reloaded.ratingOf(1), 9);
      expect(reloaded.avatarIndex, 3);

      final list = MyList(prefs);
      await list.set(
        const ListEntry(
          id: 9,
          manga: false,
          title: 'Persisted',
          cover: '',
          status: 'watching',
          genres: ['Drama'],
          totalUnits: 24,
        ),
      );
      final listReloaded = MyList(prefs);
      await listReloaded.load();
      expect(listReloaded.of(9)?.title, 'Persisted');
      expect(listReloaded.of(9)?.genres, ['Drama']);
      expect(listReloaded.of(9)?.totalUnits, 24);

      final malformed = CommunityRepository.parsePost({
        'id': 'p1',
        'user_id': 'u1',
        'author_name': null,
        'body': 'hello',
        'created_at': 'not-a-date',
        'post_likes': null,
        'replies': null,
      }, 'me');
      expect(malformed?.author, 'مستخدم');
      expect(malformed?.likes, 0);
      expect(malformed?.replies, 0);
      expect(malformed?.liked, isFalse);
      expect(CommunityRepository.parsePost({'body': 'x'}, 'me'), isNull);
      expect(CommunityRepository.parsePost({'id': 'p2'}, 'me'), isNull);
      final liked = CommunityRepository.parsePost({
        'id': 'p3',
        'user_id': 'u2',
        'author_name': 'Sara',
        'body': 'hi',
        'created_at': now.toIso8601String(),
        'post_likes': [
          {'user_id': 'me'},
          {'user_id': 'u3'},
        ],
        'replies': [
          {'id': 'r1'},
        ],
      }, 'me');
      expect(liked?.likes, 2);
      expect(liked?.liked, isTrue);
      expect(liked?.replies, 1);
    },
  );

  testWidgets('my profile zero state is honest, never sample numbers', (
    t,
  ) async {
    await _pump(
      t,
      ReferenceMyProfileScreen(auth: FakeAuthGateway()),
      height: 2400,
    );
    await t.pump(const Duration(milliseconds: 1700));
    expect(find.text('ملفك على هذا الجهاز'), findsOneWidget);
    expect(find.text('سجّل دخولك عشان يتزامن تقدمك'), findsOneWidget);
    expect(find.text('ساعة مشاهدة (تقدير)'), findsOneWidget);
    expect(find.text('فصل قرأته'), findsWidgets);
    expect(find.text('أعمال مكتملة'), findsOneWidget);
    expect(find.text('نشاط آخر 7 أيام'), findsOneWidget);
    expect(find.text('كل نوع بروحه'), findsNothing);
    expect(find.text('إحصائياتك، كل نوع بروحه'), findsNothing);
    await t.tap(find.text('مانهوا').first);
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('إحصائيات المانهوا'), findsOneWidget);
    expect(_says('حمزة'), findsNothing);
  });

  testWidgets('hero rotates through top-rated titles (not fixed)', (t) async {
    _seedCatalog(
      trending: [fakeMedia(503, 'Trending Show')],
      popular: [fakeMedia(504, 'Popular Show')],
      topRated: [
        fakeMedia(601, 'Hero Alpha', banner: 'https://x/a.jpg'),
        fakeMedia(602, 'Hero Beta', banner: 'https://x/b.jpg'),
        fakeMedia(603, 'Hero Gamma', banner: 'https://x/c.jpg'),
      ],
    );
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        auth: _signedIn(),
        communitySource: FakeCommunitySource()..signedIn = false,
      ),
      height: 2600,
    );
    String heroTitle() {
      for (final name in ['Hero Alpha', 'Hero Beta', 'Hero Gamma']) {
        // Hero title is the large one (26px, compact sheet); rows list these too.
        final big = find.byWidgetPredicate(
          (w) => w is Text && w.data == name && (w.style?.fontSize ?? 0) >= 25,
        );
        if (big.evaluate().isNotEmpty) return name;
      }
      return '';
    }

    final first = heroTitle();
    expect(first, isNotEmpty);
    await t.pump(const Duration(seconds: 9));
    await t.pump(const Duration(milliseconds: 1300));
    final second = heroTitle();
    expect(second, isNotEmpty);
    expect(second, isNot(first));
  });

  testWidgets('home renders real feeds in the approved order', (t) async {
    await myList.set(
      const ListEntry(
        id: 501,
        manga: false,
        title: 'Continue Show',
        cover: '',
        status: 'watching',
        genres: ['Action'],
        totalUnits: 12,
      ),
    );
    lastEpisode.value = const {501: 3};
    _seedCatalog(
      trending: [fakeMedia(503, 'Trending Show')],
      popular: [fakeMedia(504, 'Popular Show')],
      topRated: [fakeMedia(502, 'Hero Show', meta: '9.1')],
      aired: [AiredEpisode(fakeMedia(505, 'Aired Show'), 2, DateTime.now())],
    );
    DetailsArgs? details;
    PlayerArgs? player;
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        auth: _signedIn(),
        communitySource: FakeCommunitySource()..signedIn = false,
        onOpenDetails: (args) => details = args,
        onOpenPlayer: (args) => player = args,
      ),
      height: 2600,
    );
    expect(_says('Hamza Test'), findsOneWidget);
    expect(find.text('Hero Show'), findsWidgets);
    expect(find.text('شاهد الآن'), findsOneWidget);
    expect(find.text('Continue Show'), findsOneWidget);
    expect(find.text('الحلقة 3 من 12'), findsOneWidget);
    expect(_says('لأنك شاهدت'), findsNothing);

    final headings = [
      'أكمل المشاهدة',
      'رائج الآن',
      'الأعلى تقييمًا',
      'أحدث الحلقات',
      'الأكثر شعبية',
    ];
    final tops = [
      for (final h in headings)
        // «الأعلى تقييمًا» is also the hero badge; the row is last.
        t
            .getTopLeft(
              h == 'الأعلى تقييمًا' ? find.text(h).last : find.text(h).first,
            )
            .dy,
    ];
    for (var i = 1; i < tops.length; i++) {
      expect(tops[i], greaterThan(tops[i - 1]), reason: headings[i]);
    }

    await _tapText(t, 'Continue Show');
    expect(player?.mediaId, 501);
    expect(player?.episode, 3);
    await _tapText(t, 'Trending Show');
    expect(details?.id, 503);
    await _tapText(t, 'شاهد الآن');
    expect(player?.mediaId, 502);
    expect(player?.episode, 1);
  });

  testWidgets('home empty continue hint dismisses and persists', (t) async {
    _seedCatalog(
      trending: [fakeMedia(503, 'Trending Show')],
      popular: [fakeMedia(504, 'Popular Show')],
      topRated: [fakeMedia(502, 'Hero Show')],
    );
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        auth: FakeAuthGateway(),
        communitySource: FakeCommunitySource()..signedIn = false,
      ),
      height: 2200,
    );
    expect(find.text('لسا ما بديت شيء'), findsOneWidget);
    await _tap(t, find.byKey(const ValueKey('homeHintDismiss')));
    expect(find.text('لسا ما بديت شيء'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('home_hint_dismissed'), isTrue);
  });

  testWidgets('home catalog failure shows error and retry', (t) async {
    catalog.value = const CatalogState(LoadStatus.error, error: 'offline');
    topRatedFeed.loaderOverride = (_) async => throw StateError('down');
    airedFeed.loaderOverride = (_) async => throw StateError('down');
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        auth: FakeAuthGateway(),
        communitySource: FakeCommunitySource()..signedIn = false,
      ),
      height: 2200,
    );
    await t.pump(const Duration(milliseconds: 300));
    expect(_says('ما قدرنا نجيب البيانات'), findsWidgets);
    expect(find.text('حاول مرة ثانية'), findsWidgets);
  });

  testWidgets('library filters real entries and continues playback', (t) async {
    await myList.set(
      const ListEntry(
        id: 511,
        manga: false,
        title: 'Watch Library',
        cover: '',
        status: 'watching',
        genres: ['Action'],
        totalUnits: 12,
      ),
    );
    await myList.set(
      const ListEntry(
        id: 512,
        manga: true,
        title: 'Read Library',
        cover: '',
        status: 'reading',
        genres: ['Drama'],
        totalUnits: 100,
      ),
    );
    await myList.set(
      const ListEntry(
        id: 513,
        manga: false,
        title: 'Done Library',
        cover: '',
        status: 'completed',
        totalUnits: 12,
      ),
    );
    await myList.set(
      const ListEntry(
        id: 514,
        manga: false,
        title: 'Planned Library',
        cover: '',
        status: 'planned',
      ),
    );
    lastEpisode.value = const {511: 4};
    DetailsArgs? details;
    PlayerArgs? player;
    ReaderArgs? reader;
    await _pump(
      t,
      ReferenceLibraryScreen(
        onOpenDetails: (args) => details = args,
        onOpenPlayer: (args) => player = args,
        onOpenReader: (args) => reader = args,
      ),
      height: 2200,
    );
    await t.pump(const Duration(milliseconds: 1000));
    expect(find.text('مكتبتي'), findsOneWidget);
    // Approved preview: no stat cards on top of the library.
    expect(find.text('عمل في مكتبتي'), findsNothing);
    expect(find.text('حلقة شاهدتها'), findsNothing);
    expect(find.text('Watch Library'), findsOneWidget);
    expect(find.text('Read Library'), findsOneWidget);

    await _tapText(t, 'أشاهد الآن');
    expect(find.text('Watch Library'), findsOneWidget);
    expect(find.text('Read Library'), findsNothing);
    await _tapText(t, 'الكل');
    await _tapText(t, 'Watch Library');
    expect(details?.id, 511);
    await _tap(t, _icon('play').first);
    expect(player?.mediaId, 511);
    expect(player?.episode, 4);

    await _tapText(t, 'أقرأ الآن');
    expect(find.text('Read Library'), findsOneWidget);
    expect(find.text('Watch Library'), findsNothing);
    await _tap(t, _icon('book-open').first);
    expect(reader?.mediaId, 512);
    expect(reader?.chapter, 1);
  });

  testWidgets('library empty state is honest', (t) async {
    await _pump(t, const ReferenceLibraryScreen(), height: 1600);
    expect(find.text('مكتبتك فاضية بعد'), findsOneWidget);
  });

  FakeBrowseSource detailBrowse() {
    final browse = FakeBrowseSource();
    browse.detailsById[101] = fakeDetail(
      101,
      'Detail Show',
      altTitle: 'Romaji Detail',
      synopsis: 'A real fake synopsis.',
      similar: [fakeMedia(102, 'Similar Show', meta: '8.9')],
      characters: const [
        CharacterInfo(
          name: 'Hero Char',
          role: 'MAIN',
          voiceActor: 'Voice Actor',
        ),
        CharacterInfo(name: 'Side Char', role: 'SUPPORTING'),
      ],
      staff: const [StaffInfo(name: 'Staff Person', role: 'Director')],
    );
    return browse;
  }

  testWidgets('details info, similar, rating and status persist', (t) async {
    DetailsArgs? details;
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(id: 101, title: 'Detail Show', manga: false),
        source: detailBrowse(),
        // Arabic story is mandatory: the panel shows the Arabic
        // synopsis, never the English AniList text.
        arabic: FakeArabicSource()..synopsisArResult = 'قصة عربية حقيقية.',
        comments: FakeCommentsSource(),
        onOpenDetails: (args) => details = args,
      ),
      height: 2800,
    );
    expect(find.text('Detail Show'), findsWidgets);
    expect(find.text('ملخص القصة'), findsOneWidget);
    expect(_says('قصة عربية حقيقية.'), findsOneWidget);
    expect(_says('A real fake synopsis.'), findsNothing);
    expect(find.text('أعمال مشابهة'), findsOneWidget);
    expect(find.text('Similar Show'), findsOneWidget);

    await _tapText(t, 'Similar Show');
    expect(details?.id, 102);

    await _tapText(t, 'قيّم');
    expect(find.text('قيّم هذا العمل'), findsOneWidget);
    await _tapText(t, '8');
    expect(historyStore.ratingOf(101), 8);
    expect(find.text('قيّمته 8'), findsOneWidget);

    await _tapText(t, 'أضف لمكتبتي');
    expect(find.text('حالة العمل في مكتبتك'), findsOneWidget);
    await _tapText(t, 'أشاهد الآن');
    expect(myList.of(101)?.status, 'watching');
    expect(myList.of(101)?.genres, contains('Action'));
    expect(myList.of(101)?.totalUnits, 12);

    await _tapText(t, 'أشاهد الآن');
    await _tapText(t, 'إزالة من مكتبتي');
    // Destructive: confirm first, entry still there until then.
    expect(myList.of(101), isNotNull);
    await _tapText(t, 'إزالة');
    expect(myList.of(101), isNull);
  });

  testWidgets('details episodes play, mark seen and comment', (t) async {
    final comments = FakeCommentsSource()
      ..comments = [
        EpisodeComment('c1', 'me', 'Me', 'My old comment', DateTime.now()),
        EpisodeComment('c2', 'u2', 'Sara', 'Sara comment', DateTime.now()),
      ];
    PlayerArgs? player;
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(id: 101, title: 'Detail Show', manga: false),
        source: detailBrowse(),
        arabic: FakeArabicSource()..episodesResult = const [1, 2, 3],
        comments: comments,
        onOpenPlayer: (args) => player = args,
      ),
      height: 2600,
    );
    await _tapText(t, 'الحلقات');
    expect(find.text('الحلقة 1'), findsOneWidget);
    expect(find.text('الحلقة 2'), findsOneWidget);
    expect(_says('ترجمة عربية'), findsWidgets);

    await _tapText(t, 'الحلقة 2');
    expect(player?.mediaId, 101);
    expect(player?.episode, 2);
    // Variants travel in PlayerArgs; no global leak into next player.

    // Rows open oldest first, so the first eye is episode 1.
    await _tap(t, _icon('eye-off').first);
    expect(historyStore.isWatched(101, 1), isTrue);

    await _tap(t, _icon('message-circle').at(1));
    expect(find.text('تعليقات الحلقة 1'), findsOneWidget);
    expect(find.text('Sara comment'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'New comment');
    await _tap(t, _icon('send').last);
    expect(find.text('New comment'), findsOneWidget);
    expect(comments.calls, contains('post:101:episode:1:New comment'));

    await _tap(t, _icon('trash-2').first);
    expect(comments.calls.where((c) => c.startsWith('remove:')), isEmpty);
    await _tapText(t, 'حذف');
    expect(comments.calls.where((c) => c.startsWith('remove:')), isNotEmpty);
  });

  testWidgets('details Arabic unavailable, error retry and manga chapters', (
    t,
  ) async {
    final browse = detailBrowse();
    browse.detailsById[104] = fakeDetail(104, 'Unavailable Show');
    browse.detailsById[103] = fakeDetail(
      103,
      'Manga Show',
      episodes: null,
      chapters: 120,
    );

    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(
          id: 104,
          title: 'Unavailable Show',
          manga: false,
        ),
        source: browse,
        arabic: FakeArabicSource()..episodesResult = null,
        comments: FakeCommentsSource(),
      ),
      height: 2200,
    );
    await _tapText(t, 'الحلقات');
    // No Arabic source listing: aired episodes still show and play
    // through the raw+addon Arabic path (never unavailable, never
    // English subtitles).
    expect(find.text('الحلقة 1'), findsOneWidget);
    expect(_says('ترجمة بواسطة الإضافات'), findsWidgets);

    final arabic = FakeArabicSource()..episodesError = StateError('down');
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(id: 101, title: 'Detail Show', manga: false),
        source: browse,
        arabic: arabic,
        comments: FakeCommentsSource(),
      ),
      height: 2200,
    );
    await _tapText(t, 'الحلقات');
    // Aired episodes from AniList's count stay on screen even when
    // the source listing fails (old-app behaviour): the player
    // resolves each episode, so no error panel blanks the tab.
    expect(find.text('الحلقة 1'), findsOneWidget);
    expect(find.text('حاول مرة ثانية'), findsNothing);

    ReaderArgs? reader;
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(id: 103, title: 'Manga Show', manga: true),
        source: browse,
        arabic: FakeArabicSource()
          ..chaptersResult = const [
            Chapter('c2', '2', 'Second', 10, language: 'ar'),
            Chapter('c1', '1', '', 10, language: 'ar'),
          ],
        comments: FakeCommentsSource(),
        onOpenReader: (args) => reader = args,
      ),
      height: 2200,
    );
    await _tapText(t, 'الفصول');
    expect(find.text('الفصل 2 · Second'), findsOneWidget);
    await _tapText(t, 'الفصل 1');
    expect(reader?.mediaId, 103);
    expect(reader?.chapter, 1);
    expect(reader?.chapterId, 'c1');
  });

  testWidgets('details statistics, cast, empty tabs and signed-out comments', (
    t,
  ) async {
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(id: 101, title: 'Detail Show', manga: false),
        source: detailBrowse(),
        arabic: FakeArabicSource(),
        comments: FakeCommentsSource(),
      ),
      height: 2600,
    );
    await _tapText(t, 'الإحصائيات');
    expect(find.text('توزيع التقييمات'), findsOneWidget);
    expect(find.text('قوائم المستخدمين'), findsOneWidget);
    expect(_says('أغلب الأصوات عند تقييم 9/10'), findsOneWidget);
    await _tapText(t, 'الشخصيات والطاقم');
    expect(find.text('الشخصيات الرئيسية'), findsOneWidget);
    expect(find.text('Hero Char'), findsOneWidget);
    expect(_says('Voice Actor'), findsWidgets);
    expect(find.text('Staff Person'), findsOneWidget);

    final emptyBrowse = FakeBrowseSource();
    emptyBrowse.detailsById[105] = fakeDetail(
      105,
      'Empty Detail',
      scoreDistribution: const {},
      statusDistribution: const {},
    );
    var login = false;
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(id: 105, title: 'Empty Detail', manga: false),
        source: emptyBrowse,
        arabic: FakeArabicSource(),
        comments: FakeCommentsSource()..signedIn = false,
        onOpenLogin: () => login = true,
      ),
      height: 2600,
    );
    await _tapText(t, 'الإحصائيات');
    expect(find.text('لا أصوات بعد'), findsNWidgets(2));
    await _tapText(t, 'الشخصيات والطاقم');
    expect(find.text('لا بيانات شخصيات بعد'), findsOneWidget);
    await _tap(t, _icon('message-circle').first);
    expect(find.text('سجّل دخولك عشان تعلّق'), findsOneWidget);
    await _tapText(t, 'تسجيل الدخول');
    expect(login, isTrue);
  });

  testWidgets('details not-found and load error are honest', (t) async {
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(title: 'Missing Show', manga: false),
        source: FakeBrowseSource(),
        arabic: FakeArabicSource(),
        comments: FakeCommentsSource(),
      ),
      height: 1800,
    );
    expect(find.text('ما لقينا هذا العمل'), findsOneWidget);

    final browse = FakeBrowseSource()..detailError = StateError('down');
    browse.detailsById[106] = fakeDetail(106, 'Recovered Detail');
    await _pump(
      t,
      ReferenceDetailsScreen(
        args: const DetailsArgs(
          id: 106,
          title: 'Recovered Detail',
          manga: false,
        ),
        source: browse,
        arabic: FakeArabicSource(),
        comments: FakeCommentsSource(),
      ),
      height: 2200,
    );
    expect(find.text('حاول مرة ثانية'), findsOneWidget);
    browse.detailError = null;
    await _tapText(t, 'حاول مرة ثانية');
    expect(find.text('Recovered Detail'), findsWidgets);
  });

  testWidgets('community signed-out and not-configured states', (t) async {
    var login = false;
    await _pump(
      t,
      ReferenceCommunityScreen(
        source: FakeCommunitySource()..signedIn = false,
        onOpenLogin: () => login = true,
      ),
      height: 2000,
    );
    expect(find.text('سجّل دخولك عشان تدخل المجتمع'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    await _tapText(t, 'تسجيل الدخول');
    expect(login, isTrue);

    await _pump(
      t,
      ReferenceCommunityScreen(
        source: FakeCommunitySource()..configured = false,
      ),
      height: 1600,
    );
    expect(find.text('المجتمع مش مضبوط في هذا الإصدار'), findsOneWidget);
  });

  testWidgets('community feed publishes, likes and replies for real', (
    t,
  ) async {
    final source = FakeCommunitySource()
      ..posts = [
        Post('p1', 'me', 'Me', 'My post', DateTime.now(), 2, false, 0),
        Post('p2', 'u2', 'Sara', 'Sara post', DateTime.now(), 0, false, 1),
      ];
    source.repliesByPost['p2'] = [
      Reply('r1', 'u2', 'Sara', 'Existing reply', DateTime.now()),
    ];
    await _pump(t, ReferenceCommunityScreen(source: source), height: 2600);
    expect(find.text('آخر النقاشات'), findsOneWidget);
    expect(find.text('Sara post'), findsOneWidget);
    expect(find.text('المشاهدة الجماعية'), findsOneWidget);
    expect(find.text('افتح غرفة'), findsOneWidget);
    expect(find.text('ادخل الغرفة'), findsNothing);

    await t.enterText(find.byType(TextField).first, 'Hello community');
    await _tapText(t, 'انشر');
    expect(find.text('Hello community'), findsOneWidget);
    expect(source.calls, contains('create:Hello community'));

    await _tap(t, _icon('heart').first);
    expect(source.posts.first.liked, isTrue);
    expect(source.posts.first.likes, 1);

    await _tap(t, _icon('message-circle').last);
    expect(find.text('الردود'), findsOneWidget);
    expect(find.text('Existing reply'), findsOneWidget);
    await t.enterText(find.byType(TextField).last, 'My reply');
    await _tap(t, _icon('send').last);
    expect(find.text('My reply'), findsOneWidget);
    expect(source.calls, contains('reply:p2:My reply'));
    await t.pump(const Duration(milliseconds: 2700));
  });

  testWidgets('community delete, like revert and feed retry', (t) async {
    final source = FakeCommunitySource()
      ..posts = [
        Post('p1', 'me', 'Me', 'Delete me', DateTime.now(), 0, false, 0),
      ];
    await _pump(t, ReferenceCommunityScreen(source: source), height: 2000);
    await _tap(t, _icon('trash-2').first);
    expect(find.text('حذف المنشور؟'), findsOneWidget);
    await _tapText(t, 'حذف');
    expect(find.text('Delete me'), findsNothing);
    expect(source.calls, contains('delete:p1'));
    await t.pump(const Duration(milliseconds: 2700));

    final likeFail = FakeCommunitySource()
      ..likeError = StateError('down')
      ..posts = [
        Post('p2', 'u2', 'Sara', 'Like post', DateTime.now(), 2, false, 0),
      ];
    await _pump(t, ReferenceCommunityScreen(source: likeFail), height: 2000);
    await _tap(t, _icon('heart').first);
    expect(likeFail.posts.first.likes, 2);
    expect(likeFail.posts.first.liked, isFalse);
    await t.pump(const Duration(milliseconds: 2700));

    final feedFail = FakeCommunitySource()..feedError = StateError('down');
    await _pump(t, ReferenceCommunityScreen(source: feedFail), height: 2000);
    expect(find.text('حاول مرة ثانية'), findsOneWidget);
    feedFail
      ..feedError = null
      ..posts = [
        Post('p3', 'u2', 'Sara', 'Recovered post', DateTime.now(), 0, false, 0),
      ];
    await _tapText(t, 'حاول مرة ثانية');
    expect(find.text('Recovered post'), findsOneWidget);
  });

  testWidgets('profile rows show real identity and values only', (t) async {
    themeModeN.value = ThemeMode.light;
    final importer = FakeImporter();
    importer.connections[ImportProvider.animeCloud] = const ImportConnection(
      provider: ImportProvider.animeCloud,
      connected: true,
      displayName: 'cloud@example.com',
    );
    importer.connections[ImportProvider.animeSlayer] = const ImportConnection(
      provider: ImportProvider.animeSlayer,
      connected: true,
      displayName: 'slayer-user',
    );
    var syncOpened = false;
    await _pump(
      t,
      ReferenceProfileScreen(
        auth: _signedIn(),
        importer: importer,
        onOpenSync: () => syncOpened = true,
      ),
      height: 2600,
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Hamza Test'), findsOneWidget);
    expect(find.text('hamza@example.com'), findsOneWidget);
    expect(find.text('الحسابات والمزامنة'), findsOneWidget);
    expect(find.text('حسابان مرتبطان'), findsOneWidget);
    expect(find.text('التنزيلات'), findsOneWidget);
    expect(find.text('المظهر'), findsOneWidget);
    expect(find.text('فاتح'), findsOneWidget);
    expect(_says('1.2 GB'), findsNothing);
    await _tapText(t, 'الحسابات والمزامنة');
    expect(syncOpened, isTrue);
  });

  testWidgets('avatar picker validates, persists and syncs', (t) async {
    // A pasted link is resolved first (a Pinterest page link
    // becomes its direct image URL, never saved as the page
    // link — Hamza, 2026-12-27), cropped, and uploaded to our
    // bucket: only the bucket storage token persists and syncs,
    // never the external URL (it would track viewers).
    // Resolver/uploader injected; no network.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '/tmp',
        );
    const bucketRef =
        'anivio-avatar-storage:123e4567-e89b-12d3-a456-426614174000/avatar.png?v=1';
    String? synced;
    int? saved;
    Uint8List? uploaded;
    await _pump(
      t,
      ReferenceAvatarScreen(
        auth: _signedIn(),
        onResolveUrl: (url) async =>
            ResolvedAvatarImage(bytes: _avatarPng, directUrl: url),
        onUploadAvatar: (png) async {
          uploaded = png;
          return bucketRef;
        },
        onSyncAvatar: (value) async => synced = value,
        onSave: (index) => saved = index,
      ),
      height: 2400,
    );
    expect(find.text('صورة الملف'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'notaurl');
    await _tapText(t, 'حفظ الصورة');
    expect(_says('الرابط مش صحيح'), findsOneWidget);
    expect(synced, isNull);
    expect(saved, isNull);

    await t.enterText(find.byType(TextField), 'https://example.com/avatar.jpg');
    // Preview first so auto-framing lands before save captures it.
    await t.ensureVisible(find.text('معاينة الرابط'));
    await t.runAsync(() async {
      await t.tap(find.text('معاينة الرابط'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await t.pump();
    // Resolve -> auto-frame -> crop capture -> upload runs on real
    // async (image decode/encode), like avatar_url_gallery_test.
    await t.ensureVisible(find.text('حفظ الصورة'));
    await t.runAsync(() async {
      await t.tap(find.text('حفظ الصورة'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    // Interleave frames (crop capture) with real async (decode/IO).
    for (var i = 0; i < 20 && uploaded == null; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
    }
    await t.pump();
    expect(uploaded, isNotNull);
    expect(synced, bucketRef);
    expect(synced, isNot(contains('example.com')));
    expect(saved, isNotNull);
    expect(historyStore.avatarUrl, bucketRef);
  });

  testWidgets('avatar sync failure keeps local choice; preset syncs', (
    t,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '/tmp',
        );
    const bucketRef =
        'anivio-avatar-storage:123e4567-e89b-12d3-a456-426614174001/avatar.png?v=1';
    int? saved;
    await _pump(
      t,
      ReferenceAvatarScreen(
        auth: _signedIn(),
        onResolveUrl: (url) async =>
            ResolvedAvatarImage(bytes: _avatarPng, directUrl: url),
        onUploadAvatar: (png) async => bucketRef,
        onSyncAvatar: (_) async => throw StateError('down'),
        onSave: (index) => saved = index,
      ),
      height: 2400,
    );
    await t.enterText(find.byType(TextField), 'https://example.com/second.jpg');
    // Preview first so auto-framing lands before save captures it.
    await t.ensureVisible(find.text('معاينة الرابط'));
    await t.runAsync(() async {
      await t.tap(find.text('معاينة الرابط'));
      await Future<void>.delayed(const Duration(milliseconds: 600));
    });
    await t.pump();
    await t.ensureVisible(find.text('حفظ الصورة'));
    await t.runAsync(() async {
      await t.tap(find.text('حفظ الصورة'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    for (
      var i = 0;
      i < 20 && _says('اتحفظت الصورة على جهازك').evaluate().isEmpty;
      i++
    ) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
    }
    await t.pump();
    expect(_says('اتحفظت الصورة على جهازك'), findsOneWidget);
    expect(saved, isNull);
    // Local choice kept (bucket token), external URL never stored.
    expect(historyStore.avatarUrl, bucketRef);

    await historyStore.setAvatar(index: 4);
    String? synced;
    await _pump(
      t,
      ReferenceAvatarScreen(
        auth: FakeAuthGateway(),
        onSyncAvatar: (value) async => synced = value,
        onSave: (index) => saved = index,
      ),
      height: 2400,
    );
    await _tapText(t, 'حفظ الصورة');
    expect(synced, 'anivio-avatar:4');
    expect(saved, 4);
  });

  MatchedImportItem matchedItem(
    String id,
    String importedTitle, {
    required MatchConfidence confidence,
    Media? media,
    Media? suggested,
    bool conflict = false,
  }) => MatchedImportItem(
    imported: ImportedAnime(
      sourceId: id,
      titleAr: '',
      titleEn: importedTitle,
      watchedEpisodes: const {1, 2, 3},
      favorite: true,
      listStatus: 'watching',
    ),
    confidence: confidence,
    media: media,
    suggestedMedia: suggested,
    conflict: conflict,
    conflictNote: conflict ? 'تعارض مع حالتك في Anivio' : null,
  );

  testWidgets('slayer and witcher cards guide Google-linked accounts', (
    t,
  ) async {
    final importer = FakeImporter()
      ..slayerConfigured = true
      ..witcherConfigured = true;
    await _pump(t, ReferenceSyncScreen(importer: importer), height: 3400);
    await t.pump(const Duration(milliseconds: 300));

    // Slayer: no fake Google button, exact steps for the same account.
    await _tap(t, _says('أنمي سلاير').first);
    expect(find.text('حسابك في سلاير مربوط بجوجل؟'), findsOneWidget);
    expect(_says('ما فيش زر جوجل هنا'), findsOneWidget);
    expect(_says('نسيت كلمة السر'), findsOneWidget);
    expect(_says('نفس حسابك، ونفس سجلّك'), findsOneWidget);
    expect(find.text('تسجيل الدخول بجوجل'), findsNothing);

    // Witcher carries the same honest guidance.
    await _tap(t, _says('أنمي ويتشر').first);
    expect(find.text('حسابك في ويتشر مربوط بجوجل؟'), findsOneWidget);
    expect(_says('عيّن كلمة سر لحسابك'), findsOneWidget);
  });

  testWidgets('sync connect, review, apply and disconnect are real', (t) async {
    final importer = FakeImporter()
      ..history = ImportedHistory(
        provider: ImportProvider.animeCloud,
        items: const [],
        fetchedAt: DateTime.now(),
        warnings: const ['Warning text'],
      )
      ..matched = [
        matchedItem(
          'a',
          'Exact Import',
          confidence: MatchConfidence.idMatch,
          media: fakeMedia(701, 'Exact Work'),
        ),
        matchedItem(
          'b',
          'Fuzzy Import',
          confidence: MatchConfidence.fuzzySuggested,
          suggested: fakeMedia(702, 'Fuzzy Work'),
        ),
        matchedItem(
          'c',
          'Missing Import',
          confidence: MatchConfidence.unmatched,
        ),
        matchedItem(
          'd',
          'Conflict Import',
          confidence: MatchConfidence.idMatch,
          media: fakeMedia(704, 'Conflict Work'),
          conflict: true,
        ),
      ]
      ..applyResult = const ImportApplyResult(
        appliedTitles: 1,
        appliedEpisodes: 3,
        skippedTitles: 2,
      );
    await _pump(t, ReferenceSyncScreen(importer: importer), height: 2800);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('الحسابات والمزامنة'), findsOneWidget);
    expect(find.text('ربط الحساب واستيراد التقدم'), findsOneWidget);

    await _tap(t, _says('أنمي سلاير').first);
    expect(find.text('الاتصال مش مضبوط في هذا الإصدار'), findsOneWidget);
    await _tap(t, _says('أنمي ويتشر').first);
    expect(find.text('الاتصال مش مضبوط في هذا الإصدار'), findsWidgets);

    await t.enterText(find.byType(TextField).at(0), 'cloud@example.com');
    await t.enterText(find.byType(TextField).at(1), 'secret-password');
    await _tapText(t, 'ربط الحساب واستيراد التقدم');
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('مراجعة الاستيراد من أنمي كلاود'), findsOneWidget);
    expect(find.text('Warning text'), findsOneWidget);
    expect(find.text('Exact Import'), findsOneWidget);
    expect(find.text('Fuzzy Import'), findsOneWidget);
    expect(find.text('استيراد 1 عملًا'), findsOneWidget);

    // The review list is lazy (346 works): address each row's toggle
    // by the row's key, since scrolling renumbers built toggles.
    Finder toggleOf(String sourceId) => find.descendant(
      of: find.byKey(ValueKey('import-review-$sourceId')),
      matching: find.byType(AnimatedContainer),
    );
    await _tap(t, toggleOf('b'));
    expect(find.text('استيراد 2 عملًا'), findsOneWidget);
    await _tap(t, toggleOf('c'));
    await _tap(t, toggleOf('d'));
    expect(find.text('استيراد 2 عملًا'), findsOneWidget);

    await _tapText(t, 'استيراد 2 عملًا');
    await t.pump(const Duration(milliseconds: 500));
    // Result line; the connected line above it now carries the
    // same count from the shared store.
    expect(_says('استُورد 1 عملًا (3 حلقة)، وتخطّينا'), findsOneWidget);
    expect(
      _says('آخر استيراد الآن · استُورد 1 عملًا (3 حلقة)'),
      findsOneWidget,
    );
    expect(importer.appliedItems.where((i) => i.confirmed), hasLength(2));
    expect(
      importer.calls,
      contains('connect:animecloud:cloud@example.com:true'),
    );
    expect(importer.calls, contains('fetch:animecloud'));
    expect(importer.calls, contains('match:animecloud'));
    expect(importer.calls, contains('apply:2'));
    expect(importer.calls, contains('lastImport:animecloud'));
    expect(find.text('مرتبط بـ cloud@example.com'), findsOneWidget);
    expect(find.text('مزامنة الآن'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 3300));

    // Disconnect is two-step: the tap only arms the inline hold
    // button; only a full hold actually disconnects.
    await _tapText(t, 'قطع الربط');
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('قطع ربط أنمي كلاود'), findsOneWidget);
    expect(find.text('ربط الحساب واستيراد التقدم'), findsNothing);
    final hold = find.text('قطع ربط أنمي كلاود');
    await t.ensureVisible(hold);
    await t.pump();
    final gesture = await t.startGesture(t.getCenter(hold));
    await t.pump();
    await t.pump(const Duration(milliseconds: 2300));
    await t.pump(const Duration(milliseconds: 1000));
    await gesture.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(importer.calls, contains('disconnect:animecloud'));
    expect(find.text('ربط الحساب واستيراد التقدم'), findsOneWidget);
    final password = t.widget<TextField>(find.byType(TextField).at(1));
    expect(password.controller!.text, isEmpty);
    await t.pump(const Duration(milliseconds: 3300));
  });

  testWidgets('sync failure is honest and connected sync-now reviews', (
    t,
  ) async {
    final failing = FakeImporter()
      ..connectError = ImportException('بيانات الدخول غلط');
    await _pump(t, ReferenceSyncScreen(importer: failing), height: 2400);
    await t.pump(const Duration(milliseconds: 500));
    await t.enterText(find.byType(TextField).at(0), 'cloud@example.com');
    await t.enterText(find.byType(TextField).at(1), 'wrong-password');
    await _tapText(t, 'ربط الحساب واستيراد التقدم');
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('بيانات الدخول غلط'), findsOneWidget);
    expect(find.text('ربط الحساب واستيراد التقدم'), findsOneWidget);
    expect(_says('مرتبط بـ'), findsNothing);
    final password = t.widget<TextField>(find.byType(TextField).at(1));
    expect(password.controller!.text, isEmpty);

    final connected = FakeImporter()
      ..matched = [
        matchedItem(
          'a',
          'Exact Import',
          confidence: MatchConfidence.idMatch,
          media: fakeMedia(701, 'Exact Work'),
        ),
      ];
    connected.connections[ImportProvider.animeCloud] = ImportConnection(
      provider: ImportProvider.animeCloud,
      connected: true,
      displayName: 'cloud@example.com',
      lastImportAt: DateTime.now(),
      lastImportTitles: 346,
      lastImportEpisodes: 5200,
    );
    await _pump(t, ReferenceSyncScreen(importer: connected), height: 2400);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('مرتبط بـ cloud@example.com'), findsOneWidget);
    // Same imported count account settings reports (one source).
    expect(_says('استُورد 346 عملًا (5200 حلقة)'), findsOneWidget);
    await _tapText(t, 'مزامنة الآن');
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('مراجعة الاستيراد من أنمي كلاود'), findsOneWidget);
    await _tapText(t, 'إلغاء');
    expect(find.text('مراجعة الاستيراد من أنمي كلاود'), findsNothing);
  });

  testWidgets('my profile seeded stats come from dated history', (t) async {
    // Earlier in this file the details eye-toggle recorded episode 1 of
    // 101 today. Add 601 today+yesterday and one chapter today. 603's
    // last-episode record is only a resume pointer: it contributes
    // no watched episodes (exact watched sets only).
    final now = DateTime.now();
    await myList.set(
      const ListEntry(
        id: 601,
        manga: false,
        title: 'Seeded Watching',
        cover: '',
        status: 'watching',
        genres: ['Action'],
        totalUnits: 12,
      ),
    );
    await myList.set(
      const ListEntry(
        id: 602,
        manga: true,
        title: 'Seeded Reading',
        cover: '',
        status: 'reading',
        genres: ['Action'],
        totalUnits: 100,
      ),
    );
    await myList.set(
      const ListEntry(
        id: 603,
        manga: false,
        title: 'Seeded Done',
        cover: '',
        status: 'completed',
        genres: ['Drama'],
        totalUnits: 12,
      ),
    );
    await historyStore.record(
      HistoryEvent(
        mediaId: 601,
        manga: false,
        number: 1,
        at: now,
        title: 'Seeded Watching',
        genres: const ['Action'],
      ),
    );
    await historyStore.record(
      HistoryEvent(
        mediaId: 601,
        manga: false,
        number: 2,
        at: now.subtract(const Duration(days: 1)),
        title: 'Seeded Watching',
        genres: const ['Action'],
      ),
    );
    await historyStore.record(
      HistoryEvent(
        mediaId: 602,
        manga: true,
        number: 1,
        at: now,
        title: 'Seeded Reading',
        genres: const ['Action'],
      ),
    );
    lastEpisode.value = const {603: 5};

    await _pump(t, ReferenceMyProfileScreen(auth: _signedIn()), height: 2800);
    await t.pump(const Duration(milliseconds: 2800));
    expect(find.text('Hamza Test'), findsOneWidget);
    expect(_says('عضو منذ'), findsWidgets);
    expect(find.text('يوم متتالي'), findsOneWidget);
    // Hours estimate from the exact watched sets accumulated in
    // this file so far (earlier tests record episodes too), at
    // 24 minutes per episode — computed, not a fixed number.
    final watchedIds = <int>{
      ...lastEpisode.value.keys,
      for (final e in myList.entries)
        if (!e.manga) e.id,
      for (final e in historyStore.events)
        if (!e.manga) e.mediaId,
    };
    final episodesWatched = watchedIds.fold(
      0,
      (sum, id) => sum + historyStore.seenEpisodeCount(id),
    );
    final hours = episodesWatched * 24 / 60;
    final hoursLabel = hours == hours.roundToDouble()
        ? '${hours.round()}'
        : hours.toStringAsFixed(1);
    expect(_says('≈$hoursLabel'), findsWidgets);
    expect(find.text('ساعة مشاهدة (تقدير)'), findsOneWidget);
    expect(find.text('فصل قرأته'), findsWidgets);
    expect(find.text('أعمال مكتملة'), findsOneWidget);
    // Approved preview: no number cards; per-type underline tabs.
    expect(find.text('في المكتبة'), findsNothing);
    expect(find.text('أنمي'), findsWidgets);
    expect(find.text('إحصائيات الأنمي'), findsOneWidget);
    expect(find.text('3'), findsWidgets);
    await t.ensureVisible(find.text('مانهوا').at(1));
    await t.tap(find.text('مانهوا').at(1));
    // Approved animation: 380ms calm crossfade before the swap.
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('إحصائيات المانهوا'), findsOneWidget);
    // Exact watched sets checked above: 101 ep1 (eye) + 601 eps 1-2.
  });

  testWidgets('home because-you-watched appears only with real history', (
    t,
  ) async {
    await historyStore.record(
      HistoryEvent(
        mediaId: 700,
        manga: false,
        number: 1,
        at: DateTime.now(),
        title: 'Seed Show',
        genres: const ['Action'],
      ),
    );
    _seedCatalog(
      trending: [fakeMedia(503, 'Trending Show')],
      popular: [fakeMedia(504, 'Popular Show')],
      topRated: [fakeMedia(502, 'Hero Show')],
    );
    final browse = FakeBrowseSource()
      ..browseResults = [
        fakeMedia(700, 'Seed Show'),
        fakeMedia(701, 'Because Work'),
      ];
    await _pump(
      t,
      ReferenceHomeScreen(
        source: browse,
        auth: FakeAuthGateway(),
        communitySource: FakeCommunitySource()..signedIn = false,
      ),
      height: 2800,
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('لأنك شاهدت Seed Show'), findsOneWidget);
    expect(find.text('Because Work'), findsOneWidget);
    expect(browse.lastGenre, 'Action');
  });
}
