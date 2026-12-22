// Reader v2 engine (PR2): true page dimensions + reserved aspect,
// in-page resume, in-place zoom, content-aware border crop, per-mode
// gap/tap zones, per-title auto mode + settings, decode width /
// image quality. Pure logic first, then the screen wired to it.
import 'dart:convert';
import 'dart:typed_data';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/reader_engine.dart';
import 'package:anivio/data/reading_progress.dart';
import 'package:anivio/data/sources/backend_chapter_source.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/reader_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

Uint8List _rgba(int w, int h, (int, int, int) Function(int x, int y) px) {
  final bytes = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final (r, g, b) = px(x, y);
      final i = (y * w + x) * 4;
      bytes[i] = r;
      bytes[i + 1] = g;
      bytes[i + 2] = b;
      bytes[i + 3] = 255;
    }
  }
  return bytes;
}

void main() {
  group('detectBorderCrop', () {
    test('white frame is cropped per side, content untouched', () {
      // 100x100, white frame: 5 left, 10 top, 5 right, 0 bottom.
      final img = _rgba(100, 100, (x, y) {
        if (x < 5 || x >= 95 || y < 10) return (255, 255, 255);
        return (120, 40, 60);
      });
      final crop = detectBorderCrop(img, 100, 100);
      expect(crop.left, closeTo(0.05, 0.001));
      expect(crop.top, closeTo(0.10, 0.001));
      expect(crop.right, closeTo(0.05, 0.001));
      expect(crop.bottom, 0);
    });

    test('black frame works, no frame crops nothing (no fixed %)', () {
      final framed = _rgba(
        100,
        100,
        (x, y) => y < 8 ? (0, 0, 0) : (200, 180, 160),
      );
      expect(detectBorderCrop(framed, 100, 100).top, closeTo(0.08, 0.001));

      final fullBleed = _rgba(100, 100, (x, y) => (90, 60, 140));
      expect(detectBorderCrop(fullBleed, 100, 100).isEmpty, isTrue);
    });

    test('blank page and huge frames are capped, never eaten', () {
      final blank = _rgba(100, 100, (x, y) => (255, 255, 255));
      expect(detectBorderCrop(blank, 100, 100).isEmpty, isTrue);

      // 40% white top: crop stops at the 12% cap.
      final tall = _rgba(
        100,
        100,
        (x, y) => y < 40 ? (255, 255, 255) : (10, 90, 90),
      );
      expect(detectBorderCrop(tall, 100, 100).top, closeTo(0.12, 0.001));
    });

    test('cropped aspect follows the visible page', () {
      const crop = PageCrop(left: 0.05, right: 0.05, top: 0.1);
      expect(crop.croppedAspect(0.68), closeTo(0.68 * 0.9 / 0.9, 0.0001));
    });
  });

  group('ReaderLayout (reserved aspect, in-page resume math)', () {
    final layout = ReaderLayout(
      aspects: const [0.5, 0.5, 1.0], // heights 800, 800, 400 at w=400
      contentWidth: 400,
      gap: 10,
      header: 58,
    );

    test('offsets include header and per-mode gap', () {
      expect(layout.offsetOf(0), 58);
      expect(layout.offsetOf(1), 58 + 800 + 10);
      expect(layout.offsetOf(2), 58 + 800 + 10 + 800 + 10);
      expect(layout.totalHeight, 58 + 810 + 810 + 400);
    });

    test('positionAt gives exact page + in-page fraction', () {
      expect(layout.positionAt(0), (page: 0, fraction: 0.0));
      final mid = layout.positionAt(58 + 400);
      expect(mid.page, 0);
      expect(mid.fraction, closeTo(0.5, 0.0001));
      // Inside the gap: belongs to the page above, fraction 1.
      final gap = layout.positionAt(58 + 805);
      expect(gap.page, 0);
      expect(gap.fraction, 1);
      final third = layout.positionAt(layout.offsetFor(2, 0.25));
      expect(third.page, 2);
      expect(third.fraction, closeTo(0.25, 0.0001));
    });

    test('offsetFor round-trips positionAt (resume lands exactly)', () {
      for (final (page, fraction) in [(0, 0.0), (1, 0.63), (2, 0.99)]) {
        final at = layout.positionAt(layout.offsetFor(page, fraction));
        expect(at.page, page);
        expect(at.fraction, closeTo(fraction, 0.0001));
      }
    });
  });

  group('reserved aspect', () {
    test('unknown page borrows the chapter median, else fallback', () {
      expect(
        reservedAspect(chapterAspects: const [0.32, 0.34, 0.33]),
        closeTo(0.33, 0.0001),
      );
      expect(reservedAspect(own: 0.7, chapterAspects: const [0.33]), 0.7);
      expect(reservedAspect(), readerFallbackAspect);
    });
  });

  group('readerDecodeWidth / quality', () {
    test('high never caps below physical width, max doubles it', () {
      // iPhone-class: 390pt @3x = 1170 physical (old cap was 1200
      // vertical / 1600 paged regardless of screen).
      expect(
        readerDecodeWidth(physicalWidth: 1170, quality: readerQualityHigh),
        1170,
      );
      expect(
        readerDecodeWidth(physicalWidth: 1400, quality: readerQualityHigh),
        1400,
      );
      expect(
        readerDecodeWidth(physicalWidth: 1170, quality: readerQualityMax),
        2340,
      );
      expect(
        readerDecodeWidth(physicalWidth: 1170, quality: readerQualitySaver),
        702,
      );
    });

    test('very tall strips are held to 1.25x even on max', () {
      expect(
        readerDecodeWidth(
          physicalWidth: 1170,
          quality: readerQualityMax,
          aspect: 0.15,
        ),
        (1170 * 1.25).round(),
      );
    });
  });

  group('readerAutoVertical (per-title auto mode)', () {
    test('manhwa/manhua origins read vertical, manga paged', () {
      expect(readerAutoVertical(country: 'KR'), isTrue);
      expect(readerAutoVertical(country: 'CN'), isTrue);
      expect(readerAutoVertical(country: 'JP'), isFalse);
    });

    test('unknown origin: page shape decides, else undecided', () {
      expect(readerAutoVertical(aspects: const [0.3, 0.32, 0.31]), isTrue);
      expect(readerAutoVertical(aspects: const [0.68, 0.7, 0.69]), isFalse);
      expect(readerAutoVertical(), isNull);
    });
  });

  group('readerTapAction (per-mode tap zones)', () {
    test('centre always chrome; sides follow direction + zones', () {
      expect(
        readerTapAction(x: 200, width: 400, rtl: true, zones: 'default'),
        ReaderTapAction.chrome,
      );
      // RTL manga: left side is forward.
      expect(
        readerTapAction(x: 40, width: 400, rtl: true, zones: 'default'),
        ReaderTapAction.forward,
      );
      expect(
        readerTapAction(x: 360, width: 400, rtl: true, zones: 'default'),
        ReaderTapAction.back,
      );
      expect(
        readerTapAction(x: 40, width: 400, rtl: true, zones: 'reverse'),
        ReaderTapAction.back,
      );
      expect(
        readerTapAction(x: 40, width: 400, rtl: false, zones: 'default'),
        ReaderTapAction.back,
      );
      expect(
        readerTapAction(x: 40, width: 400, rtl: true, zones: 'off'),
        ReaderTapAction.none,
      );
      // Off never kills the centre chrome toggle.
      expect(
        readerTapAction(x: 200, width: 400, rtl: true, zones: 'off'),
        ReaderTapAction.chrome,
      );
    });
  });

  group('PageDimensionCache', () {
    test('round-trips sizes and crops, evicts oldest over capacity', () {
      final cache = PageDimensionCache(capacity: 2);
      cache.learn('a', const LearnedPage(width: 800, height: 1200));
      cache.learn(
        'b',
        const LearnedPage(width: 800, height: 2400, crop: PageCrop(top: 0.05)),
      );
      cache.learn('c', const LearnedPage(width: 700, height: 1000));
      expect(cache['a'], isNull); // evicted
      final restored = PageDimensionCache.decode(cache.encode());
      expect(restored['b']!.aspect, closeTo(800 / 2400, 0.0001));
      expect(restored['b']!.crop!.top, closeTo(0.05, 0.001));
      expect(restored['c']!.crop, isNull); // not analysed yet
    });

    test('corrupt cache decodes empty, never throws', () {
      expect(PageDimensionCache.decode('not json').length, 0);
      expect(PageDimensionCache.decode(null).length, 0);
    });
  });

  group('ReaderTitleSettings', () {
    test('round-trips only pinned fields', () {
      const settings = ReaderTitleSettings(
        vertical: true,
        gapVertical: 12,
        tapZonesPaged: 'off',
      );
      final restored = ReaderTitleSettings.decode(settings.encode());
      expect(restored.vertical, isTrue);
      expect(restored.gapVertical, 12);
      expect(restored.tapZonesPaged, 'off');
      expect(restored.rtl, isNull);
      expect(const ReaderTitleSettings().isEmpty, isTrue);
    });
  });

  group('in-page resume storage', () {
    test('page + offset round-trip; legacy positions still parse', () async {
      SharedPreferences.setMockInitialValues({});
      final store = ReadingProgressStore();
      await store.save(
        42,
        const ReadingPosition(
          'prov|ch9',
          '9',
          0.4,
          page: 7,
          offsetFraction: 0.63,
        ),
      );
      final loaded = await store.load(42);
      expect(loaded!.chapterId, 'prov|ch9');
      expect(loaded.chapterNumber, '9');
      expect(loaded.page, 7);
      expect(loaded.offsetFraction, closeTo(0.63, 0.0001));

      // A position written by the old build (no resume suffix).
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('guest_read_pos_43', 'prov|ch3|3|0.25');
      final legacy = await store.load(43);
      expect(legacy!.page, isNull);
      expect(legacy.scrollFraction, 0.25);
    });
  });

  group('backend page dimensions', () {
    BackendChapterSource source(Map<String, dynamic> payload) =>
        BackendChapterSource(
          BackendClient(
            ApiClient(
              client: MockClient(
                (r) async => http.Response(jsonEncode(payload), 200),
              ),
            ),
            baseUrlOverride: 'https://backend.example.com',
          ),
        );

    test('page_dimensions parallel list is read when sent', () async {
      final pages = await source({
        'pages': ['http://x/1.jpg', 'http://x/2.jpg'],
        'headers': <String, String>{},
        'page_dimensions': [
          {'width': 800, 'height': 2400},
          null,
        ],
      }).pages('prov|ch1');
      expect(pages[0].aspect, closeTo(800 / 2400, 0.0001));
      expect(pages[1].aspect, isNull);
    });

    test('object page entries are read; plain strings stay null', () async {
      final pages = await source({
        'pages': [
          {'url': 'http://x/1.jpg', 'width': 700, 'height': 1000},
          'http://x/2.jpg',
        ],
        'headers': <String, String>{},
      }).pages('prov|ch1');
      expect(pages[0].url, 'http://x/1.jpg');
      expect(pages[0].width, 700);
      expect(pages[1].aspect, isNull);
    });
  });

  group('reader screen engine wiring', () {
    Future<void> pumpReader(
      WidgetTester t, {
      String? country,
      Map<String, Object> prefs = const {},
      int mediaId = 9201,
    }) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({
        'reader_hint_seen': true,
        ...prefs,
      });
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceReaderScreen(
            args: ReaderArgs(
              mediaId: mediaId,
              title: 'Test Work',
              chapter: 1,
              country: country,
            ),
            onBack: () {},
            chaptersLoader: (_) async => const [
              Chapter('src|ch1', '1', '', 0, language: 'ar'),
            ],
            pagesLoader: (c) async => [
              for (var i = 0; i < 4; i++)
                ChapterPage(
                  index: i,
                  url: 'https://x/${c.number}/$i.jpg',
                  width: 800,
                  height: country == 'KR' ? 2400 : 1200,
                ),
            ],
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('auto mode: KR opens vertical over a paged global', (t) async {
      await pumpReader(t, country: 'KR', prefs: {'reader_vertical': false});
      expect(find.byType(ListView), findsWidgets);
      expect(find.byType(PageView), findsNothing);
    });

    testWidgets('auto mode: JP opens paged over a vertical global', (t) async {
      await pumpReader(t, country: 'JP', prefs: {'reader_vertical': true});
      expect(find.byType(PageView), findsOneWidget);
    });

    testWidgets('pinned per-title mode beats auto mode', (t) async {
      await pumpReader(
        t,
        country: 'KR',
        mediaId: 9202,
        prefs: {'guest_reader_title_9202': '{"v":false}'},
      );
      expect(find.byType(PageView), findsOneWidget);
    });

    testWidgets('pages reserve their true aspect (no jump box)', (t) async {
      await pumpReader(t, country: 'KR');
      final ratios = t
          .widgetList<AspectRatio>(find.byType(AspectRatio))
          .map((a) => a.aspectRatio)
          .toList();
      expect(ratios, isNotEmpty);
      expect(ratios.first, closeTo(800 / 2400, 0.001));
    });

    testWidgets('engine settings rows are real and persisted', (t) async {
      await pumpReader(t, country: 'JP');
      await t.tap(find.byKey(const ValueKey('readerSettingsGear')));
      await t.pump(const Duration(milliseconds: 300));
      // Per-mode tap zones, per-mode gaps, quality: all present.
      expect(find.text('مناطق اللمس — عمودي'), findsOneWidget);
      expect(find.text('مناطق اللمس — صفحات'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('readerGapVerticalSlider')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('readerGapPagedSlider')),
        findsOneWidget,
      );
      expect(find.text('جودة الصور'), findsOneWidget);

      await t.ensureVisible(find.text('قصوى'));
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.text('قصوى'));
      await t.pump(const Duration(milliseconds: 100));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('reader_quality'), readerQualityMax);
    });

    testWidgets('paged double-tap zooms in place, again resets', (t) async {
      await pumpReader(t, country: 'JP');
      final viewer = find.byType(InteractiveViewer).first;
      expect(viewer, findsOneWidget);
      await t.tap(viewer);
      await t.pump(const Duration(milliseconds: 60));
      await t.tap(viewer);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      var controller = t
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      expect(controller.value.getMaxScaleOnAxis(), greaterThan(2));
      // Still the same page in the same PageView — no overlay.
      expect(find.byType(PageView), findsOneWidget);

      await t.tap(viewer);
      await t.pump(const Duration(milliseconds: 60));
      await t.tap(viewer);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      controller = t
          .widget<InteractiveViewer>(viewer)
          .transformationController!;
      expect(controller.value.getMaxScaleOnAxis(), closeTo(1, 0.01));
    });

    double zoomScale(WidgetTester t) {
      final transforms = t
          .widgetList<Transform>(find.byType(Transform))
          .where((w) => w.filterQuality == FilterQuality.medium)
          .toList();
      if (transforms.isEmpty) return 1;
      return transforms.first.transform.getMaxScaleOnAxis();
    }

    testWidgets('vertical pinch follows the fingers, no preset jump', (
      t,
    ) async {
      await pumpReader(t, country: 'KR');
      final scrollable = t.state<ScrollableState>(
        find.byType(Scrollable).first,
      );
      final offsetBefore = scrollable.position.pixels;
      final g1 = await t.startGesture(const Offset(181, 400));
      final g2 = await t.startGesture(const Offset(221, 400));
      await t.pump();
      // Fingers 40 -> 60px apart: scale tracks at 1.5x, it does not
      // jump to the old preset 2x on the second finger.
      await g1.moveTo(const Offset(171, 400));
      await g2.moveTo(const Offset(231, 400));
      await t.pump();
      expect(zoomScale(t), closeTo(1.5, 0.05));
      // 40 -> 80px: exactly 2x, focal point held, scroll untouched.
      await g1.moveTo(const Offset(161, 400));
      await g2.moveTo(const Offset(241, 400));
      await t.pump();
      expect(zoomScale(t), closeTo(2, 0.05));
      expect(scrollable.position.pixels, offsetBefore);
      await g1.up();
      await g2.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(zoomScale(t), closeTo(2, 0.05));
      // Pinch back to ~1 closes in place at the same scroll offset.
      final g3 = await t.startGesture(const Offset(161, 400));
      final g4 = await t.startGesture(const Offset(241, 400));
      await t.pump();
      await g3.moveTo(const Offset(196, 400));
      await g4.moveTo(const Offset(206, 400));
      await t.pump();
      await g3.up();
      await g4.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(zoomScale(t), closeTo(1, 0.01));
      expect(scrollable.position.pixels, offsetBefore);
    });

    testWidgets('vertical double-tap glides in and back out', (t) async {
      await pumpReader(t, country: 'KR');
      await t.tapAt(const Offset(201, 400));
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(const Offset(201, 400));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(zoomScale(t), greaterThan(2));
      await t.tapAt(const Offset(201, 400));
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(const Offset(201, 400));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(zoomScale(t), closeTo(1, 0.01));
    });
  });
}
