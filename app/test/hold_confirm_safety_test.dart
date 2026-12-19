import 'dart:ui' show SemanticsAction;

import 'package:anivio/design/hold_confirm.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(
  VoidCallback callback, {
  bool enabled = true,
  bool busy = false,
  ScrollController? scroll,
}) {
  Widget content = HoldConfirmButton(
    label: 'حذف حسابي نهائياً',
    enabled: enabled,
    busy: busy,
    onConfirmed: callback,
  );
  if (scroll != null) {
    content = SingleChildScrollView(
      controller: scroll,
      child: Column(
        children: [
          const SizedBox(height: 80),
          content,
          const SizedBox(height: 1400),
        ],
      ),
    );
  }
  return Directionality(
    textDirection: TextDirection.rtl,
    child: MediaQuery(
      data: const MediaQueryData(),
      child: Center(child: SizedBox(width: 320, child: content)),
    ),
  );
}

void activate(WidgetTester tester, SemanticsAction action) {
  final node = tester.getSemantics(find.byType(HoldConfirmButton));
  node.owner!.performAction(node.id, action);
}

void main() {
  testWidgets('disabling confirmation during a hold cancels the action', (
    tester,
  ) async {
    var calls = 0;
    void action() {
      calls++;
    }

    await tester.pumpWidget(host(action));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpWidget(host(action, enabled: false));
    await tester.pump(const Duration(seconds: 2));
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    expect(
      calls,
      0,
      reason: 'A disabled confirmation must never invoke account deletion',
    );
  });

  testWidgets('scrolling from the button must not confirm deletion', (
    tester,
  ) async {
    var calls = 0;
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      host(() {
        calls++;
      }, scroll: scroll),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await gesture.moveBy(const Offset(0, -160));
    await tester.pump();
    await gesture.moveBy(const Offset(0, -40));
    await tester.pump();
    expect(scroll.offset, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 2300));
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    expect(
      calls,
      0,
      reason: 'Scrolling is not confirmation of a destructive action',
    );
  });

  testWidgets('confirmation can be retried after the busy request fails', (
    tester,
  ) async {
    var calls = 0;
    void action() {
      calls++;
    }

    await tester.pumpWidget(host(action));
    final first = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2300));
    await first.up();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 1);
    await tester.pumpWidget(host(action, busy: true));
    await tester.pumpWidget(host(action, busy: false));
    await tester.pumpAndSettle();
    final retry = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2300));
    await retry.up();
    await tester.pump(const Duration(seconds: 1));
    expect(
      calls,
      2,
      reason: 'The error handler keeps the confirmation sheet open for retry',
    );
  });

  testWidgets('enabled button exposes a screen-reader activation action', (
    tester,
  ) async {
    await tester.pumpWidget(host(() {}));
    final data = tester
        .getSemantics(find.byType(HoldConfirmButton))
        .getSemanticsData();
    expect(
      data.hasAction(SemanticsAction.tap) ||
          data.hasAction(SemanticsAction.longPress),
      isTrue,
    );
  });

  testWidgets('re-enabling cannot revive an invalidated touch hold', (
    tester,
  ) async {
    var calls = 0;
    void action() {
      calls++;
    }

    await tester.pumpWidget(host(action));
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pumpWidget(host(action, enabled: false));
    await tester.pumpWidget(host(action, enabled: true));
    await tester.pump(const Duration(seconds: 3));
    await gesture.up();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 0);
  });

  for (final busy in [false, true]) {
    testWidgets('invalidate confirmation during the fountain (busy: $busy)', (
      tester,
    ) async {
      var calls = 0;
      void action() {
        calls++;
      }

      await tester.pumpWidget(host(action));
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('حذف حسابي نهائياً')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2300));
      await gesture.up();
      expect(calls, 0);
      await tester.pumpWidget(host(action, enabled: busy, busy: busy));
      await tester.pump(const Duration(seconds: 2));
      expect(calls, 0);
    });
  }

  testWidgets('assistive activation waits for the countdown and fires once', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(() {
        calls++;
      }),
    );
    activate(tester, SemanticsAction.tap);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2000));
    expect(calls, 0);
    await tester.pump(const Duration(milliseconds: 300));
    expect(calls, 0);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(calls, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 1);
  });

  testWidgets('a second assistive activation cancels the countdown', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(() {
        calls++;
      }),
    );
    activate(tester, SemanticsAction.tap);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    activate(tester, SemanticsAction.tap);
    await tester.pump(const Duration(seconds: 4));
    expect(calls, 0);
  });

  testWidgets('losing accessibility focus cancels the countdown', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(() {
        calls++;
      }),
    );
    activate(tester, SemanticsAction.tap);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    activate(tester, SemanticsAction.didLoseAccessibilityFocus);
    await tester.pump(const Duration(seconds: 4));
    expect(calls, 0);
  });

  testWidgets('keyboard activation can be cancelled with Escape', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(() {
        calls++;
      }),
    );
    final focus = Focus.of(tester.element(find.byType(RawGestureDetector)));
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(const Duration(seconds: 4));
    expect(calls, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pump(const Duration(milliseconds: 1000));
    expect(calls, 1);
  });

  testWidgets('disposing during a pending confirmation never calls back', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      host(() {
        calls++;
      }),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.text('حذف حسابي نهائياً')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2300));
    await gesture.up();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
    expect(calls, 0);
  });
}
