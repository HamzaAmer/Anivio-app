// Capture harness: the downloads settings screen, both of the reference's
// screens and the manager's empty state.
//   flutter test tool/capture/downloads_settings_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/downloads_settings_reference.dart';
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
  DownloadsSettingsScreen screen,
  Size size,
  String out, {
  bool empty = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceDownloadsSettingsScreen(initialScreen: screen),
      ),
    ),
  );
  await tester.pump();
  if (empty) {
    if (screen == DownloadsSettingsScreen.settings) {
      await tester.tap(find.text('مدير التنزيلات'));
      await tester.pump();
    }
    for (var i = 0; i < 4; i++) {
      await tester.tap(find.byType(GestureDetector).last);
      await tester.pump();
    }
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

  testWidgets('capture the settings at 402x874', (t) async {
    await _capture(t, DownloadsSettingsScreen.settings, const Size(402, 874),
        '/downloads/dlset-settings-flutter.png');
  });
  testWidgets('capture the settings full height', (t) async {
    await _capture(t, DownloadsSettingsScreen.settings, const Size(402, 1400),
        '/downloads/dlset-settings-full.png');
  });
  testWidgets('capture the manager at 402x874', (t) async {
    await _capture(t, DownloadsSettingsScreen.manager, const Size(402, 874),
        '/downloads/dlset-manager-flutter.png');
  });
  testWidgets('capture the manager full height', (t) async {
    await _capture(t, DownloadsSettingsScreen.manager, const Size(402, 1400),
        '/downloads/dlset-manager-full.png');
  });
  testWidgets('capture the empty manager at 402x874', (t) async {
    await _capture(t, DownloadsSettingsScreen.manager, const Size(402, 874),
        '/downloads/dlset-empty-flutter.png', empty: true);
  });
  testWidgets('capture the empty manager full height', (t) async {
    await _capture(t, DownloadsSettingsScreen.manager, const Size(402, 1400),
        '/downloads/dlset-empty-full.png', empty: true);
  });
}
