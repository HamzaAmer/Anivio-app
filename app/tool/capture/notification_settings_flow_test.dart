// Behaviour harness: the notification settings screen's own switches, the
// dimming they drive, and the time sheet the do-not-disturb rows open.
//   flutter test tool/capture/notification_settings_flow_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/notification_settings_reference.dart';

Future<void> _pump(WidgetTester t) async {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ReferenceNotificationSettingsScreen(),
    ),
  );
  await t.pump();
}

/// Everything the screen dims: the two time rows while do not disturb is off,
/// plus the two panels while the master switch is off.
Finder _dimmed() => find.byWidgetPredicate(
      (w) => w is Opacity && (w.opacity - 0.42).abs() < 0.02,
    );

void main() {
  testWidgets('the screen opens with the master switch on and both panels lit',
      (t) async {
    await _pump(t);
    expect(find.text('إعدادات الإشعارات'), findsOneWidget);
    expect(find.text('تحكّم في التنبيهات اللي توصلك'), findsOneWidget);
    // Six per-type switches, the master and the do-not-disturb one.
    expect(find.byType(AnimatedPositionedDirectional), findsNWidgets(8));
    // The two time rows, shut because do not disturb is off.
    expect(_dimmed(), findsNWidgets(2));
  });

  testWidgets('the master row switches the two panels down and back', (t) async {
    await _pump(t);
    await t.tap(find.text('الإشعارات'));
    await t.pumpAndSettle();
    // The types card and the do-not-disturb section, plus the two time rows.
    expect(_dimmed(), findsNWidgets(4));
    await t.tap(find.text('الإشعارات'));
    await t.pumpAndSettle();
    expect(_dimmed(), findsNWidgets(2));
  });

  testWidgets('a per-type switch moves on its own', (t) async {
    await _pump(t);
    await t.tap(find.text('اكتمال التنزيل'));
    await t.pumpAndSettle();
    // The master is untouched, so only the two time rows stay dimmed.
    expect(_dimmed(), findsNWidgets(2));
  });

  testWidgets('do not disturb starts off with its times shut', (t) async {
    await _pump(t);
    await t.tap(find.text('يبدأ'));
    await t.pumpAndSettle();
    // Nothing opens while the section is off.
    expect(find.text('وقت بداية عدم الإزعاج'), findsNothing);
  });

  testWidgets('do not disturb opens the start sheet with its own copy',
      (t) async {
    await _pump(t);
    await t.tap(find.text('تفعيل عدم الإزعاج'));
    await t.pumpAndSettle();
    await t.tap(find.text('يبدأ'));
    await t.pumpAndSettle();
    expect(find.text('وقت بداية عدم الإزعاج'), findsOneWidget);
    expect(find.text('من هذا الوقت تتوقف التنبيهات حتى وقت النهاية.'), findsOneWidget);
    expect(find.text('11:00 PM'), findsOneWidget);
    expect(find.text('حفظ'), findsOneWidget);
    expect(find.text('إلغاء'), findsOneWidget);
  });

  testWidgets('the end row opens the end sheet', (t) async {
    await _pump(t);
    await t.tap(find.text('تفعيل عدم الإزعاج'));
    await t.pumpAndSettle();
    await t.tap(find.text('ينتهي'));
    await t.pumpAndSettle();
    expect(find.text('وقت نهاية عدم الإزعاج'), findsOneWidget);
    expect(find.text('من هذا الوقت ترجع التنبيهات تشتغل من جديد.'), findsOneWidget);
    expect(find.text('7:00 AM'), findsOneWidget);
  });

  testWidgets('cancel closes the sheet and leaves the times alone', (t) async {
    await _pump(t);
    await t.tap(find.text('تفعيل عدم الإزعاج'));
    await t.pumpAndSettle();
    await t.tap(find.text('يبدأ'));
    await t.pumpAndSettle();
    await t.tap(find.text('إلغاء'));
    await t.pumpAndSettle();
    expect(find.text('وقت بداية عدم الإزعاج'), findsNothing);
    expect(find.text('11:00 م'), findsOneWidget);
  });

  testWidgets('save closes the sheet', (t) async {
    await _pump(t);
    await t.tap(find.text('تفعيل عدم الإزعاج'));
    await t.pumpAndSettle();
    await t.tap(find.text('ينتهي'));
    await t.pumpAndSettle();
    await t.tap(find.text('حفظ'));
    await t.pumpAndSettle();
    expect(find.text('وقت نهاية عدم الإزعاج'), findsNothing);
    expect(find.text('7:00 ص'), findsOneWidget);
  });

  testWidgets('the bar keeps the flow tab on «المزيد»', (t) async {
    await _pump(t);
    expect(find.text('الرئيسية'), findsOneWidget);
    expect(find.text('الموسم'), findsOneWidget);
    expect(find.text('المجتمع'), findsOneWidget);
    expect(find.text('مكتبتي'), findsOneWidget);
    expect(find.text('المزيد'), findsOneWidget);
  });
}
