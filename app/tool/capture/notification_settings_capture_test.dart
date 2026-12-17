// Capture harness: the notification settings screen in the states the
// reference shows, default, master off, do-not-disturb on and the time sheet.
//   flutter test tool/capture/notification_settings_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/notification_settings_reference.dart';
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
        home: ReferenceNotificationSettingsScreen(),
      ),
    ),
  );
  await tester.pump();
  for (final t in taps) {
    await tester.tap(find.text(t));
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
    await _capture(t, const Size(402, 874), '/downloads/ns-default-flutter.png');
  });
  testWidgets('capture the default state full height', (t) async {
    await _capture(t, const Size(402, 1000), '/downloads/ns-default-full.png');
  });
  testWidgets('capture the master off state', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/ns-masteroff-flutter.png',
        taps: ['الإشعارات']);
  });
  testWidgets('capture do not disturb on', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/ns-dndon-flutter.png',
        taps: ['تفعيل عدم الإزعاج']);
  });
  testWidgets('capture the start time sheet', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/ns-sheet-flutter.png',
        taps: ['تفعيل عدم الإزعاج', 'يبدأ']);
  });
  testWidgets('capture the start time sheet full height', (t) async {
    await _capture(t, const Size(402, 1000), '/downloads/ns-sheet-full.png',
        taps: ['تفعيل عدم الإزعاج', 'يبدأ']);
  });
}
