// The confirmation flow's own state machine: every button moves where the
// reference's script moves, and the change form's validation matches its rules.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/screens/email_confirm_reference.dart';

import 'fake_auth.dart';

Widget _app(
  EmailConfirmState state, {
  String email = 'hamza@example.com',
  FakeAuthGateway? auth,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    home: ReferenceEmailConfirmScreen(
      initialState: state,
      email: email,
      auth: auth ?? _signedInFake(),
    ),
  );
}

/// Signed in, as the change/resend flows are reached with a session (or a
/// pending sign-up address for resend).
FakeAuthGateway _signedInFake() => FakeAuthGateway()
  ..signedIn = true
  ..email = 'hamza@example.com';

/// The screen is built at the authoritative viewport, so the buttons are where
/// the design puts them rather than at the test surface's default size.
Future<void> _boot(
  WidgetTester t,
  EmailConfirmState state, {
  String email = 'hamza@example.com',
  FakeAuthGateway? auth,
}) async {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(_app(state, email: email, auth: auth));
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
}

/// The real faces, so the strings lay out at the widths the design gives them.
Future<void> _loadFonts() async {
  await loadThmanyahSans();
  const families = {
    'Inter': ['Inter-Variable.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final file = File('assets/fonts/$f');
      if (file.existsSync()) {
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('sent opens the change state and back returns', (t) async {
    await _boot(t, EmailConfirmState.sent);
    expect(find.text('تحقق من بريدك'), findsOneWidget);

    await _tap(t, find.text('البريد غلط؟ غيّر البريد'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('تغيير البريد'), findsOneWidget);
    expect(find.text('البريد الإلكتروني الجديد'), findsOneWidget);

    await _tap(t, find.text('إلغاء والرجوع'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('تحقق من بريدك'), findsOneWidget);
  });

  testWidgets('the change form rejects bad and unchanged addresses', (t) async {
    await _boot(t, EmailConfirmState.change);

    await t.enterText(find.byType(TextField), 'not-an-address');
    await t.pump();
    expect(
      find.text('صيغة البريد مش صحيحة — تأكد من @ واسم النطاق.'),
      findsOneWidget,
    );

    await t.enterText(find.byType(TextField), 'hamza@example.com');
    await t.pump();
    expect(
      find.text('هذا نفس بريدك الحالي — اكتب بريد مختلف.'),
      findsOneWidget,
    );

    await t.enterText(find.byType(TextField), 'new@example.com');
    await t.pump();
    expect(
      find.text('تمام — نرسل رسالة التأكيد إلى هذا العنوان.'),
      findsOneWidget,
    );
  });

  testWidgets('a new address is sent and the sent state shows it', (t) async {
    await _boot(t, EmailConfirmState.change);

    await t.enterText(find.byType(TextField), 'new@example.com');
    await t.pump();
    await _tap(t, find.text('إرسال رسالة التأكيد'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1300));
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('تحقق من بريدك'), findsOneWidget);
    expect(find.text('new@example.com'), findsWidgets);
    expect(find.text('أرسلنا رسالة تأكيد إلى new@example.com'), findsOneWidget);
  });

  testWidgets('resend sends at once on open, then the countdown arms', (
    t,
  ) async {
    await _boot(t, EmailConfirmState.sent);

    // No fake countdown from screen-open: the first resend goes out.
    await t.tap(find.text('إعادة إرسال الرسالة'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(
      find.text('أُرسلت رسالة تأكيد جديدة إلى hamza@example.com'),
      findsOneWidget,
    );
    // After a real send the 30s cooldown is armed and visible.
    expect(find.textContaining('تقدر تطلب رسالة جديدة بعد'), findsOneWidget);
    await t.pump(const Duration(seconds: 31));
  });
  testWidgets('the open-mail button hands a mailto: URL to the platform', (
    t,
  ) async {
    final calls = <MethodCall>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      c,
    ) async {
      calls.add(c);
      return true;
    });
    addTearDown(() {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    await _boot(t, EmailConfirmState.sent);
    await _tap(t, find.text('فتح تطبيق البريد'));
    await t.pump();

    final launch = calls.firstWhere((c) => c.method == 'launch');
    expect((launch.arguments as Map)['url'], 'mailto:');
  });

  testWidgets('when nothing can open mailto the tap says so', (t) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (c) async => false,
    );
    addTearDown(() {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    });

    await _boot(t, EmailConfirmState.sent);
    await _tap(t, find.text('فتح تطبيق البريد'));
    await t.pump();
    await t.pump();

    expect(find.text('ما لقينا تطبيق بريد على الجهاز.'), findsOneWidget);
  });

  testWidgets('a failed resend says why and does not claim success', (t) async {
    final auth = _signedInFake()
      ..resendError = ApiException('SocketException: Failed host lookup');
    await _boot(t, EmailConfirmState.sent, auth: auth);

    await _tap(t, find.text('إعادة إرسال الرسالة'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('تحقق من بريدك'), findsOneWidget);
    expect(find.textContaining('ما فيش اتصال بالإنترنت'), findsOneWidget);
    expect(find.textContaining('أُرسلت رسالة تأكيد جديدة'), findsNothing);
  });

  testWidgets('changing the address without a session is refused honestly', (
    t,
  ) async {
    final auth = FakeAuthGateway(); // signed out: pending sign-up
    await _boot(t, EmailConfirmState.change, auth: auth);

    // Honest up front: no fake send button without a session.
    expect(find.text('إرسال رسالة التأكيد'), findsNothing);
    expect(find.text('إنشاء حساب بالبريد الصحيح'), findsOneWidget);
    expect(
      find.textContaining('ما نقدروش ننقلوا الحساب لعنوان ثاني'),
      findsOneWidget,
    );
    expect(auth.calls.where((c) => c.startsWith('updateEmail')), isEmpty);
  });
}
