// Frame harness: the reader's page turn, 180ms, in the reading direction.
//   flutter test tool/capture/motion_pageturn_test.dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/screens/reader_reference.dart';

import 'motion_common.dart';

void main() {
  testWidgets('reader page turn, frame by frame', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceReaderScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      for (var i = 1; i <= 16; i++) {
        await precacheImage(
          AssetImage('assets/reader/pages/p${i.toString().padLeft(2, '0')}.jpg'),
          tester.element(find.byType(ReferenceReaderScreen)),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();

    final dismiss = find.text('فهمت، يالله نقرأ');
    if (dismiss.evaluate().isNotEmpty) {
      await tester.tap(dismiss.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    // The reader opens in vertical scroll mode; switch to paged first.
    final mode = find.byWidgetPredicate(
      (w) => w is AnivioIcon && w.name == 'rows-3',
    );
    debugPrint('mode matches: ${mode.evaluate().length}');
    if (mode.evaluate().isNotEmpty) {
      await tester.tapAt(tester.getCenter(mode.first));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }
    debugPrint('pageviews: ${find.byType(PageView).evaluate().length}');

    final sink = FrameSink(tester, key, '/downloads/motion-pageturn');
    await sink.run(4);

    // LTR, the reader's default: forward is the right half.
    await tester.tapAt(const Offset(330, 430));
    await sink.run(18);

    // Switch the reading direction to RTL, the way his readers will have it.
    final settings = find.byWidgetPredicate(
      (w) => w is AnivioIcon && w.name == 'sliders-horizontal',
    );
    await tester.tapAt(tester.getCenter(settings.first));
    await sink.run(16);
    final rtl = find.text('يمين ← يسار (مانغا)');
    if (rtl.evaluate().isNotEmpty) {
      await tester.tap(rtl.first);
      await sink.run(12);
    }
    final close = find.byWidgetPredicate((w) => w is AnivioIcon && w.name == 'x');
    await tester.tapAt(tester.getCenter(close.first));
    await sink.run(16);

    // RTL: forward is the left half now.
    await tester.tapAt(const Offset(70, 430));
    await sink.run(20);
    debugPrint('frames: ${sink.n}');
  });
}
