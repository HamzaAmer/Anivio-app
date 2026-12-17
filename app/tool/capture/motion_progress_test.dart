// Frame harness: continue-reading bars filling once, when they come into view.
//   flutter test tool/capture/motion_progress_test.dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/library_reference.dart';

import 'motion_common.dart';

void main() {
  testWidgets('home continue bars fill, frame by frame', (tester) async {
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
          home: ReferenceHomeScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      for (final a in [
        'assets/home/brand_icon.jpg',
        'assets/home/hero_frieren.jpg',
        'assets/home/continue_jujutsu.jpg',
        'assets/home/continue_solo.jpg',
      ]) {
        await precacheImage(
          AssetImage(a),
          tester.element(find.byType(ReferenceHomeScreen)),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    final sink = FrameSink(tester, key, '/downloads/motion-progress');
    await sink.run(4);
    // Scroll the continue-reading cards into view: their bars fill once.
    final g = await tester.startGesture(const Offset(200, 600));
    for (var i = 0; i < 12; i++) {
      await g.moveBy(const Offset(0, -24));
      await sink.grab();
    }
    await g.up();
    await sink.run(30);
    debugPrint('frames: ${sink.n}');
  });

  testWidgets('library row bars fill, frame by frame', (tester) async {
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
          home: ReferenceLibraryScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    final sink = FrameSink(tester, key, '/downloads/motion-progress-lib');
    await sink.run(36);
    debugPrint('library frames: ${sink.n}');
  });
}
