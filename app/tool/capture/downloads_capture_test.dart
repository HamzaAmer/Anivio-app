// Capture harness: the downloads screen, its states, at the authoritative
// viewport (402x874).
//   flutter test tool/capture/downloads_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/downloads_reference.dart';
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

const _posters = [
  'assets/discover/jjk.jpg',
  'assets/discover/onepiece.jpg',
  'assets/discover/frieren.jpg',
  'assets/discover/demon.jpg',
  'assets/discover/solo.jpg',
];

Future<GlobalKey> _mount(WidgetTester tester,
    {Size size = const Size(402, 874)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceDownloadsScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.runAsync(() async {
    for (final p in _posters) {
      try {
        await precacheImage(AssetImage(p), tester.element(find.byType(MaterialApp)));
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });
  return key;
}

Future<void> _shoot(WidgetTester tester, GlobalKey key, String out) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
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

  testWidgets('capture the screen', (t) async {
    final key = await _mount(t);
    await _shoot(t, key, '/downloads/dl-main-flutter-402.png');
  });

  testWidgets('capture the screen full height', (t) async {
    final key = await _mount(t, size: const Size(402, 1600));
    await _shoot(t, key, '/downloads/dl-main-flutter-full.png');
  });

  testWidgets('capture the quality sheet', (t) async {
    final key = await _mount(t, size: const Size(402, 2200));
    await t.pump(const Duration(milliseconds: 300));
    await t.ensureVisible(find.text('جودة التنزيل الافتراضية').first);
    await t.pump();
    await t.tap(find.text('جودة التنزيل الافتراضية').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await _shoot(t, key, '/downloads/dl-quality-flutter-402.png');
  });

  testWidgets('capture the confirm sheet', (t) async {
    final key = await _mount(t, size: const Size(402, 2200));
    await t.pump(const Duration(milliseconds: 300));
    await t.ensureVisible(find.text('حذف الكل'));
    await t.pump();
    await t.tap(find.text('حذف الكل'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await _shoot(t, key, '/downloads/dl-confirm-flutter-402.png');
  });

  testWidgets('capture a paused download and a folded group', (t) async {
    final key = await _mount(t, size: const Size(402, 1600));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'AnivioIcon' && (w as dynamic).name == 'pause').first);
    await t.pump();
    await t.tap(find.textContaining('حلقات').first);
    await t.pump(const Duration(milliseconds: 400));
    await _shoot(t, key, '/downloads/dl-paused-flutter-full.png');
  });
}
