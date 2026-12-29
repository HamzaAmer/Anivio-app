// Home hero follows the type chip (Hamza 2026-12-30): الكل mixes
// anime + manga + manhwa in the rotating hero, أنمي is anime only,
// مانغا manga only, مانهوا manhwa only, أفلام films only. And under
// Apple glass the hero swap carries no fade/opacity layer — that
// layer composited the poster over floating Mia.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/glass/app_glass.dart' show liquidGlassN;
import 'package:anivio/glass/glass_segmented.dart' show GlassChip;
import 'package:anivio/glass/native_glass.dart' show nativeGlassSupportedN;
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'phase3_fakes.dart';

Media _work(
  int id,
  String name, {
  bool manga = false,
  String? country,
  String? format,
}) => Media(
  name,
  'https://example.invalid/$id.jpg',
  meta: '8.5',
  id: id,
  year: 2024,
  manga: manga,
  country: country,
  format: format,
  genres: const ['Action'],
);

final _anime = _work(1, 'Hero Anime', format: 'TV');
final _film = _work(2, 'Hero Film', format: 'MOVIE');
final _manga = _work(3, 'Hero Manga', manga: true, country: 'JP');
final _manhwa = _work(4, 'Hero Manhwa', manga: true, country: 'KR');

/// The hero subtree's key names the work it shows: hero-<id>-<name>.
String _heroKey(WidgetTester t) {
  final keys = [
    for (final w in t.widgetList<KeyedSubtree>(find.byType(KeyedSubtree)))
      if (w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('hero-'))
        (w.key! as ValueKey<String>).value,
  ];
  expect(keys, isNotEmpty, reason: 'hero is on screen');
  return keys.first;
}

Future<void> _tapChip(WidgetTester t, String label) async {
  final chip = find.byWidgetPredicate(
    (w) => w is GlassChip && w.label == label,
  );
  expect(chip, findsOneWidget);
  await t.tap(chip);
  await t.pump();
  await t.pump(const Duration(milliseconds: 1300));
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
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
    nativeGlassSupportedN.value = false;
    liquidGlassN.value = false;
    catalog.value = CatalogState(
      LoadStatus.ready,
      snapshot: CatalogSnapshot(
        trending: [_anime, _film],
        popular: [_anime],
        source: CatalogSource.anilist,
      ),
    );
    // Feeds deliberately carry the wrong kinds too: the pool must
    // filter by the work itself, not trust the feed.
    topRatedFeed.seed([_anime, _film], more: false);
    mangaFeed.seed([_manga, _manhwa], more: false);
    manhwaFeed.seed([_manhwa, _manga], more: false);
    airedFeed.reset();
  });
  tearDown(() {
    nativeGlassSupportedN.value = false;
    liquidGlassN.value = false;
  });

  Future<void> pumpHome(WidgetTester t) async {
    t.view.physicalSize = const Size(402, 1200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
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
          if (format == 'MOVIE') return [_film];
          if (type == 'MANGA' && country == 'KR') return [_manhwa];
          if (type == 'MANGA') return [_manga];
          return [_anime];
        };
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        locale: const Locale('ar'),
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        home: ReferenceHomeScreen(source: browse),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
  }

  testWidgets('hero kind follows the chip', (t) async {
    await pumpHome(t);

    // الكل: one of anime/manga/manhwa, never the film.
    expect(
      _heroKey(t),
      anyOf(
        contains('Hero Anime'),
        contains('Hero Manga'),
        contains('Hero Manhwa'),
      ),
    );

    await _tapChip(t, 'أنمي');
    expect(_heroKey(t), contains('Hero Anime'));
    expect(find.text('شاهد الآن'), findsWidgets);

    await _tapChip(t, 'مانغا');
    expect(_heroKey(t), contains('Hero Manga'));
    expect(find.text('اقرأ الآن'), findsWidgets);

    await _tapChip(t, 'مانهوا');
    expect(_heroKey(t), contains('Hero Manhwa'));
    expect(find.text('اقرأ الآن'), findsWidgets);

    await _tapChip(t, 'أفلام');
    expect(_heroKey(t), contains('Hero Film'));
    expect(find.text('شاهد الآن'), findsWidgets);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('no fade layer over the hero under Apple glass', (t) async {
    nativeGlassSupportedN.value = true;
    liquidGlassN.value = true;
    await pumpHome(t);
    final hero = find.byWidgetPredicate(
      (w) =>
          w is KeyedSubtree &&
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('hero-'),
    );
    expect(hero, findsWidgets);
    // An Opacity/FadeTransition ancestor over the hero's native glass
    // buttons composited the poster over floating Mia (Hamza).
    expect(
      find.descendant(
        of: find.byType(AnimatedSwitcher),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 10));
  });
}
