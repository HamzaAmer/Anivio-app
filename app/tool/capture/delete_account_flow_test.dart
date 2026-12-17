// The delete flow's own behaviour: the double confirmation, the failure and the
// success, the way out and the screen it ends on.
//   flutter test tool/capture/delete_account_flow_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/delete_account_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

Future<void> _fonts() async {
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

/// A surface tall enough for the whole warning screen, so the buttons at its
/// foot are hit-testable without scrolling.
Future<void> _pump(WidgetTester t, Widget app) async {
  t.view.physicalSize = const Size(402, 1400);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(app);
  await t.pump();
}

Widget _app({
  DeleteAccountState state = DeleteAccountState.warning,
  VoidCallback? onBack,
  Future<void> Function(String)? onDelete,
  void Function(String, String)? onSignedIn,
}) =>
    MaterialApp(
      home: ReferenceDeleteAccountScreen(
        initialState: state,
        onBack: onBack,
        onDelete: onDelete,
        onSignedIn: onSignedIn,
      ),
    );

void main() {
  setUpAll(_fonts);

  testWidgets('the warning leads to the confirmation', (t) async {
    await _pump(t, _app());
    expect(find.text('حذف حسابك نهائياً؟'), findsOneWidget);
    await t.tap(find.text('متابعة الحذف'));
    await t.pump();
    expect(find.text('تأكيد الحذف'), findsOneWidget);
  });

  testWidgets('the word must match and the password must be filled', (t) async {
    await _pump(t, _app(state: DeleteAccountState.confirm));
    expect(find.text('لازم تطابق الكلمة بالظبط.'), findsOneWidget);

    await t.enterText(find.byType(TextField).at(0), 'حذف ');
    await t.pump();
    expect(find.text('تمام، الكلمة صحيحة.'), findsOneWidget);

    await t.enterText(find.byType(TextField).at(0), 'حذفف');
    await t.pump();
    expect(find.text('الكلمة مش مطابقة — اكتب «حذف» بالظبط.'), findsOneWidget);

    // Both fields filled: the request is allowed to leave.
    await t.enterText(find.byType(TextField).at(0), 'حذف');
    await t.enterText(find.byType(TextField).at(1), 'hunter2');
    await t.pump();
    await t.tap(find.text('حذف حسابي نهائياً'));
    await t.pump();
    // No endpoint is wired here, so the flow reports the failure.
    expect(find.text('ما تمّش الحذف'), findsOneWidget);
  });

  testWidgets('a refused request leaves the account alone', (t) async {
    var calls = 0;
    await _pump(t, _app(
      state: DeleteAccountState.confirm,
      onDelete: (pw) async {
        calls++;
        throw StateError('offline');
      },
    ));
    await t.enterText(find.byType(TextField).at(0), 'حذف');
    await t.enterText(find.byType(TextField).at(1), 'hunter2');
    await t.pump();
    await t.tap(find.text('حذف حسابي نهائياً'));
    await t.pumpAndSettle();
    expect(calls, 1);
    expect(find.text('ما تمّش الحذف'), findsOneWidget);
    expect(find.textContaining('حسابك ما انحذفش', findRichText: true), findsOneWidget);
  });

  testWidgets('a successful request shows the deadline and the sign-in screen',
      (t) async {
    var deleted = 0;
    var signed = '';
    await _pump(t, MaterialApp(
      home: ReferenceDeleteAccountScreen(
        initialState: DeleteAccountState.confirm,
        onDelete: (pw) async => deleted++,
        onSignedIn: (mail, pw) => signed = '$mail/$pw',
      ),
    ));
    await t.enterText(find.byType(TextField).at(0), 'حذف');
    await t.enterText(find.byType(TextField).at(1), 'hunter2');
    await t.pump();
    await t.tap(find.text('حذف حسابي نهائياً'));
    await t.pumpAndSettle();
    expect(deleted, 1);
    expect(find.text('تم حذف حسابك'), findsOneWidget);
    final deadline = DateTime.now().add(const Duration(days: 30));
    expect(find.textContaining('${deadline.day} '), findsOneWidget);

    await t.tap(find.text('الرجوع لتسجيل الدخول'));
    await t.pump();
    expect(find.text('أهلاً بيك في Anivio'), findsOneWidget);
    await t.enterText(find.byType(TextField).at(0), 'hamza@example.com');
    await t.enterText(find.byType(TextField).at(1), 'hunter2');
    await t.tap(find.text('تسجيل الدخول'));
    await t.pump();
    expect(signed, 'hamza@example.com/hunter2');
  });

  testWidgets('the password can be revealed', (t) async {
    await _pump(t, _app(state: DeleteAccountState.confirm));
    await t.enterText(find.byType(TextField).at(1), 'hunter2');
    await t.pump();
    TextField field() => t.widget<TextField>(find.byType(TextField).at(1));
    expect(field().obscureText, isTrue);
    // The screen's second gesture detector is the password field's eye.
    await t.tap(find.byType(GestureDetector).at(1));
    await t.pump();
    expect(field().obscureText, isFalse);
  });

  testWidgets('every way out calls back', (t) async {
    var backs = 0;
    await _pump(t, _app(onBack: () => backs++));
    await t.tap(find.text('إلغاء — الاحتفاظ بحسابي'));
    expect(backs, 1);
  });

  testWidgets('the error screen returns to the confirmation', (t) async {
    await _pump(t, _app(state: DeleteAccountState.error));
    expect(find.text('ما تمّش الحذف'), findsOneWidget);
    await t.tap(find.text('رجوع للتأكيد'));
    await t.pump();
    expect(find.text('تأكيد الحذف'), findsOneWidget);
  });

  testWidgets('the approved bar carries its five tabs', (t) async {
    await _pump(t, _app());
    for (final label in ['الرئيسية', 'الموسم', 'المجتمع', 'مكتبتي', 'المزيد']) {
      expect(find.text(label), findsOneWidget);
    }
  });
}
