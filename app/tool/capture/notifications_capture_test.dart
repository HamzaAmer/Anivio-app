// Capture harness: the notifications screen, its states, at the authoritative
// viewport (402x874).
//   flutter test tool/capture/notifications_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/notifications_reference.dart';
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
        home: ReferenceNotificationsScreen(),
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
  await tester.pump(const Duration(milliseconds: 400));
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

  testWidgets('capture the list', (t) async {
    final key = await _mount(t);
    await _shoot(t, key, '/downloads/nt-main-flutter-402.png');
  });

  testWidgets('capture the list full height', (t) async {
    final key = await _mount(t, size: const Size(402, 2000));
    await _shoot(t, key, '/downloads/nt-main-flutter-full.png');
  });

  testWidgets('capture the detail sheet', (t) async {
    final key = await _mount(t);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.textContaining('حلقة جديدة من').first);
    await t.pump();
    await _shoot(t, key, '/downloads/nt-sheet-flutter-402.png');
  });

  testWidgets('capture an empty filter', (t) async {
    final key = await _mount(t);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('النظام'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('النظام'));
    await t.pump(const Duration(milliseconds: 300));
    await _shoot(t, key, '/downloads/nt-filter-flutter-402.png');
  });
}
