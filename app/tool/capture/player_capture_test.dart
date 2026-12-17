// Capture harness: the rebuilt player screen.
//   flutter test tool/capture/player_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/player_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  const families = {
    'Thmanyah Sans': ['Thmanyah Sans-Regular.ttf', 'Thmanyah Sans-Medium.ttf', 'Thmanyah Sans-Bold.ttf', 'Thmanyah Sans-ExtraBold.ttf'],
    'Inter': ['Inter-Variable.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final file = File('assets/fonts/$f');
      if (file.existsSync()) {
        loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
      }
    }
    await loader.load();
  }
}

void main() {
  testWidgets('capture the player at 402x874', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: const MaterialApp(debugShowCheckedModeBanner: false, home: ReferencePlayerScreen()),
    ));
    await tester.pump();
    await tester.runAsync(() async {
      await precacheImage(const AssetImage('assets/player/frame.jpg'),
          tester.element(find.byType(ReferencePlayerScreen)));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('/downloads/player-flutter-402.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  });
}
