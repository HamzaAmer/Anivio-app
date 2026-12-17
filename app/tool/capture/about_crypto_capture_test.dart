// Capture harness: About crypto support section.
//   flutter test tool/capture/about_crypto_capture_test.dart
// Writes ../about-crypto.png (402x874 @2x), scrolled to the wallets.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/screens/about_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

void main() {
  setUpAll(() async {
    await loadThmanyahSans();
    final loader = FontLoader('Inter');
    final file = File('assets/fonts/Inter-Variable.ttf');
    if (file.existsSync()) {
      loader.addFont(
        Future.value(ByteData.view(file.readAsBytesSync().buffer)),
      );
    }
    await loader.load();
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('capture about crypto support', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceAboutScreen(onBack: () {}),
        ),
      ),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('الدعم بالعملات الرقمية'));
    await tester.pump();
    await tester.drag(find.byType(SingleChildScrollView), const Offset(0, 90));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('../about-crypto.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  });
}
