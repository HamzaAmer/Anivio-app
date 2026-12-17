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

Widget _app(EmailConfirmState state,
    {String email = 'hamza@example.com', FakeAuthGateway? auth}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    home: ReferenceEmailConfirmScreen(
        initialState: state, email: email, auth: auth ?? _signedInFake()),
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
    expect(find.text('صيغة البريد مش صحيحة — تأكد من @ واسم النطاق.'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'hamza@example.com');
    await t.pump();
    expect(find.text('هذا نفس بريدك الحالي — اكتب بريد مختلف.'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'new@example.com');
    await t.pump();
    expect(find.text('تمام — نرسل رسالة التأكيد إلى هذا العنوان.'), findsOneWidget);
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
    expect(
      find.text('أرسلنا رسالة تأكيد إلى new@example.com'),
      findsOneWidget,
    );
  });

  testWidgets('the expired link asks for a new one and lands on sent', (t) async {
    await _boot(t, EmailConfirmState.expired);
    expect(find.text('الرابط منتهي أو غير صالح'), findsOneWidget);

    await _tap(t, find.text('إرسال رابط تأكيد جديد'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1300));
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('تحقق من بريدك'), findsOneWidget);
    expect(
      find.text('أرسلنا رابط تأكيد جديد إلى hamza@example.com'),
      findsOneWidget,
    );
  });

  testWidgets('offline retries and lands on sent', (t) async {
    await _boot(t, EmailConfirmState.offline);
    expect(find.text('ما فيش اتصال'), findsOneWidget);

    await _tap(t, find.text('إعادة المحاولة'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1500));
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('تحقق من بريدك'), findsOneWidget);
  });

  testWidgets('the resend waits out the countdown, then sends', (t) async {
    await _boot(t, EmailConfirmState.sent);

    // The button is disabled while the reference's 30 seconds run.
    final resend = find.text('إعادة إرسال الرسالة');
    await t.tap(resend, warnIfMissed: false);
    await t.pump();
    expect(find.text('جارٍ الإرسال…'), findsNothing);

    await t.pump(const Duration(seconds: 31));
    await t.tap(resend);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    // The fake answers at once, so the busy label is already gone; the
    // toast and the restarted countdown are the observable result.
    expect(
      find.text('أُرسلت رسالة تأكيد جديدة إلى hamza@example.com'),
      findsOneWidget,
    );
  });

  testWidgets('the pending banner carries the same unverified state', (t) async {
    await _boot(t, EmailConfirmState.pending);
    expect(find.text('المزيد'), findsOneWidget);
    expect(find.text('غير مؤكد'), findsOneWidget);
    expect(find.text('مقيّد'), findsNWidgets(2));
    expect(find.text('متاح'), findsNWidgets(2));

    await _tap(t, find.text('تغيير البريد'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('البريد الإلكتروني الجديد'), findsOneWidget);
  });

  testWidgets('the open-mail button hands a mailto: URL to the platform',
      (t) async {
    final calls = <MethodCall>[];
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      return true;
    });
    addTearDown(() {
      t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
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
      t.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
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
    await _boot(t, EmailConfirmState.expired, auth: auth);

    await _tap(t, find.text('إرسال رابط تأكيد جديد'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('الرابط منتهي أو غير صالح'), findsOneWidget);
    expect(find.textContaining('ما فيش اتصال بالإنترنت'), findsOneWidget);
    expect(find.text('تحقق من بريدك'), findsNothing);
  });

  testWidgets('changing the address without a session is refused honestly',
      (t) async {
    final auth = FakeAuthGateway(); // signed out: pending sign-up
    await _boot(t, EmailConfirmState.change, auth: auth);

    await t.enterText(find.byType(TextField), 'new@example.com');
    await t.pump();
    await _tap(t, find.text('إرسال رسالة التأكيد'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('ما نقدروش نغيّروا البريد قبل تأكيده'),
        findsOneWidget);
    expect(auth.calls.where((c) => c.startsWith('updateEmail')), isEmpty);
  });
}
