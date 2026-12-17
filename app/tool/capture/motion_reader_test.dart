// Frame harness: chapter rows revealing as they enter view, progress filling.
//   flutter test tool/capture/motion_reader_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/screens/reader_reference.dart';

import 'motion_common.dart';

Finder _icon(String name) =>
    find.byWidgetPredicate((w) => w is AnivioIcon && w.name == name);

void main() {
  testWidgets('reader chapter rows, frame by frame', (tester) async {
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
      for (final a in ['assets/reader/page1.jpg', 'assets/reader/page2.jpg']) {
        await precacheImage(
          AssetImage(a),
          tester.element(find.byType(ReferenceReaderScreen)),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();

    final sink = FrameSink(tester, key, '/downloads/motion-reader');

    final dismiss = find.text('فهمت، يالله نقرأ');
    if (dismiss.evaluate().isNotEmpty) {
      await tester.tap(dismiss.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }
    await sink.run(4);

    // Open the chapters sheet: the rows reveal in sequence as it lands.
    await tester.tap(_icon('list').first);
    await sink.run(40);

    await sink.run(20);
    debugPrint('frames: ${sink.n}');
  });
}
