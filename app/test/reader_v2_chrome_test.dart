// Reader v2 chrome (PR1): floating glass chapter pill + dropdown,
// … chapter-actions sheet (download first) + gear reading settings,
// floating bottom bar, scroll-hide with jitter
// threshold, centre-tap override + page pill, settings rows persisted,
// black chapter-transition page. No source name/URL anywhere.
import 'package:anivio/data/models.dart';
import 'package:anivio/glass/app_glass.dart' show liquidGlassN;
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/reader_reference.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('ReaderChromeScrollTracker', () {
    test('jitter under threshold never toggles', () {
      final tracker = ReaderChromeScrollTracker();
      expect(tracker.add(10), isNull);
      expect(tracker.add(-8), isNull); // direction change resets
      expect(tracker.add(12), isNull);
      expect(tracker.add(-12), isNull);
    });

    test('sustained down hides, sustained up shows', () {
      final tracker = ReaderChromeScrollTracker();
      expect(tracker.add(20), isNull);
      expect(tracker.add(20), isFalse); // crossed 28 downward
      expect(tracker.add(-20), isNull);
      expect(tracker.add(-20), isTrue); // crossed 28 upward
    });

    test('reset clears accumulation', () {
      final tracker = ReaderChromeScrollTracker();
      tracker.add(25);
      tracker.reset();
      expect(tracker.add(25), isNull);
    });
  });

  group('reader v2 chrome', () {
    List<Chapter> chapters() => const [
      Chapter('src|ch1', '1', '', 0, language: 'ar'),
      Chapter('src|ch2', '2', 'البداية', 0, language: 'ar'),
      Chapter('src|ch3', '3', '', 0, language: 'ar'),
    ];

    Future<void> pumpReader(
      WidgetTester t, {
      int mediaId = 9101,
      int chapter = 2,
      Map<String, Object> prefs = const {},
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
              title: 'Test Manga',
              chapter: chapter,
            ),
            onBack: () {},
            chaptersLoader: (_) async => chapters(),
            pagesLoader: (c) async => [
              for (var i = 0; i < 4; i++)
                ChapterPage(index: i, url: 'https://x/${c.number}/$i.jpg'),
            ],
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    /// Sheet entrance/exit are real animations: a mounting frame
    /// first, then time for the rise/spring to finish. A single
    /// pump(350) mounts the sheet at t=0 and it is still off-screen.
    Future<void> settleSheet(WidgetTester t) async {
      await t.pump();
      for (var i = 0; i < 7; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    bool chromeHidden(WidgetTester t) => t
        .widget<IgnorePointer>(find.byKey(const ValueKey('readerTopChrome')))
        .ignoring;

    testWidgets('floating chrome: pill, gear, bookmark, prev/next, slider', (
      t,
    ) async {
      await pumpReader(t);
      expect(find.byKey(const ValueKey('readerChapterPill')), findsOneWidget);
      expect(find.text('Test Manga'), findsOneWidget);
      expect(find.textContaining('الفصل 2'), findsWidgets);
      expect(find.byKey(const ValueKey('readerMoreMenu')), findsOneWidget);
      expect(find.byKey(const ValueKey('readerSettingsGear')), findsOneWidget);
      expect(find.byKey(const ValueKey('readerBookmark')), findsOneWidget);
      expect(find.byKey(const ValueKey('readerPrevChapter')), findsOneWidget);
      expect(find.byKey(const ValueKey('readerNextChapter')), findsOneWidget);
      expect(find.byKey(const ValueKey('readerSliderPill')), findsOneWidget);
      expect(find.textContaining('/ 4'), findsOneWidget);
      expect(chromeHidden(t), isFalse);
    });

    testWidgets('chapter pill dropdown checks current and switches', (t) async {
      await pumpReader(t, mediaId: 9102);
      await t.tap(find.byKey(const ValueKey('readerChapterPill')));
      await t.pump();
      expect(find.textContaining('الفصول'), findsOneWidget);
      // Current chapter row carries the check; tapping another opens it.
      await t.tap(find.byKey(const ValueKey('chapter3')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('الفصل 3'), findsWidgets);
      expect(find.textContaining('الفصول'), findsNothing);
    });

    testWidgets('chapter pop transparency follows Liquid Glass on/off', (
      t,
    ) async {
      addTearDown(() => liquidGlassN.value = false);
      Color panelColor() {
        final c = t.widget<Container>(
          find.byKey(const ValueKey('readerChapterPopPanel')),
        );
        return (c.decoration! as BoxDecoration).color!;
      }

      int popBlur() => find
          .descendant(
            of: find.byKey(const ValueKey('readerChapterPop')),
            matching: find.byType(BackdropFilter),
          )
          .evaluate()
          .length;

      // Glass off (the default): fully opaque, no backdrop blur —
      // nothing behind the list shows through.
      liquidGlassN.value = false;
      await pumpReader(t, mediaId: 9105);
      await t.tap(find.byKey(const ValueKey('readerChapterPill')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      expect(find.byKey(const ValueKey('readerChapterPop')), findsOneWidget);
      expect(panelColor(), const Color(0xFF1A1A20));
      expect(panelColor().a, 1.0);
      expect(popBlur(), 0);
      // Reference rows: dot + «الفصل N - العنوان», footer entry.
      expect(find.text('الفصل 2 - البداية'), findsOneWidget);
      expect(find.textContaining('كل الفصول والتحديد المتعدد'), findsOneWidget);
      expect(find.text('ترجمة عربية'), findsNothing);

      // Glass on: the reference glass — rgba(26,26,32,.68) + blur.
      liquidGlassN.value = true;
      await t.pump();
      expect(panelColor(), const Color(0xAD1A1A20));
      expect(popBlur(), 1);

      // Footer enters multi-select in place; bar keeps its count.
      await t.tap(find.byKey(const ValueKey('chapterSelectEnter')));
      await t.pump();
      expect(find.byKey(const ValueKey('chapterSelectBar')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('chapter3')));
      await t.pump();
      expect(find.text('تم تحديد 1'), findsOneWidget);
    });

    testWidgets('… sheet: download first, share, no source/web entry', (
      t,
    ) async {
      String? copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await pumpReader(t, mediaId: 9103);
      await t.tap(find.byKey(const ValueKey('readerMoreMenu')));
      await settleSheet(t);
      expect(find.text('إجراءات الفصل'), findsWidgets);
      expect(find.byKey(const ValueKey('readerDownloadRow')), findsOneWidget);
      expect(find.text('تنزيل الفصل'), findsOneWidget);
      expect(find.byKey(const ValueKey('readerShare')), findsOneWidget);
      expect(find.byKey(const ValueKey('readerMarkRead')), findsOneWidget);
      expect(find.byKey(const ValueKey('readerAllChapters')), findsNothing);
      expect(find.text('مشاركة'), findsOneWidget);
      expect(find.textContaining('http'), findsNothing);
      expect(find.textContaining('المتصفح'), findsNothing);
      expect(find.textContaining('src|'), findsNothing);
      await t.tap(find.byKey(const ValueKey('readerShare')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('نُسخ عنوان الفصل للمشاركة'), findsOneWidget);
      expect(copied, 'Test Manga — الفصل 2 — البداية');
    });

    testWidgets('prev/next chapter buttons move between chapters', (t) async {
      await pumpReader(t, mediaId: 9104);
      await t.tap(find.byKey(const ValueKey('readerNextChapter')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('الفصل 3'), findsWidgets);
      // At the last chapter, next is an honest toast, not a dead tap.
      await t.tap(find.byKey(const ValueKey('readerNextChapter')));
      await t.pump();
      expect(find.text('هذا آخر فصل عربي متاح حتى الآن'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('readerPrevChapter')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('الفصل 2'), findsWidgets);
    });

    testWidgets('scroll down hides ALL chrome incl. page pill, up shows', (
      t,
    ) async {
      await pumpReader(t, mediaId: 9105);
      // Centre-tap hide first: page pill survives a tap hide…
      await t.tapAt(const Offset(200, 300));
      await t.pump(const Duration(milliseconds: 400));
      expect(chromeHidden(t), isTrue);
      expect(find.byKey(const ValueKey('readerPagePill')), findsOneWidget);
      // …but scrolling down hides everything, pill included.
      await t.drag(find.byType(ListView), const Offset(0, -260));
      await t.pump(const Duration(milliseconds: 400));
      expect(chromeHidden(t), isTrue);
      expect(find.byKey(const ValueKey('readerPagePill')), findsNothing);
      // Scrolling up brings the chrome back.
      await t.drag(find.byType(ListView), const Offset(0, 260));
      await t.pump(const Duration(milliseconds: 400));
      expect(chromeHidden(t), isFalse);
    });

    testWidgets('settings rows are real and persisted', (t) async {
      await pumpReader(t, mediaId: 9106);
      await t.tap(find.byKey(const ValueKey('readerSettingsGear')));
      await settleSheet(t);
      expect(find.text('وضع القراءة'), findsOneWidget);
      expect(find.text('الدوران'), findsOneWidget);
      // PR2: tap zones are per mode (vertical / paged separately).
      expect(find.text('مناطق اللمس — عمودي'), findsOneWidget);
      expect(find.text('مناطق اللمس — صفحات'), findsOneWidget);
      expect(find.text('خلفية القارئ'), findsOneWidget);

      // Rotation + tap zones persist.
      await t.tap(find.text('أفقي'));
      await t.pump();
      await t.tap(find.text('معكوس').first);
      await t.pump();

      // Side padding slider persists a percentage.
      await t.scrollUntilVisible(
        find.text('الحشو الجانبي'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await t.pump();
      final slider = find.byKey(const ValueKey('readerSidePaddingSlider'));
      await t.tapAt(t.getCenter(slider) + const Offset(-40, 0));
      await t.pump();
      expect(find.text('0%'), findsNothing);

      // Border crop toggle persists; scroll-hide has no toggle.
      await t.scrollUntilVisible(
        find.text('قص حدود الصورة'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await t.pump();
      await t.tap(find.text('يزيل الإطارات حول الصفحة تلقائيًا'));
      await t.pump();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('reader_rotation'), 'landscape');
      expect(prefs.getString('reader_tap_zones_vertical'), 'reverse');
      expect(prefs.getDouble('reader_side_padding'), greaterThan(0));
      expect(prefs.getBool('reader_border_crop'), isTrue);
    });

    testWidgets('scroll-hide always on, even with legacy pref off', (t) async {
      await pumpReader(t, mediaId: 9107, prefs: {'reader_scroll_hide': false});
      await t.drag(find.byType(ListView), const Offset(0, -320));
      await t.pump(const Duration(milliseconds: 400));
      expect(chromeHidden(t), isTrue);
    });

    testWidgets('settings and actions sheets are fully separate', (t) async {
      await pumpReader(t, mediaId: 9110);
      await t.tap(find.byKey(const ValueKey('readerSettingsGear')));
      await settleSheet(t);
      expect(find.text('إعدادات القارئ'), findsOneWidget);
      expect(find.byKey(const ValueKey('readerDownloadRow')), findsNothing);
      expect(find.text('تنزيل الفصل'), findsNothing);
      expect(
        find.byKey(const ValueKey('readerSheetSwitch-actions')),
        findsNothing,
      );
      await t.tapAt(const Offset(200, 60));
      await settleSheet(t);
      await t.tap(find.byKey(const ValueKey('readerMoreMenu')));
      await settleSheet(t);
      expect(find.byKey(const ValueKey('readerDownloadRow')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('readerSheetSwitch-settings')),
        findsNothing,
      );
      expect(find.text('وضع القراءة'), findsNothing);
    });

    testWidgets('swipe down on ⋯ and up on gear open their sheets', (t) async {
      await pumpReader(t, mediaId: 9111);
      await t.drag(
        find.byKey(const ValueKey('readerMoreMenu')),
        const Offset(0, 90),
      );
      await settleSheet(t);
      expect(find.byKey(const ValueKey('readerDownloadRow')), findsOneWidget);
      // Drag the sheet down past the dismiss distance: it closes.
      final gesture = await t.startGesture(
        t.getCenter(find.byKey(const ValueKey('readerDownloadRow'))),
      );
      await gesture.moveBy(const Offset(0, 60));
      await t.pump();
      await gesture.moveBy(const Offset(0, 200));
      await t.pump();
      await gesture.up();
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.byKey(const ValueKey('readerDownloadRow')), findsNothing);
      await t.drag(
        find.byKey(const ValueKey('readerSettingsGear')),
        const Offset(0, -90),
      );
      await settleSheet(t);
      expect(find.text('وضع القراءة'), findsOneWidget);
    });

    testWidgets('auto-scroll pill hidden unless enabled in settings', (
      t,
    ) async {
      await pumpReader(t, mediaId: 9112);
      expect(find.byKey(const ValueKey('readerAutoPill')), findsNothing);
      await t.tap(find.byKey(const ValueKey('readerSettingsGear')));
      await settleSheet(t);
      await t.scrollUntilVisible(
        find.text('تشغيل التمرير التلقائي'),
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await t.pump();
      await t.drag(find.byType(Scrollable).last, const Offset(0, -260));
      await t.pump(const Duration(milliseconds: 400));
      await t.tap(find.text('تشغيل التمرير التلقائي'));
      await settleSheet(t);
      // Close the sheet: the pill is now there.
      await t.tapAt(const Offset(200, 70));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('readerAutoPill')), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('reader_auto_enabled'), isTrue);
    });

    testWidgets('auto-scroll pill shows when enabled pref is on', (t) async {
      await pumpReader(t, mediaId: 9113, prefs: {'reader_auto_enabled': true});
      expect(find.byKey(const ValueKey('readerAutoPill')), findsOneWidget);
    });

    testWidgets('black transition page names the next chapter', (t) async {
      await pumpReader(t, mediaId: 9108, chapter: 3);
      await t.scrollUntilVisible(
        find.byKey(const ValueKey('readerTransition')),
        400,
      );
      await t.pump();
      expect(find.text('انتهى الفصل 3'), findsOneWidget);
      expect(find.text('هذا آخر فصل عربي متاح حتى الآن'), findsWidgets);
      expect(find.text('آخر فصل متاح'), findsOneWidget);
      expect(find.text('قائمة الفصول'), findsOneWidget);
    });
  });
}
