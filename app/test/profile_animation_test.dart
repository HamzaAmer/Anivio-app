// Approved profile animation (anivio-profile-animation-preview,
// Hamza «نعتمد» 2026-12-23): slow ambient + staggered entrance +
// count-ups + diagram redraw on type switch, reduced-motion settled.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/screens/myprofile_reference.dart';

import 'fake_auth.dart';

Widget _host({bool reduce = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(402, 2400),
      disableAnimations: reduce,
    ),
    child: ReferenceMyProfileScreen(auth: FakeAuthGateway()),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('entrance settles, type switch crossfades then swaps', (
    t,
  ) async {
    t.view.physicalSize = const Size(402, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host());
    // Ambient ticker runs; entrance/count-ups settle by ~2.6s.
    await t.pump(const Duration(milliseconds: 2700));
    expect(find.text('الملف الشخصي'), findsOneWidget);
    expect(find.text('إحصائيات الأنمي'), findsOneWidget);
    // Calm crossfade: title swaps only after the 380ms fade.
    await t.tap(find.text('مانهوا').first);
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('إحصائيات الأنمي'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('إحصائيات المانهوا'), findsOneWidget);
    // Diagrams redraw without errors; unmount stops the ambient.
    await t.pump(const Duration(seconds: 2));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('reduced motion renders settled instantly', (t) async {
    t.view.physicalSize = const Size(402, 2400);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host(reduce: true));
    await t.pump();
    expect(find.text('إحصائيات الأنمي'), findsOneWidget);
    // No crossfade delay under reduced motion.
    await t.tap(find.text('مانغا').first);
    await t.pump();
    expect(find.text('إحصائيات المانغا'), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
}
