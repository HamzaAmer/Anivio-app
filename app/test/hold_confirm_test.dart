import 'package:anivio/design/hold_confirm.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(VoidCallback onConfirmed) {
  return Directionality(
    textDirection: TextDirection.rtl,
    child: MediaQuery(
      data: const MediaQueryData(),
      child: Center(
        child: SizedBox(
          width: 320,
          child: HoldConfirmButton(
            label: 'حذف حسابي نهائياً',
            onConfirmed: onConfirmed,
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('a plain tap confirms nothing', (tester) async {
    var fired = 0;
    await tester.pumpWidget(_host(() => fired++));
    await tester.tap(find.text('حذف حسابي نهائياً'));
    await tester.pump(const Duration(seconds: 3));
    expect(fired, 0);
  });

  testWidgets('releasing early cancels the hold', (tester) async {
    var fired = 0;
    await tester.pumpWidget(_host(() => fired++));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.textContaining('كمّل ضاغط'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(fired, 0);
    expect(find.textContaining('اضغط مطوّلاً للتأكيد'), findsOneWidget);
  });

  testWidgets('a full 2.2s hold confirms after the fountain', (tester) async {
    var fired = 0;
    await tester.pumpWidget(_host(() => fired++));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2300));
    expect(find.text('تم التأكيد ✓'), findsWidgets);
    // Fountain plays first; the action lands after it.
    expect(fired, 0);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(fired, 1);
    await gesture.up();
    await tester.pump(const Duration(seconds: 2));
    expect(fired, 1);
  });
}
