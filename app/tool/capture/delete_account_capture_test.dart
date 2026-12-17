// Capture harness: the delete-account flow, every state, at the authoritative
// viewport (402x874) and at full height so the whole screen is in one frame.
//   flutter test tool/capture/delete_account_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/delete_account_reference.dart';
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
  DeleteAccountState state,
  Size size,
  String out, {
  bool typed = false,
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
        home: ReferenceDeleteAccountScreen(initialState: state),
      ),
    ),
  );
  await tester.pump();
  if (typed) {
    await tester.enterText(find.byType(TextField).at(0), 'حذف');
    await tester.pump();
    await tester.enterText(find.byType(TextField).at(1), 'hunter2hunter2');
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

  const states = <DeleteAccountState, String>{
    DeleteAccountState.warning: 'warn',
    DeleteAccountState.confirm: 'confirm',
    DeleteAccountState.error: 'error',
    DeleteAccountState.done: 'done',
    DeleteAccountState.login: 'login',
  };

  for (final e in states.entries) {
    testWidgets('capture ${e.value} at 402x874', (t) async {
      await _capture(t, e.key, const Size(402, 874), '/downloads/del-${e.value}-flutter.png');
    });
    testWidgets('capture ${e.value} full height', (t) async {
      await _capture(t, e.key, const Size(402, 1600), '/downloads/del-${e.value}-full.png');
    });
  }

  testWidgets('capture confirm with both fields filled', (t) async {
    await _capture(t, DeleteAccountState.confirm, const Size(402, 874),
        '/downloads/del-confirm-typed-flutter.png', typed: true);
  });
  testWidgets('capture confirm filled, full height', (t) async {
    await _capture(t, DeleteAccountState.confirm, const Size(402, 1600),
        '/downloads/del-confirm-typed-full.png', typed: true);
  });
}
