// Capture harness: the email-confirmation screen, all six states, at the
// authoritative viewport.
//   flutter test tool/capture/email_confirm_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/email_confirm_reference.dart';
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
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}

Future<void> _capture(
  WidgetTester tester,
  EmailConfirmState state,
  Size size,
  String out,
) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceEmailConfirmScreen(initialState: state),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pump(const Duration(milliseconds: 500));
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(_loadFonts);

  const states = <EmailConfirmState, String>{
    EmailConfirmState.sent: 'sent',
    EmailConfirmState.pending: 'pending',
    EmailConfirmState.change: 'change',
    EmailConfirmState.success: 'success',
    EmailConfirmState.expired: 'expired',
    EmailConfirmState.offline: 'offline',
  };

  for (final entry in states.entries) {
    testWidgets('capture ${entry.value} at 402x874', (t) async {
      await _capture(
        t,
        entry.key,
        const Size(402, 874),
        '/downloads/email-${entry.value}-flutter-402.png',
      );
    });
    testWidgets('capture ${entry.value} full height', (t) async {
      await _capture(
        t,
        entry.key,
        const Size(402, 1400),
        '/downloads/email-${entry.value}-flutter-full.png',
      );
    });
  }
}
