// Capture harness: the first-run steps at the authoritative viewport (402x874).
//   flutter test tool/capture/first_run_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/first_run_reference.dart';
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
  'assets/discover/solo.jpg',
  'assets/discover/jjk.jpg',
  'assets/discover/onepiece.jpg',
  'assets/discover/frieren.jpg',
  'assets/discover/demon.jpg',
  'assets/discover/aot.jpg',
  'assets/discover/chainsaw.jpg',
  'assets/discover/spy.jpg',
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
        home: ReferenceFirstRunScreen(),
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
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });
  return key;
}

Future<void> _shoot(WidgetTester tester, GlobalKey key, String out) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _tap(WidgetTester t, String label) async {
  await t.tap(find.text(label).last);
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture the welcome step', (t) async {
    final key = await _mount(t);
    await _shoot(t, key, '/downloads/fr-welcome-flutter-402.png');
  });

  testWidgets('capture a feature slide', (t) async {
    final key = await _mount(t);
    await _tap(t, 'ابدأ');
    await _shoot(t, key, '/downloads/fr-slides-flutter-402.png');
  });

  testWidgets('capture the language step', (t) async {
    final key = await _mount(t);
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    await _shoot(t, key, '/downloads/fr-language-flutter-402.png');
  });

  testWidgets('capture the genres step', (t) async {
    final key = await _mount(t);
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    await _tap(t, 'متابعة');
    await _tap(t, 'أكشن');
    await _shoot(t, key, '/downloads/fr-genres-flutter-402.png');
  });

  testWidgets('capture the notifications step and its alert', (t) async {
    final key = await _mount(t);
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    await _tap(t, 'متابعة');
    await _tap(t, 'أكشن');
    await _tap(t, 'متابعة');
    await _shoot(t, key, '/downloads/fr-notif-flutter-402.png');
    await _tap(t, 'تفعيل الإشعارات');
    await _shoot(t, key, '/downloads/fr-alert-flutter-402.png');
  });

  testWidgets('capture the done step', (t) async {
    final key = await _mount(t);
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    await _tap(t, 'متابعة');
    await _tap(t, 'أكشن');
    await _tap(t, 'متابعة');
    await _tap(t, 'ليس الآن');
    await _shoot(t, key, '/downloads/fr-done-flutter-402.png');
  });
}
