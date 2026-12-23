import 'package:anivio/design/anivio_ambient.dart';
import 'package:anivio/design/anivio_motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('pushed page is opaque from first frame: no ghosting',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                AnivioPageRoute<void>(
                  builder: (_) => const Scaffold(body: Text('incoming')),
                ),
              ),
              child: const Text('outgoing'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('outgoing'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Mid-transition the incoming page already paints an opaque
    // background + its own ambient; only its content fades, so the
    // outgoing screen cannot double-expose through it.
    final boxes = tester
        .widgetList<ColoredBox>(find.byType(ColoredBox))
        .where((b) => b.color.a == 1.0);
    expect(boxes, isNotEmpty);
    expect(find.byType(AnivioAmbient), findsWidgets);
    final fade = tester.widget<FadeTransition>(
      find
          .ancestor(
            of: find.text('incoming'),
            matching: find.byType(FadeTransition),
          )
          .first,
    );
    expect(fade.opacity.value, lessThan(1.0));

    // Ambient ticker repeats forever; advance past the transition.
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('incoming'), findsOneWidget);
  });
}
