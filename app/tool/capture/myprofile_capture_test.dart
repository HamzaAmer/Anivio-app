// Capture harness: the rebuilt my profile screen.
//   flutter test tool/capture/myprofile_capture_test.dart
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

Future<void> _capture(WidgetTester tester, Size size, String out) async {
  tester.view.physicalSize = size;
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
  await tester.pump(const Duration(milliseconds: 400));
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets('capture myprofile at 402x874', (tester) async {
    await _loadFonts();
    await _capture(
      tester,
      const Size(402, 874),
      '/downloads/myprofile-flutter-402.png',
    );
  });
  testWidgets('capture myprofile full height', (tester) async {
    await _loadFonts();
    await _capture(
      tester,
      const Size(402, 2200),
      '/downloads/myprofile-flutter-full.png',
    );
  });
}
