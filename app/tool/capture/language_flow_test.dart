// Behaviour harness: the language screen's two languages, the subtitle order,
// the content language, the toast and the back button.
//   flutter test tool/capture/language_flow_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/language_reference.dart';

Future<void> _pump(WidgetTester t, {VoidCallback? onBack}) async {
  t.view.physicalSize = const Size(402, 1000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ReferenceLanguageScreen(onBack: onBack),
    ),
  );
  await t.pump();
}

void main() {
  testWidgets('opens in Arabic with its own copy and a right-to-left page',
      (t) async {
    await _pump(t);
    expect(find.text('اللغة'), findsOneWidget);
    expect(find.text('لغة الواجهة والترجمة والمحتوى'), findsOneWidget);
    expect(find.text('لغة الواجهة'), findsOneWidget);
    expect(find.text('لغة الترجمة المفضلة'), findsOneWidget);
    expect(find.text('لغة محتوى المانغا والمانهوا'), findsOneWidget);
    // The screen wraps its page in its own direction, under the app's.
    expect(
      t.widgetList<Directionality>(find.byType(Directionality))
          .any((d) => d.textDirection == TextDirection.rtl),
      isTrue,
    );
  });

  testWidgets('switching to English flips the copy, the direction and the bar',
      (t) async {
    await _pump(t);
    await t.tap(find.text('English').first);
    await t.pumpAndSettle();
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Interface language'), findsOneWidget);
    expect(find.text('Preferred subtitle language'), findsOneWidget);
    expect(find.text('Manga & manhwa content language'), findsOneWidget);
    // The bar carries this screen's language.
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('More'), findsOneWidget);
    expect(
      t.widgetList<Directionality>(find.byType(Directionality))
          .every((d) => d.textDirection != TextDirection.rtl),
      isTrue,
    );
  });

  testWidgets('promoting a subtitle language puts it first', (t) async {
    await _pump(t);
    // The subtitle menu's value starts on Arabic.
    expect(find.text('الأولى'), findsOneWidget);
    expect(find.text('الثانية'), findsOneWidget);
    await t.tap(find.text('اجعلها الأولى').last);
    await t.pumpAndSettle();
    // The promoted row now carries the first rank and the other one second.
    expect(find.text('1'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('الأولى'), findsOneWidget);
    expect(find.text('الثانية'), findsOneWidget);
  });

  testWidgets('the content language switch moves the check', (t) async {
    await _pump(t);
    await t.tap(find.text('فصول مترجمة للإنجليزية'));
    await t.pumpAndSettle();
    // The interface option, the subtitle row and the content row now read
    // English, and the content menu's own value follows the choice.
    expect(find.text('English'), findsNWidgets(3));
  });

  testWidgets('a change raises the toast, and it clears itself', (t) async {
    await _pump(t);
    expect(find.text('لغة الواجهة: العربية'), findsNothing);
    await t.tap(find.text('English').first);
    await t.pumpAndSettle();
    expect(find.text('Interface language: English'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 2400));
    await t.pumpAndSettle();
    expect(find.text('Interface language: English'), findsNothing);
  });

  testWidgets('the back button reports to the shell', (t) async {
    var back = 0;
    await _pump(t, onBack: () => back++);
    await t.tap(find.byType(GestureDetector).first);
    await t.pumpAndSettle();
    expect(back, 1);
  });
}
