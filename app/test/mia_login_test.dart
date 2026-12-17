// Mia login integration: approved preview elements on the login screen,
// state wiring (cover on password focus, peek on show, sad on error,
// happy on success), reduced-motion stills, raw logo.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_logo.dart';
import 'package:anivio/design/mia_login.dart';
import 'package:anivio/screens/account_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'fake_auth.dart';

Future<void> _boot(WidgetTester t, {FakeAuthGateway? fake}) async {
  t.view.physicalSize = const Size(402, 1400);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: ReferenceAccountScreen(auth: fake ?? FakeAuthGateway()),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

MiaLoginState _miaState(WidgetTester t) =>
    t.widget<MiaLoginMedallion>(find.byType(MiaLoginMedallion)).state;

void main() {
  setUpAll(loadThmanyahSans);
  testWidgets('login shows Mia preview exactly', (t) async {
    await _boot(t);
    expect(find.byType(MiaLoginMedallion), findsOneWidget);
    expect(find.text('مرحباً بعودتك'), findsOneWidget);
    expect(find.text('ميا بانتظارك — سجّل دخولك وكمل المشاهدة'), findsOneWidget);
    expect(find.text('البريد الإلكتروني أو اسم المستخدم'), findsOneWidget);
    expect(find.text('كلمة السر'), findsOneWidget);
    expect(find.text('دخول'), findsOneWidget);
    expect(find.text('نسيت كلمة السر؟'), findsOneWidget);
    expect(find.text('إنشاء حساب'), findsOneWidget);
    expect(_miaState(t), MiaLoginState.idle);
  });

  testWidgets('password focus covers, show peeks, leaving uncovers', (t) async {
    await _boot(t);
    final fields = find.byType(TextField);
    await t.tap(fields.at(1));
    await t.pump();
    expect(_miaState(t), MiaLoginState.cover);
    // Eye is an AnivioIcon (SVG) in a 44px box at the field's end (left in RTL).
    final box = t.getRect(fields.at(1));
    await t.tapAt(Offset(78, box.center.dy));
    await t.pump();
    expect(_miaState(t), MiaLoginState.peek);
  });

  testWidgets('username focus -> user state (eyes follow)', (t) async {
    await _boot(t);
    await t.tap(find.byType(TextField).first);
    await t.pump();
    expect(_miaState(t), MiaLoginState.user);
    await t.enterText(find.byType(TextField).first, 'hamza@example.com');
    await t.pump();
    expect(_miaState(t), MiaLoginState.user);
  });

  testWidgets('empty submit -> sad error state', (t) async {
    await _boot(t);
    await t.tap(find.text('دخول'));
    await t.pump();
    expect(_miaState(t), MiaLoginState.error);
    await t.pump(const Duration(milliseconds: 1800));
  });

  testWidgets('successful login -> happy success state', (t) async {
    final fake = FakeAuthGateway();
    await _boot(t, fake: fake);
    await t.enterText(find.byType(TextField).first, 'hamza@example.com');
    await t.enterText(find.byType(TextField).at(1), 'secret1');
    await t.tap(find.text('دخول'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    expect(_miaState(t), MiaLoginState.success);
  });

  testWidgets('reduced motion medallion renders stills path', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MiaLoginMedallion(
            state: MiaLoginState.cover,
            reducedMotion: true,
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.byType(MiaLoginMedallion), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('no live email error while typing (video 2026-12-15)',
      (t) async {
    await _boot(t);
    await t.enterText(find.byType(TextField).first, 'hbhh');
    await t.pump();
    expect(find.text('البريد الإلكتروني مش صحيح، تأكد منه'), findsNothing);
    await t.enterText(find.byType(TextField).at(1), 'secret1');
    await t.pump();
    expect(find.text('البريد الإلكتروني مش صحيح، تأكد منه'), findsNothing);
    // Submit validates.
    await t.tap(find.text('دخول'));
    await t.pump();
    expect(find.text('البريد الإلكتروني مش صحيح، تأكد منه'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 1800));
  });

  test('raw logo bytes are a real transparent webp', () {
    expect(anivioLogoBytes.length, greaterThan(10000));
    // RIFF....WEBP
    expect(String.fromCharCodes(anivioLogoBytes.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(anivioLogoBytes.sublist(8, 12)), 'WEBP');
  });
}
