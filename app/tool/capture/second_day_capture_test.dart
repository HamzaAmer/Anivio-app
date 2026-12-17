// Capture harness: the second-day stages at the authoritative viewport.
//   flutter test tool/capture/second_day_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/second_day_reference.dart';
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

const _images = [
  'assets/avatar/a16.png',
  'assets/avatar/a19.png',
  'assets/avatar/a20.png',
  'assets/reader/page1.jpg',
  'assets/reader/page2.jpg',
  'assets/discover/chainsaw.jpg',
  'assets/discover/spy.jpg',
  'assets/player/frame.jpg',
  'assets/icons/login_icon_reference.jpg',
];

Future<GlobalKey> _mount(WidgetTester tester) async {
  tester.view.physicalSize = const Size(402, 874);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceSecondDayScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.runAsync(() async {
    for (final p in _images) {
      try {
        await precacheImage(AssetImage(p), tester.element(find.byType(MaterialApp)));
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  return key;
}

Future<void> _shoot(WidgetTester tester, GlobalKey key, String out) async {
  await tester.pump();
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

  testWidgets('capture the phone stage', (t) async {
    final key = await _mount(t);
    await _shoot(t, key, '/downloads/sd-phone-402.png');
  });

  testWidgets('capture the splash stage', (t) async {
    final key = await _mount(t);
    await t.tap(find.byType(GestureDetector).first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 520));
    await t.pump(const Duration(milliseconds: 400));
    await _shoot(t, key, '/downloads/sd-splash-402.png');
  });

  testWidgets('capture the home stage', (t) async {
    final key = await _mount(t);
    await t.tap(find.byType(GestureDetector).first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1000));
    await t.pump(const Duration(milliseconds: 900));
    await _shoot(t, key, '/downloads/sd-home-402.png');
  });
}
