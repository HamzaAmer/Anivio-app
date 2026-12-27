// Sheet enter/exit motion (Hamza video 2026-12-27: the library
// status sheet left in a weird way). The sheet must slide its full
// height in and out with the scrim fading exactly with it — never
// pop in part-visible, never fade in place, never vanish while the
// scrim lingers.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/models.dart';
import 'package:anivio/design/anivio_sheet.dart';
import 'package:anivio/screens/real_data_widgets.dart'
    show showPosterStatusSheet;

Widget _host({required VoidCallback onDismiss}) {
  return MaterialApp(
    home: Material(
      color: const Color(0xFF050505),
      child: Stack(
        children: [
          const Positioned.fill(child: ColoredBox(color: Color(0xFF111111))),
          Positioned.fill(
            child: AnivioSheetLayer(
              onDismiss: onDismiss,
              child: Container(
                key: const ValueKey('sheetBody'),
                height: 300,
                color: const Color(0xFF18181E),
                child: const Center(child: Text('ورقة')),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

double _sheetTop(WidgetTester t) =>
    t.getTopLeft(find.byKey(const ValueKey('sheetBody'))).dy;

double _scrimAlpha(WidgetTester t) {
  final boxes = t.widgetList<ColoredBox>(find.byType(ColoredBox));
  // The scrim is the full-screen dim above the page colour.
  final scrim = boxes.lastWhere((b) => b.color.a > 0 && b.color.a < 1);
  return scrim.color.a;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('layer sheet slides full height in, scrim with it', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host(onDismiss: () {}));
    // First frame: sheet starts below the bottom edge, scrim clear.
    expect(_sheetTop(t), greaterThan(874 - 60));
    await t.pump(const Duration(milliseconds: 120));
    final midTop = _sheetTop(t);
    final midAlpha = _scrimAlpha(t);
    expect(midTop, lessThan(874));
    expect(midTop, greaterThan(874 - 300));
    expect(midAlpha, greaterThan(0));
    expect(midAlpha, lessThan(0.62));
    await t.pumpAndSettle();
    expect(_sheetTop(t), closeTo(874 - 300, 1));
    expect(_scrimAlpha(t), closeTo(0x9E / 255, 0.01));
  });

  testWidgets('scrim tap slides the sheet out, then dismisses once', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    var dismissed = 0;
    await t.pumpWidget(_host(onDismiss: () => dismissed++));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(200, 120));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    // Mid-exit: still present, part-way down, scrim part-faded,
    // not yet dismissed — no vanish, no lingering scrim.
    expect(find.byKey(const ValueKey('sheetBody')), findsOneWidget);
    expect(_sheetTop(t), greaterThan(874 - 300 + 40));
    expect(_scrimAlpha(t), lessThan(0x9E / 255));
    expect(dismissed, 0);
    await t.pumpAndSettle();
    expect(dismissed, 1);
  });

  testWidgets('poster status sheet: option tap slides out, no fade', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    const media = Media('Seeded Show', '', id: 42, episodes: 12);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Material(
            color: const Color(0xFF050505),
            child: Center(
              child: GestureDetector(
                onTap: () => showPosterStatusSheet(context, media),
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('افتح'));
    await t.pumpAndSettle();
    expect(find.text('حالة العمل في مكتبتك'), findsOneWidget);
    // No opacity transition anywhere over the sheet.
    expect(
      find.ancestor(
        of: find.text('حالة العمل في مكتبتك'),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    final restTop = t.getTopLeft(find.text('حالة العمل في مكتبتك')).dy;
    await t.tap(find.text('مكتمل'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 130));
    // Mid-exit the sheet is still there, sliding down.
    expect(find.text('حالة العمل في مكتبتك'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('حالة العمل في مكتبتك')).dy,
      greaterThan(restTop + 40),
    );
    await t.pumpAndSettle();
    expect(find.text('حالة العمل في مكتبتك'), findsNothing);
  });

  testWidgets('poster status sheet: scrim tap slides out', (t) async {
    SharedPreferences.setMockInitialValues({});
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    const media = Media('Seeded Show', '', id: 43, episodes: 12);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Material(
            color: const Color(0xFF050505),
            child: Center(
              child: GestureDetector(
                onTap: () => showPosterStatusSheet(context, media),
                child: const Text('افتح'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('افتح'));
    await t.pumpAndSettle();
    final restTop = t.getTopLeft(find.text('حالة العمل في مكتبتك')).dy;
    await t.tapAt(const Offset(200, 100));
    await t.pump();
    await t.pump(const Duration(milliseconds: 130));
    expect(find.text('حالة العمل في مكتبتك'), findsOneWidget);
    expect(
      t.getTopLeft(find.text('حالة العمل في مكتبتك')).dy,
      greaterThan(restTop + 40),
    );
    await t.pumpAndSettle();
    expect(find.text('حالة العمل في مكتبتك'), findsNothing);
  });
}
