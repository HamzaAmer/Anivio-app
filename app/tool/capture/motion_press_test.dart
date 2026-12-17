// Frame harness: press feedback on cards, chips and buttons (community).
//   flutter test tool/capture/motion_press_test.dart
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_motion.dart';
import 'package:anivio/screens/community_reference.dart';

import 'motion_common.dart';

void main() {
  testWidgets('press feedback, frame by frame', (tester) async {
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
          home: ReferenceCommunityScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      for (final a in [
        'assets/community/avatar.jpg',
        'assets/community/jjk.jpg',
        'assets/community/frieren.jpg',
        'assets/community/solo.jpg',
        'assets/community/onepiece.jpg',
        'assets/community/spy.jpg',
        'assets/community/aot.jpg',
      ]) {
        await precacheImage(
          AssetImage(a),
          tester.element(find.byType(ReferenceCommunityScreen)),
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final sink = FrameSink(tester, key, '/downloads/motion-press');
    final targets = find.byType(AnivioPressable);
    debugPrint('pressable surfaces: ${targets.evaluate().length}');
    for (var i = 0; i < targets.evaluate().length; i++) {
      debugPrint('  [$i] center=${tester.getCenter(targets.at(i))} size=${tester.getSize(targets.at(i))}');
    }

    await sink.run(6);

    // A chip, the publish button, then a post card after scrolling to it.
    for (final idx in [2, 5]) {
      if (targets.evaluate().length <= idx) continue;
      final at = tester.getCenter(targets.at(idx));
      final g = await tester.startGesture(at);
      await sink.run(10);
      await g.cancel(); // cancel, not up: the surface returns without the tap firing
      await sink.run(14);
    }

    // Scroll the feed so the post cards come into view.
    final g2 = await tester.startGesture(const Offset(200, 700));
    for (var i = 0; i < 14; i++) {
      await g2.moveBy(const Offset(0, -30));
      await sink.grab();
    }
    await g2.up();
    await sink.run(10);

    // Press a post card.
    final cards = find.byType(AnivioPressable);
    for (var i = 0; i < cards.evaluate().length; i++) {
      final c = tester.getCenter(cards.at(i));
      if (c.dy > 300 && c.dy < 800) {
        final g3 = await tester.startGesture(c);
        await sink.run(10);
        await g3.cancel();
        await sink.run(14);
        break;
      }
    }
    debugPrint('frames: ${sink.n}');
  });
}
