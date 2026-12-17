// Capture harness: the rebuilt reader screen.
//   flutter test tool/capture/reader_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/screens/reader_reference.dart';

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
  'assets/reader/page1.jpg',
  'assets/reader/page2.jpg',
];

Finder _icon(String name) => find.byWidgetPredicate((w) => w is AnivioIcon && w.name == name);

Future<void> _shot(WidgetTester tester, String path,
    {List<String> taps = const [], List<String> textTaps = const [], Offset? doubleTapAt, Offset? scrimTap}) async {
  tester.view.physicalSize = const Size(402, 874);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(RepaintBoundary(
    key: key,
    child: const MaterialApp(debugShowCheckedModeBanner: false, home: ReferenceReaderScreen()),
  ));
  await tester.pump();
  await tester.runAsync(() async {
    for (final a in _assets) {
      await precacheImage(AssetImage(a), tester.element(find.byType(ReferenceReaderScreen)));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await Future<void>.delayed(const Duration(milliseconds: 200));
  });
  await tester.pump();
  final dismiss = find.text('فهمت، يالله نقرأ');
  if (dismiss.evaluate().isNotEmpty) {
    await tester.tap(dismiss.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
  for (final t in taps) {
    await tester.tap(_icon(t).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }
  for (final label in textTaps) {
    await tester.tap(find.text(label).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  if (scrimTap != null) {
    await tester.tapAt(scrimTap);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  if (doubleTapAt != null) {
    await tester.tapAt(doubleTapAt);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(doubleTapAt);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  // The chapter rows reveal on their own after they mount, so let that land
  // before the still is taken.
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pump(const Duration(milliseconds: 200));
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(_loadFonts);
  testWidgets('settings sheet', (t) async {
    await _shot(t, '/downloads/reader-settings.png', taps: const ['sliders-horizontal']);
  });
  testWidgets('chapters sheet', (t) async {
    await _shot(t, '/downloads/reader-chapters.png', taps: const ['list']);
  });
  testWidgets('bookmarks sheet', (t) async {
    await _shot(t, '/downloads/reader-bookmarks.png', taps: const ['book-open']);
  });
}
