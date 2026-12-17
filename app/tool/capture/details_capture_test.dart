// Capture harness: the rebuilt details screen.
//   flutter test tool/capture/details_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/details_reference.dart';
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

const _assets = [
  'assets/details/hero.jpg',
  'assets/details/poster.jpg',
  'assets/details/tanjirou.jpg',
  'assets/details/nezuko.jpg',
  'assets/details/zenitsu.jpg',
  'assets/details/inosuke.jpg',
  'assets/details/tengen.jpg',
  'assets/details/daki.jpg',
  'assets/details/gyuutarou.jpg',
  'assets/details/hinatsuru.jpg',
  'assets/details/rengoku.jpg',
  'assets/details/giyuu.jpg',
  'assets/details/shinobu.jpg',
  'assets/details/muichirou.jpg',
  'assets/details/mitsuri.jpg',
  'assets/details/obanai.jpg',
  'assets/details/sanemi.jpg',
  'assets/details/gyoumei.jpg',
  'assets/discover/jjk.jpg',
  'assets/discover/aot.jpg',
  'assets/discover/chainsaw.jpg',
  'assets/discover/solo.jpg',
];

Future<void> _shoot(WidgetTester tester, Size size, String path) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(
    key: key,
    child: const MaterialApp(debugShowCheckedModeBanner: false, home: ReferenceDetailsScreen()),
  ));
  await tester.pump();
  await tester.runAsync(() async {
    for (final a in _assets) {
      await precacheImage(AssetImage(a), tester.element(find.byType(ReferenceDetailsScreen)));
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets('capture details at 402x874', (tester) async {
    await _loadFonts();
    await _shoot(tester, const Size(402, 874), '/downloads/details-flutter-402.png');
  });
  testWidgets('capture the whole details page', (tester) async {
    await _loadFonts();
    await _shoot(tester, const Size(402, 1500), '/downloads/details-flutter-full.png');
  });
}
