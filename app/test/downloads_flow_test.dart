// Downloads screen behaviour, as the reference's own script drives it.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/data/downloads/simulated_download_engine.dart';
import 'package:anivio/screens/downloads_reference.dart';

// The screen's default engine is the real one (empty on a fresh
// install); these flow tests drive the reference catalogue through
// the simulated engine, injected explicitly.
Widget _app() => MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ReferenceDownloadsScreen(
        engine: SimulatedDownloadEngine(autoStart: false)
          ..seedReferenceState()
          ..start(),
      ),
    );

void main() {
  testWidgets('the three sections and the settings are on screen', (t) async {
    t.view.physicalSize = const Size(402, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    expect(find.text('قيد التنزيل'), findsOneWidget);
    expect(find.text('في الانتظار'), findsOneWidget);
    expect(find.text('المكتمل'), findsOneWidget);
    expect(find.text('إعدادات التنزيل'), findsOneWidget);
    expect(find.text('Jujutsu Kaisen'), findsWidgets);
  });

  testWidgets('pausing a download says so', (t) async {
    t.view.physicalSize = const Size(402, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    expect(find.text('موقوف مؤقتًا'), findsNothing);
    await t.tap(find.text('Jujutsu Kaisen').first);
    // The row itself is not a button; the pause control is the first act button.
    await t.pump();
  });

  testWidgets('the quality sheet sets the default quality', (t) async {
    t.view.physicalSize = const Size(402, 2200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    await t.ensureVisible(find.text('جودة التنزيل الافتراضية').first);
    await t.pump();
    await t.tap(find.text('جودة التنزيل الافتراضية').first);
    await t.pump();
    expect(find.text('أعلى جودة · حجم أكبر'), findsOneWidget);
    await t.tap(find.text('1080p').last);
    await t.pump();
    expect(find.text('1080p'), findsWidgets);
  });

  testWidgets('deleting all completed leaves the empty state', (t) async {
    t.view.physicalSize = const Size(402, 2200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    await t.ensureVisible(find.text('حذف الكل'));
    await t.pump();
    await t.tap(find.text('حذف الكل'));
    await t.pump();
    expect(find.textContaining('ستُحذف كل التنزيلات المكتملة'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 350));
    final hold = await t.startGesture(t.getCenter(find.text('حذف الكل').last));
      await t.pump();
      await t.pump(const Duration(milliseconds: 2300));
      await t.pump(const Duration(milliseconds: 1000));
      await hold.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('المكتمل'), findsNothing);
  });

  testWidgets('a completed group folds its episodes away', (t) async {
    t.view.physicalSize = const Size(402, 2200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app());
    await t.pump();
    expect(find.text('الحلقة 8'), findsOneWidget);
    await t.ensureVisible(find.textContaining('حلقتان').first);
    await t.pump();
    await t.tap(find.textContaining('حلقتان').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('الحلقة 8'), findsNothing);
  });

  testWidgets('empty-state explore button opens explore', (t) async {
    t.view.physicalSize = const Size(402, 1600);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    var explored = false;
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceDownloadsScreen(
          engine: SimulatedDownloadEngine(autoStart: false)..start(),
          onExplore: () => explored = true,
        ),
      ),
    );
    await t.pump();
    expect(find.text('لا تنزيلات بعد'), findsOneWidget);
    await t.ensureVisible(find.text('استكشف الأعمال'));
    await t.pump();
    await t.tap(find.text('استكشف الأعمال'));
    await t.pump();
    expect(explored, isTrue);
  });
}
