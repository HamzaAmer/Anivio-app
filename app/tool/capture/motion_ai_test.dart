// Frame harness: the AI orb's idle breath, six seconds.
//   flutter test tool/capture/motion_ai_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/mia_reference.dart';

import 'motion_common.dart';

void main() {
  testWidgets('ai orb idle breath, frame by frame', (tester) async {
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
          home: ReferenceMiaScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final sink = FrameSink(tester, key, '/downloads/motion-ai');
    await sink.run(182); // ~6s at 30fps: one full breath out and back
    debugPrint('frames: ${sink.n}');
  });
}
