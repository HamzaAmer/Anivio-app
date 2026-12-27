// Details tabs, approved sort-arrow preview v3: the Liquid Glass
// capsule with «الشخصيات والطاقم» as the wide segment. Drawn fallback
// (glass off / Android / older iOS) keeps the preview geometry and
// RTL reading order; with native glass active the same widget mounts
// Apple's UISegmentedControl platform view instead.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/glass/app_glass.dart' show liquidGlassN;
import 'package:anivio/glass/glass_segmented.dart';
import 'package:anivio/glass/native_glass.dart'
    show
        NativeViewGate,
        nativeGlassSupportedN,
        nativeSegmentedParams,
        nativeViewsHide,
        nativeViewsShow,
        nativeViewsTabHoldN;
import 'package:anivio/theme/thmanyah_fonts.dart';

const _labels = ['التفاصيل', 'الحلقات', 'الإحصائيات', 'الشخصيات والطاقم'];

Widget _host({
  required int selected,
  required ValueChanged<int> onPick,
  double width = 378,
}) {
  return MaterialApp(
    theme: ThemeData(brightness: Brightness.dark),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0xFF050505),
        child: Center(
          child: SizedBox(
            width: width,
            child: GlassSegmented(
              labels: _labels,
              selected: selected,
              onPick: onPick,
              height: 52,
              fontSize: 14.5,
              weights: const [1, 1, 1, 1.55],
              previewCapsule: true,
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(loadThmanyahSans);
  tearDown(() {
    nativeGlassSupportedN.value = false;
    liquidGlassN.value = false;
  });

  testWidgets('drawn capsule: RTL order, wide last segment, tap picks', (
    tester,
  ) async {
    var picked = -1;
    await tester.pumpWidget(_host(selected: 1, onPick: (i) => picked = i));
    await tester.pump();

    for (final label in _labels) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    // Preview height, and التفاصيل rightmost / الشخصيات والطاقم leftmost.
    expect(tester.getSize(find.byType(GlassSegmented)).height, 52);
    final first = tester.getCenter(find.text('التفاصيل'));
    final last = tester.getCenter(find.text('الشخصيات والطاقم'));
    expect(first.dx, greaterThan(last.dx));

    // The wide segment: its label sits in a wider slot than الحلقات,
    // so the centre gap to its neighbour beats the equal-slot gap.
    final second = tester.getCenter(find.text('الحلقات'));
    final third = tester.getCenter(find.text('الإحصائيات'));
    expect(third.dx - last.dx, greaterThan(second.dx - third.dx));

    await tester.tap(find.text('الشخصيات والطاقم'));
    await tester.pump();
    expect(picked, 3);
    await tester.tap(find.text('التفاصيل'));
    await tester.pump();
    expect(picked, 0);
  });

  testWidgets('drawn capsule: Dart-side selection moves the lens', (
    tester,
  ) async {
    await tester.pumpWidget(_host(selected: 0, onPick: (_) {}));
    await tester.pump();
    await tester.pumpWidget(_host(selected: 3, onPick: (_) {}));
    await tester.pumpAndSettle();
    final style = tester.widget<Text>(find.text('الشخصيات والطاقم')).style!;
    expect(style.color, const Color(0xFFFFFFFF));
    expect(style.fontSize, 14.5);
    expect(style.fontWeight, FontWeight.w700);
  });

  testWidgets('native glass mounts the Apple segmented platform view', (
    tester,
  ) async {
    nativeGlassSupportedN.value = true;
    liquidGlassN.value = true;
    await tester.pumpWidget(_host(selected: 2, onPick: (_) {}));
    await tester.pump();

    final view = tester.widget<UiKitView>(find.byType(UiKitView));
    expect(view.viewType, 'anivio/native-segmented-control');
    final params = view.creationParams! as Map<String, Object?>;
    expect(params['titles'], _labels);
    expect(params['selected'], 2);
    expect(params['rtl'], isTrue);
    expect(params['dark'], isTrue);
    expect(params['fontSize'], 14.5);
    expect(params['weights'], const [1.0, 1.0, 1.0, 1.55]);
    expect(params['tintAlpha'], 0.38);
    expect(tester.getSize(find.byType(GlassSegmented)).height, 52);

    // Glass off falls back to the drawn capsule, same labels.
    liquidGlassN.value = false;
    await tester.pump();
    expect(find.byType(UiKitView), findsNothing);
    expect(find.text('الشخصيات والطاقم'), findsOneWidget);
  });

  test('native params carry counts inline and reading order', () {
    final params = nativeSegmentedParams(
      labels: const ['الكل', 'الحلقات'],
      counts: const ['12', '3'],
      selected: 1,
      rtl: true,
      dark: true,
      fontSize: 13.5,
    );
    expect(params['titles'], ['الكل 12', 'الحلقات 3']);
    expect(params['selected'], 1);
    expect(params['weights'], isNull);
  });

  testWidgets('tab hold keeps the segmented lens mounted, no duplicate', (
    tester,
  ) async {
    nativeGlassSupportedN.value = true;
    liquidGlassN.value = true;
    await tester.pumpWidget(_host(selected: 0, onPick: (_) {}));
    await tester.pump();
    expect(find.byType(UiKitView), findsOneWidget);
    nativeViewsTabHoldN.value = true;
    await tester.pump();
    // Exempt: Apple's control stays mounted through the switch.
    expect(find.byType(UiKitView), findsOneWidget);
    nativeViewsTabHoldN.value = false;
    await tester.pump();
    expect(find.byType(UiKitView), findsOneWidget);
  });

  // Gate keep-mounted regression (2026-12-27): native views hide
  // via isHidden, never unmount — unmount/remount painted ghosts.
  testWidgets('gate keeps child mounted while hidden', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NativeViewGate(
          placeholder: SizedBox(key: ValueKey('ph')),
          child: SizedBox(key: ValueKey('native')),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('native')), findsOneWidget);
    nativeViewsHide();
    await tester.pump();
    expect(find.byKey(const ValueKey('native')), findsOneWidget);
    expect(find.byKey(const ValueKey('ph')), findsOneWidget);
    nativeViewsShow();
    await tester.pump();
    expect(find.byKey(const ValueKey('native')), findsOneWidget);
    expect(find.byKey(const ValueKey('ph')), findsNothing);
  });
}
