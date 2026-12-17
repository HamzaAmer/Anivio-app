// Frame harness: the myprofile entrance animation, one PNG per frame.
//   flutter test tool/capture/myprofile_frames_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/myprofile_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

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

void main() {
  testWidgets('capture the myprofile entrance frame by frame', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(402, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceMyProfileScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async {
      await precacheImage(
        const AssetImage('assets/profile/avatar.jpg'),
        tester.element(find.byType(ReferenceMyProfileScreen)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    Directory('/downloads/myprofile-frames').createSync(recursive: true);
    const step = Duration(milliseconds: 33);
    const frames = 55;
    for (var i = 0; i < frames; i++) {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('/downloads/myprofile-frames/f${i.toString().padLeft(3, '0')}.png')
            .writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pump(step);
    }
  });
}
