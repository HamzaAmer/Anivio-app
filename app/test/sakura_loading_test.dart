import 'package:anivio/design/sakura_loading.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {bool reduceMotion = false}) {
  return Directionality(
    textDirection: TextDirection.rtl,
    child: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Center(child: child),
    ),
  );
}

bool _hasPetals(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .any((p) => p.painter is SakuraPetalsPainter);

bool _hasFlower(WidgetTester tester) => tester
    .widgetList<CustomPaint>(find.byType(CustomPaint))
    .any((p) => p.painter is SakuraFlowerPainter);

void main() {
  testWidgets('block loading: turning flower, falling petals, label', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const SakuraLoading(size: 64, label: 'جارٍ التحميل…')),
    );
    expect(find.text('جارٍ التحميل…'), findsOneWidget);
    expect(_hasFlower(tester), isTrue);
    expect(_hasPetals(tester), isTrue);
    expect(find.byType(RotationTransition), findsOneWidget);
    // The clock runs: a later frame still shows the flower.
    await tester.pump(const Duration(milliseconds: 900));
    expect(_hasFlower(tester), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion: flower stands still, no petals', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const SakuraLoading(size: 64, label: 'جارٍ التحميل…'),
        reduceMotion: true,
      ),
    );
    expect(find.text('جارٍ التحميل…'), findsOneWidget);
    expect(_hasFlower(tester), isTrue);
    expect(_hasPetals(tester), isFalse);
    expect(find.byType(RotationTransition), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('inline loading: flower beside its label, no petals', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(const SakuraLoading.inline(size: 24, label: 'جارٍ الحفظ…')),
    );
    expect(find.text('جارٍ الحفظ…'), findsOneWidget);
    expect(_hasFlower(tester), isTrue);
    expect(_hasPetals(tester), isFalse);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('minHeight reserves the loaded content height', (tester) async {
    await tester.pumpWidget(
      _host(const SakuraLoading(size: 64, minHeight: 218)),
    );
    expect(tester.getSize(find.byType(SakuraLoading)).height, 218);
    await tester.pumpWidget(const SizedBox());
  });
}
