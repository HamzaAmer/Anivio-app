import 'package:anivio/design/sakura_refresh.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('pull down on the list refreshes and toasts', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: SakuraRefresh(
          onRefresh: () async {
            calls++;
            return true;
          },
          child: ListView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            children: [
              for (var i = 0; i < 20; i++)
                SizedBox(height: 64, child: Text('الفصل $i')),
            ],
          ),
        ),
      ),
    );

    await tester.drag(find.byType(ListView), const Offset(0, 220));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(calls, 1);
    expect(find.text('تم التحديث'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('disabled refresh never calls back', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: SakuraRefresh(
          enabled: false,
          onRefresh: () async {
            calls++;
            return true;
          },
          child: ListView(
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            children: [
              for (var i = 0; i < 20; i++)
                SizedBox(height: 64, child: Text('الفصل $i')),
            ],
          ),
        ),
      ),
    );

    await tester.drag(find.byType(ListView), const Offset(0, 220));
    await tester.pump(const Duration(milliseconds: 400));
    expect(calls, 0);
  });
}
