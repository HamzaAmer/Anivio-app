// First-run behaviour: the six steps and their gates.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/data/prefs.dart';
import 'package:anivio/screens/first_run_reference.dart';

Widget _app() => const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ReferenceFirstRunScreen(),
    );

Future<void> _tap(WidgetTester t, String label) async {
  await t.tap(find.text(label).last);
  await t.pump();
  await t.pump(const Duration(milliseconds: 450));
}

void main() {
  setUp(() {
    // Genres persist for real now; each walkthrough starts clean.
    Prefs.favoriteGenres = [];
  });

  testWidgets('welcome starts the steps', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    expect(find.text('ابدأ'), findsOneWidget);
    expect(find.text('الإعداد يأخذ أقل من دقيقة'), findsNothing);
    await _tap(t, 'ابدأ');
    expect(find.text('التالي'), findsOneWidget);
    expect(find.text('تخطي'), findsOneWidget);
  });

  testWidgets('skipping the slides reaches the language step', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    expect(find.text('اختر لغتك'), findsOneWidget);
    expect(find.text('English — قريباً'), findsOneWidget);
  });

  testWidgets('continue stays shut until a genre is picked', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    await _tap(t, 'متابعة');
    expect(find.text('لم تختر شيئًا بعد'), findsOneWidget);
    await _tap(t, 'أكشن');
    expect(find.text('اخترت نوعًا واحدًا'), findsOneWidget);
  });

  testWidgets('the notifications step asks the real OS, no fake alert',
      (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    await _tap(t, 'متابعة');
    await _tap(t, 'أكشن');
    await _tap(t, 'متابعة');
    expect(find.text('تفعيل الإشعارات'), findsOneWidget);
    // No hand-drawn system alert: tapping asks the OS (unavailable
    // in tests, so it reports honestly and moves on).
    await _tap(t, 'تفعيل الإشعارات');
    expect(find.text('سماح'), findsNothing);
    expect(find.text('عدم السماح'), findsNothing);
    await t.pump(const Duration(seconds: 5));
    expect(find.text('إعادة المعاينة من البداية'), findsNothing);
  });

  testWidgets('the summary carries the three choices', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    await _tap(t, 'ابدأ');
    await _tap(t, 'تخطي');
    await _tap(t, 'متابعة');
    await _tap(t, 'أكشن');
    await _tap(t, 'متابعة');
    await _tap(t, 'ليس الآن');
    expect(find.text('كل شيء جاهز'), findsOneWidget);
    expect(find.text('أكشن'), findsOneWidget);
    expect(find.text('متوقفة'), findsOneWidget);
    expect(find.text('ابدأ المشاهدة'), findsOneWidget);
  });
}
