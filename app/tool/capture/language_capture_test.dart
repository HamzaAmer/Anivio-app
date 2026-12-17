// Capture harness: the language screen in the states the reference shows,
// Arabic, English, the subtitle order swapped, the content language switched,
// and the toast that confirms a change.
//   flutter test tool/capture/language_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/language_reference.dart';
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
  List<String> taps = const [],
  int settleMs = 0,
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
        home: ReferenceLanguageScreen(),
      ),
    ),
  );
  await tester.pump();
  for (final t in taps) {
    // A leading '~' takes the last match instead of the first.
    final last = t.startsWith('~');
    final label = last ? t.substring(1) : t;
    await tester.tap(last ? find.text(label).last : find.text(label).first);
    await tester.pump();
  }
  if (settleMs > 0) {
    await tester.pump(Duration(milliseconds: settleMs));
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

  testWidgets('capture the Arabic state at 402x874', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/lg-ar-flutter.png');
  });
  testWidgets('capture the Arabic state full height', (t) async {
    await _capture(t, const Size(402, 1000), '/downloads/lg-ar-full.png');
  });
  testWidgets('capture the English state', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/lg-en-flutter.png',
        taps: ['English'], settleMs: 2600);
  });
  testWidgets('capture the English state full height', (t) async {
    await _capture(t, const Size(402, 1000), '/downloads/lg-en-full.png',
        taps: ['English'], settleMs: 2600);
  });
  testWidgets('capture the swapped subtitle order', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/lg-subswap-flutter.png',
        taps: ['English', '~Make first'], settleMs: 2600);
  });
  testWidgets('capture the content language switched', (t) async {
    // The content menu sits below one screen, so this state is captured at
    // full height with the whole page in view.
    await _capture(t, const Size(402, 1000), '/downloads/lg-contenten-full.png',
        taps: ['English', 'Chapters translated into English'], settleMs: 2600);
  });
  testWidgets('capture the toast', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/lg-toast-flutter.png',
        taps: ['English', '~Make first']);
  });
}
