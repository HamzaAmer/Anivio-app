// Home section «المزيد» opens that section's endless category page
// (not Search): the page pages the section's own catalog query until
// the source truly runs out, dedupes, retries a failed page, and
// أحدث الحلقات pages the airing schedule into player cards.
// أكمل المشاهدة's «الكل» opens the library. Fake sources only.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/screens/category_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/real_data_widgets.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'phase3_fakes.dart';

/// Aired pages the shared fake cannot express (it answers one list
/// for every page): full page, short page, then the empty page that
/// truly ends the schedule.
class _AiredFake extends FakeBrowseSource {
  @override
  Future<List<AiredEpisode>> aired({int page = 1, int per = 20}) async {
    calls.add('aired:$page:$per');
    return switch (page) {
      1 => [
        for (var i = 1; i <= per; i++)
          AiredEpisode(fakeMedia(i, 'Aired $i'), i, DateTime.now()),
      ],
      2 => [
        for (var i = per + 1; i <= per + 3; i++)
          AiredEpisode(fakeMedia(i, 'Aired $i'), i, DateTime.now()),
      ],
      _ => const [],
    };
  }
}

Future<void> _pump(WidgetTester t, Widget child, {double height = 900}) async {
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

/// Scroll the category grid to its bottom until [until] shows (or
/// the drags run out and the expectation after reports it).
Future<void> _scrollToBottom(WidgetTester t, String until) async {
  for (var i = 0; i < 10; i++) {
    if (find.text(until).evaluate().isNotEmpty) return;
    await t.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await t.pump(const Duration(milliseconds: 400));
  }
}

/// In this checkout assets/home/brand_icon.jpg is base64 text, not a
/// binary image, so pumping Home reports one image-decode exception
/// (pre-existing: rooms_home_hero_test fails the same way here).
/// Drain exactly that exception; anything else still fails the test.
void _drainBrandIcon(WidgetTester t) {
  Object? e;
  while ((e = t.takeException()) != null) {
    expect('$e', contains('Invalid image data'));
  }
}

void _seedHome() {
  final show = fakeMedia(42, 'Home Show', banner: 'https://x/b.jpg');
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
  mangaFeed.seed([fakeMedia(43, 'Manga Show', manga: true)], more: false);
  manhwaFeed.seed([fakeMedia(44, 'Manhwa Show', manga: true)], more: false);
  airedFeed.items.value = [AiredEpisode(show, 1, DateTime.now())];
  airedFeed.ended.value = true;
  airedFeed.failed.value = false;
}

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
    SharedPreferences.setMockInitialValues({'home_hint_dismissed': true});
    await Prefs.load();
    for (final e in [...myList.entries]) {
      await myList.remove(e.id);
    }
    lastEpisode.value = const {};
    catalog.value = const CatalogState(LoadStatus.loading);
    for (final f in [topRatedFeed, mangaFeed, manhwaFeed]) {
      f.loaderOverride = null;
      f.reset();
    }
    airedFeed.loaderOverride = null;
    airedFeed.reset();
  });

  testWidgets('category pages its own query to the true end', (t) async {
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
          if (page == 1) {
            return [
              for (var i = 1; i <= per; i++)
                fakeMedia(i, 'Work $i', manga: true),
            ];
          }
          // Short last page, overlapping the first by one work.
          return [
            fakeMedia(per, 'Work $per', manga: true),
            for (var i = per + 1; i <= per + 4; i++)
              fakeMedia(i, 'Work $i', manga: true),
          ];
        };
    DetailsArgs? details;
    var backed = false;
    await _pump(
      t,
      ReferenceCategoryScreen(
        args: const HomeCategoryArgs(
          title: 'الأعلى تقييمًا',
          icon: 'star',
          subtitle: 'مانغا',
          sort: 'SCORE_DESC',
          type: 'MANGA',
        ),
        onBack: () => backed = true,
        onOpenDetails: (a) => details = a,
        source: browse,
      ),
    );
    expect(find.text('الأعلى تقييمًا'), findsOneWidget);
    expect(find.text('مانغا'), findsOneWidget);
    expect(find.text('Work 1'), findsOneWidget);

    await t.tap(find.text('Work 1'));
    await t.pump();
    expect(details?.id, 1);
    expect(details?.manga, isTrue);

    await _scrollToBottom(t, 'وصلت لآخر الأعمال المتاحة');
    expect(find.text('وصلت لآخر الأعمال المتاحة'), findsOneWidget);
    expect(find.text('Work 34'), findsOneWidget);
    // Page 1 then the short page 2 — and no page 3 after the end.
    expect(
      browse.calls,
      contains('browse:SCORE_DESC:MANGA:null:null:null:1:30'),
    );
    expect(
      browse.calls,
      contains('browse:SCORE_DESC:MANGA:null:null:null:2:30'),
    );
    expect(browse.calls.where((c) => c.endsWith(':3:30')), isEmpty);

    await t.drag(find.byType(CustomScrollView), const Offset(0, 5000));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byKey(const ValueKey('category-back')));
    await t.pump();
    expect(backed, isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('category first-page failure retries; a failed later '
      'page is a retry footer, not the end', (t) async {
    final browse = FakeBrowseSource();
    var page1Attempts = 0;
    var page2Attempts = 0;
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
          if (page == 1) {
            page1Attempts++;
            if (page1Attempts == 1) throw StateError('down');
            return [for (var i = 1; i <= per; i++) fakeMedia(i, 'Work $i')];
          }
          page2Attempts++;
          if (page2Attempts == 1) throw StateError('down');
          return [fakeMedia(31, 'Work 31')];
        };
    await _pump(
      t,
      ReferenceCategoryScreen(
        args: const HomeCategoryArgs(
          title: 'رائج الآن',
          icon: 'flame',
          subtitle: 'أنمي',
          sort: 'TRENDING_DESC',
        ),
        source: browse,
      ),
    );
    // First load failed outright: error panel, retry lands page 1.
    expect(find.text('ما قدرنا نجيب البيانات'), findsOneWidget);
    await t.tap(find.text('حاول مرة ثانية'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Work 1'), findsOneWidget);
    await _scrollToBottom(t, 'حاول مرة ثانية');
    expect(find.text('ما قدرنا نجيب البيانات'), findsOneWidget);
    expect(find.text('وصلت لآخر الأعمال المتاحة'), findsNothing);
    await t.ensureVisible(find.text('حاول مرة ثانية'));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('حاول مرة ثانية'));
    await t.pump(const Duration(milliseconds: 400));
    await _scrollToBottom(t, 'وصلت لآخر الأعمال المتاحة');
    expect(find.text('وصلت لآخر الأعمال المتاحة'), findsOneWidget);
    expect(find.text('Work 31'), findsOneWidget);
    expect(page2Attempts, 2);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('category empty first page is the honest empty panel', (t) async {
    final browse = FakeBrowseSource()..browseResults = const [];
    await _pump(
      t,
      ReferenceCategoryScreen(
        args: const HomeCategoryArgs(
          title: 'الأعلى تقييمًا',
          icon: 'star',
          subtitle: 'أفلام',
          sort: 'SCORE_DESC',
          format: 'MOVIE',
        ),
        source: browse,
      ),
    );
    expect(find.text('لا أعمال هنا بعد'), findsOneWidget);
    expect(browse.calls, ['browse:SCORE_DESC:ANIME:null:null:MOVIE:1:30']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('aired category pages episodes to the empty page and '
      'cards open the player', (t) async {
    final browse = _AiredFake();
    PlayerArgs? player;
    await _pump(
      t,
      ReferenceCategoryScreen(
        args: const HomeCategoryArgs(
          title: 'أحدث الحلقات',
          icon: 'clapperboard',
          subtitle: 'أنمي',
          aired: true,
        ),
        onOpenPlayer: (a) => player = a,
        source: browse,
      ),
    );
    expect(find.text('أحدث الحلقات'), findsOneWidget);
    expect(find.textContaining('الحلقة 1'), findsWidgets);
    await t.tap(find.byType(PosterCard).first);
    await t.pump();
    expect(player?.mediaId, 1);
    expect(player?.episode, 1);

    await _scrollToBottom(t, 'وصلت لآخر الحلقات المتاحة');
    expect(find.text('وصلت لآخر الحلقات المتاحة'), findsOneWidget);
    expect(find.text('Aired 33'), findsOneWidget);
    // Full page, short page, empty page: the short page alone does
    // not end the schedule.
    expect(browse.calls, ['aired:1:30', 'aired:2:30', 'aired:3:30']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('home المزيد opens each section category, never search', (
    t,
  ) async {
    _seedHome();
    final opened = <HomeCategoryArgs>[];
    var searched = false;
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        onSearch: () => searched = true,
        onOpenCategory: opened.add,
      ),
      height: 2600,
    );
    _drainBrandIcon(t);
    final more = find.text('المزيد');
    // «الكل» really includes the manga + manhwa rows too.
    expect(more, findsNWidgets(6));
    for (var i = 0; i < 6; i++) {
      await t.ensureVisible(more.at(i));
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(more.at(i));
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(searched, isFalse);
    expect(opened.map((a) => a.title), [
      'رائج الآن',
      'الأعلى تقييمًا',
      'أحدث الحلقات',
      'الأكثر شعبية',
      'رائج الآن',
      'رائج الآن',
    ]);
    expect(opened[0].sort, 'TRENDING_DESC');
    expect(opened[1].sort, 'SCORE_DESC');
    expect(opened[2].aired, isTrue);
    expect(opened[3].sort, 'POPULARITY_DESC');
    expect(opened.take(4).every((a) => a.type == 'ANIME'), isTrue);
    expect(opened.skip(4).every((a) => a.type == 'MANGA'), isTrue);
    _drainBrandIcon(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('manga/manhwa/movie chip المزيد carries that chip query', (
    t,
  ) async {
    _seedHome();
    final opened = <HomeCategoryArgs>[];
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        onOpenCategory: opened.add,
      ),
      height: 2600,
    );
    _drainBrandIcon(t);

    Future<void> tapChipMore(String chip) async {
      await t.ensureVisible(find.text(chip).first);
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(find.text(chip).first);
      await t.pump(const Duration(milliseconds: 400));
      final more = find.text('المزيد');
      expect(more, findsNWidgets(2), reason: chip);
      for (var i = 0; i < 2; i++) {
        await t.ensureVisible(more.at(i));
        await t.pump(const Duration(milliseconds: 200));
        await t.tap(more.at(i));
        await t.pump(const Duration(milliseconds: 200));
      }
    }

    await tapChipMore('مانغا');
    await tapChipMore('مانهوا');
    await tapChipMore('أفلام');

    expect(
      opened.map((a) => (a.subtitle, a.sort, a.type, a.country, a.format)),
      [
        ('مانغا', 'POPULARITY_DESC', 'MANGA', null, null),
        ('مانغا', 'SCORE_DESC', 'MANGA', null, null),
        ('مانهوا', 'POPULARITY_DESC', 'MANGA', 'KR', null),
        ('مانهوا', 'SCORE_DESC', 'MANGA', 'KR', null),
        ('أفلام', 'POPULARITY_DESC', 'ANIME', null, 'MOVIE'),
        ('أفلام', 'SCORE_DESC', 'ANIME', null, 'MOVIE'),
      ],
    );
    _drainBrandIcon(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('category pull-to-refresh refetches page 1', (t) async {
    final browse = FakeBrowseSource();
    var loads = 0;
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
          loads++;
          return [fakeMedia(loads, 'Load $loads')];
        };
    await _pump(
      t,
      ReferenceCategoryScreen(
        args: const HomeCategoryArgs(
          title: 'رائج الآن',
          icon: 'flame',
          subtitle: 'أنمي',
          sort: 'TRENDING_DESC',
        ),
        source: browse,
      ),
    );
    expect(find.text('Load 1'), findsOneWidget);
    await t.drag(find.byType(CustomScrollView), const Offset(0, 420));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 600));
    expect(loads, 2);
    expect(find.text('Load 2'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('أكمل المشاهدة الكل opens the library, not search', (t) async {
    _seedHome();
    await myList.set(
      const ListEntry(
        id: 501,
        manga: false,
        title: 'Continue Show',
        cover: '',
        status: 'watching',
        totalUnits: 12,
      ),
    );
    lastEpisode.value = const {501: 3};
    var library = false;
    var searched = false;
    await _pump(
      t,
      ReferenceHomeScreen(
        source: FakeBrowseSource(),
        onSearch: () => searched = true,
        onOpenLibrary: () => library = true,
      ),
      height: 2600,
    );
    _drainBrandIcon(t);
    // The chip الكل comes first in the tree; the section's الكل last.
    final all = find.text('الكل').last;
    await t.ensureVisible(all);
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(all);
    await t.pump(const Duration(milliseconds: 200));
    expect(library, isTrue);
    expect(searched, isFalse);
    _drainBrandIcon(t);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });
}
