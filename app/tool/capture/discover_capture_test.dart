// Capture harness: the rebuilt discover screen at the authoritative viewport.
//   flutter test tool/capture/discover_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/discover_reference.dart';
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
  testWidgets('capture the rebuilt discover screen at 402x874', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: const MaterialApp(debugShowCheckedModeBanner: false, home: ReferenceDiscoverScreen()),
    ));
    await tester.pump();
    await tester.runAsync(() async {
      for (final a in [
        'assets/discover/jjk.jpg',
        'assets/discover/solo.jpg',
        'assets/discover/onepiece.jpg',
        'assets/discover/demon.jpg',
        'assets/discover/aot.jpg',
        'assets/discover/chainsaw.jpg',
        'assets/discover/spy.jpg',
        'assets/discover/frieren.jpg',
      ]) {
        await precacheImage(AssetImage(a), tester.element(find.byType(ReferenceDiscoverScreen)));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final imgs = find.byType(Image);
    for (final e in imgs.evaluate()) {
      debugPrint('image size: ' + tester.getSize(find.byWidget(e.widget)).toString());
    }
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('/downloads/discover-flutter-402.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  });

  testWidgets('capture the whole discover page at 402x1500', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(402, 1500);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(
      key: key,
      child: const MaterialApp(debugShowCheckedModeBanner: false, home: ReferenceDiscoverScreen()),
    ));
    await tester.pump();
    await tester.runAsync(() async {
      for (final a in [
        'assets/discover/jjk.jpg',
        'assets/discover/solo.jpg',
        'assets/discover/onepiece.jpg',
        'assets/discover/demon.jpg',
        'assets/discover/aot.jpg',
        'assets/discover/chainsaw.jpg',
        'assets/discover/spy.jpg',
        'assets/discover/frieren.jpg',
      ]) {
        await precacheImage(AssetImage(a), tester.element(find.byType(ReferenceDiscoverScreen)));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('/downloads/discover-flutter-full.png').writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  });
}
