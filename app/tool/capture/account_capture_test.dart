// Capture harness: the account settings screen in the states the reference
// shows, the screen itself, its five sheets, and the two end states.
//   flutter test tool/capture/account_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/account_settings_reference.dart';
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
  String out, {
  Future<void> Function(WidgetTester tester)? after,
}) async {
  tester.view.physicalSize = const Size(402, 874);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceAccountSettingsScreen(),
      ),
    ),
  );
  await tester.pump();
  if (after != null) {
    await after(tester);
    await tester.pump();
  }
  // The avatar is a real asset: let its decode finish before the grab.
  await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)));
  await tester.pump(const Duration(milliseconds: 700));
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _tap(WidgetTester t, String text, {bool last = false}) async {
  await t.tap(last ? find.text(text).last : find.text(text).first);
  await t.pump();
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture the account settings screen', (t) async {
    await _capture(t, '/downloads/acc-main-flutter.png');
  });
  testWidgets('capture the email sheet', (t) async {
    await _capture(t, '/downloads/acc-email-flutter.png',
        after: (t) => _tap(t, 'تغيير البريد'));
  });
  testWidgets('capture the password sheet', (t) async {
    await _capture(t, '/downloads/acc-password-flutter.png',
        after: (t) => _tap(t, 'تغيير كلمة السر'));
  });
  testWidgets('capture the username sheet', (t) async {
    await _capture(t, '/downloads/acc-username-flutter.png',
        after: (t) => _tap(t, 'اسم المستخدم'));
  });
  testWidgets('capture the sync sheet', (t) async {
    await _capture(t, '/downloads/acc-sync-flutter.png',
        after: (t) => _tap(t, 'الحسابات والمزامنة'));
  });
  testWidgets('capture the logout sheet', (t) async {
    await _capture(t, '/downloads/acc-logout-flutter.png',
        after: (t) => _tap(t, 'تسجيل الخروج'));
  });
  testWidgets('capture the delete sheet', (t) async {
    await _capture(t, '/downloads/acc-delete-flutter.png',
        after: (t) => _tap(t, 'حذف الحساب'));
  });
  testWidgets('capture the logged-out state', (t) async {
    await _capture(t, '/downloads/acc-loggedout-flutter.png', after: (t) async {
      await _tap(t, 'تسجيل الخروج');
      await _tap(t, 'تسجيل الخروج', last: true);
    });
  });
  testWidgets('capture the deleted state', (t) async {
    await _capture(t, '/downloads/acc-deleted-flutter.png', after: (t) async {
      await _tap(t, 'حذف الحساب');
      await t.enterText(find.byType(TextField).first, 'حذف');
      await t.pump();
      await _tap(t, 'حذف حسابي نهائياً');
    });
  });
}
