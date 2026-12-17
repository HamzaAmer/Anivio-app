// Frame harness: the myprofile entrance with the scroll, one PNG per frame.
//   flutter test tool/capture/myprofile_scroll_test.dart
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
  testWidgets('record the myprofile entrance with the scroll', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(402, 874);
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

    Directory('/downloads/myprofile-scroll').createSync(recursive: true);
    var n = 0;
    Future<void> shot() async {
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('/downloads/myprofile-scroll/s${n.toString().padLeft(3, '0')}.png')
            .writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
      n++;
    }

    // Bars run at the top of the screen.
    for (var i = 0; i < 14; i++) {
      await shot();
      await tester.pump(const Duration(milliseconds: 33));
    }
    // Scroll the line chart into view, then let it draw.
    for (var i = 0; i < 8; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -55));
      await tester.pump(const Duration(milliseconds: 33));
      await shot();
    }
    for (var i = 0; i < 20; i++) {
      await shot();
      await tester.pump(const Duration(milliseconds: 33));
    }
    // Scroll the donut into view, then let it sweep.
    for (var i = 0; i < 8; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -55));
      await tester.pump(const Duration(milliseconds: 33));
      await shot();
    }
    for (var i = 0; i < 26; i++) {
      await shot();
      await tester.pump(const Duration(milliseconds: 33));
    }
  });
}
