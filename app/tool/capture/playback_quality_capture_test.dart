// Capture harness: the playback and quality screen in the states the reference
// renders, default, data saver on and subtitles off.
//   flutter test tool/capture/playback_quality_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/playback_quality_reference.dart';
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
        loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
      }
    }
    await loader.load();
  }
}

Future<void> _capture(
  WidgetTester tester,
  Size size,
  String out, {
  String? tap,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferencePlaybackQualityScreen(),
      ),
    ),
  );
  await tester.pump();
  if (tap != null) {
    await tester.tap(find.text(tap));
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 700));
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture the default state at 402x874', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/pq-default-flutter.png');
  });
  testWidgets('capture the default state full height', (t) async {
    await _capture(t, const Size(402, 1400), '/downloads/pq-default-full.png');
  });
  testWidgets('capture data saver at 402x874', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/pq-datasaver-flutter.png',
        tap: 'وضع توفير البيانات');
  });
  testWidgets('capture data saver full height', (t) async {
    await _capture(t, const Size(402, 1400), '/downloads/pq-datasaver-full.png',
        tap: 'وضع توفير البيانات');
  });
  testWidgets('capture subtitles off at 402x874', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/pq-nosubs-flutter.png',
        tap: 'إظهار الترجمة');
  });
  testWidgets('capture subtitles off full height', (t) async {
    await _capture(t, const Size(402, 1400), '/downloads/pq-nosubs-full.png',
        tap: 'إظهار الترجمة');
  });
}
