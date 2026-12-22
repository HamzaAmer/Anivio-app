// The account screen's flow: the reference's own validation rules, the tab
// pair, the recovery steps and the success state.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/screens/account_reference.dart';
import 'package:anivio/screens/new_shell.dart';

import 'fake_auth.dart';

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

Future<FakeAuthGateway> _boot(WidgetTester t,
    [AccountScreenState state = AccountScreenState.login,
    FakeAuthGateway? fake,
    void Function(String)? onEmailConfirmPending]) async {
  final auth = fake ?? FakeAuthGateway();
  t.view.physicalSize = const Size(402, 1400);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      home: ReferenceAccountScreen(
        initialState: state,
        email: 'hamza@example.com',
        auth: auth,
        onEmailConfirmPending: onEmailConfirmPending,
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  return auth;
}

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pump();
  await t.tap(f);
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('login rejects an empty and a malformed address', (t) async {
    await _boot(t);
    await _tap(t, find.text('دخول'));
    await t.pump();
    // Mia preview: one error box under the fields.
    expect(find.text('أدخل كلمة السر'), findsOneWidget);

    await t.enterText(find.byType(TextField).first, 'not-an-address');
    await t.pump();
    // No live validation while typing (video 2026-12-15); submit rejects.
    expect(find.text('البريد الإلكتروني مش صحيح، تأكد منه'), findsNothing);
    await _tap(t, find.text('دخول'));
    await t.pump();
    expect(find.text('البريد الإلكتروني مش صحيح، تأكد منه'), findsOneWidget);
  });

  testWidgets('a valid login lands on the success state', (t) async {
    final auth = await _boot(t);
    await t.enterText(find.byType(TextField).first, 'hamza@example.com');
    await t.enterText(find.byType(TextField).last, 'secret123');
    await t.pump();
    await _tap(t, find.text('دخول'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1000));
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('أهلًا بيك في Anivio'), findsWidgets);
    expect(find.text('المتابعة إلى Anivio'), findsOneWidget);
    expect(auth.calls, contains('signIn:hamza@example.com:true'));
  });

  testWidgets('wrong credentials show the real reason, no success', (t) async {
    final auth = FakeAuthGateway()
      ..signInError = ApiException('Invalid login credentials', status: 400);
    await _boot(t, AccountScreenState.login, auth);
    await t.enterText(find.byType(TextField).first, 'hamza@example.com');
    await t.enterText(find.byType(TextField).last, 'secret123');
    await t.pump();
    await _tap(t, find.text('دخول'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('البريد أو كلمة السر مش صحيحة، تأكد وحاول مرة ثانية'),
        findsOneWidget);
    expect(find.text('المتابعة إلى Anivio'), findsNothing);
  });

  testWidgets('an unconfirmed address is told to confirm first', (t) async {
    final auth = FakeAuthGateway()
      ..signInError = ApiException('Email not confirmed', status: 400);
    await _boot(t, AccountScreenState.login, auth);
    await t.enterText(find.byType(TextField).first, 'hamza@example.com');
    await t.enterText(find.byType(TextField).last, 'secret123');
    await t.pump();
    await _tap(t, find.text('دخول'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));

    expect(find.textContaining('بريدك ما تأكدش بعد'), findsOneWidget);
    expect(find.text('المتابعة إلى Anivio'), findsNothing);
  });

  testWidgets('signup needing confirmation hands the address over', (t) async {
    final auth = FakeAuthGateway()..signUpSignedIn = false;
    String? pending;
    await _boot(t, AccountScreenState.signup, auth, (e) => pending = e);
    await t.enterText(find.byType(TextField).at(0), 'حمزة');
    await t.pump();
    await t.enterText(find.byType(TextField).at(1), 'hamza@example.com');
    await t.pump();
    await t.enterText(find.byType(TextField).at(2), 'secret123');
    await t.pump();
    await t.enterText(find.byType(TextField).at(3), 'secret123');
    await t.pump();
    // The terms row toggles on any tap outside its two sheet links.
    final terms = find.textContaining('أوافق', findRichText: true);
    await t.ensureVisible(terms);
    await t.pump();
    await t.tapAt(t.getTopRight(terms) + const Offset(24, 10));
    await t.pump();
    await t.ensureVisible(find.text('إنشاء الحساب'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('إنشاء الحساب'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));

    expect(auth.calls, contains('signUp:hamza@example.com:حمزة'));
    expect(pending, 'hamza@example.com');
    expect(find.text('تم إنشاء حسابك'), findsNothing);
  });

  testWidgets('signup holds the reference rules, including the terms box',
      (t) async {
    await _boot(t);
    await _tap(t, find.text('إنشاء حساب'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));

    await _tap(t, find.text('إنشاء الحساب'));
    await t.pump();
    expect(find.text('أدخل اسمك (حرفين على الأقل)'), findsOneWidget);
    expect(find.text('لازم توافق على الشروط عشان تكمل'), findsOneWidget);

    await t.enterText(find.byType(TextField).at(0), 'حمزة');
    await t.pump();
    await t.enterText(find.byType(TextField).at(1), 'hamza@example.com');
    await t.pump();
    await t.enterText(find.byType(TextField).at(2), 'short');
    await t.pump();
    expect(find.text('كلمة السر لازم تكون 8 أحرف على الأقل'), findsOneWidget);

    await t.enterText(find.byType(TextField).at(2), 'secret123');
    await t.pump();
    await t.enterText(find.byType(TextField).at(3), 'secret124');
    await t.pump();
    expect(find.text('كلمتا المرور مش متطابقتين'), findsOneWidget);
  });

  testWidgets('the strength meter follows the reference score', (t) async {
    await _boot(t);
    await _tap(t, find.text('إنشاء حساب'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.enterText(find.byType(TextField).at(2), 'abc');
    await t.pump();
    expect(find.textContaining('ضعيفة'), findsOneWidget);
    await t.enterText(find.byType(TextField).at(2), 'Secret123!');
    await t.pump();
    expect(find.textContaining('قوية'), findsOneWidget);
  });

  testWidgets('forgot password sends the link and shows the sent step',
      (t) async {
    final auth = await _boot(t);
    await _tap(t, find.text('نسيت كلمة السر؟'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('نسيت كلمة السر؟'), findsOneWidget);

    await t.enterText(find.byType(TextField).first, 'hamza@example.com');
    await t.pump();
    await _tap(t, find.text('إرسال رابط الاستعادة'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1300));
    await t.pump(const Duration(milliseconds: 400));

    expect(find.text('أرسلنا رابط الاستعادة'), findsOneWidget);
    expect(find.text('افتح صندوق الوارد في بريدك'), findsOneWidget);
    expect(auth.calls, contains('reset:hamza@example.com'));
  });

  testWidgets('the code method asks for six digits, then a new password',
      (t) async {
    final auth = await _boot(t, AccountScreenState.recoveryCode);
    await _tap(t, find.text('تأكيد الرمز'));
    await t.pump();
    expect(find.text('أدخل الرمز المكوّن من 6 أرقام'), findsOneWidget);

    // Pasting the whole code spreads it across the six boxes.
    await t.enterText(find.byType(TextField).first, '123456');
    await t.pump();
    await _tap(t, find.text('تأكيد الرمز'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1200));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('كلمة سر جديدة'), findsOneWidget);
    expect(auth.calls, contains('otp:hamza@example.com:123456'));
  });

  testWidgets('a wrong recovery code stays on the code step', (t) async {
    final auth = FakeAuthGateway()
      ..otpError = ApiException('Token has expired or is invalid', status: 403);
    await _boot(t, AccountScreenState.recoveryCode, auth);
    for (var i = 0; i < 6; i++) {
      await t.enterText(find.byType(TextField).at(i), '${i + 1}');
      await t.pump();
    }
    await _tap(t, find.text('تأكيد الرمز'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('الرمز مش صحيح أو منتهي، تأكد منه وحاول مرة ثانية'),
        findsOneWidget);
    expect(find.text('كلمة سر جديدة'), findsNothing);
  });

  testWidgets('a new password saves and reports it', (t) async {
    final auth = await _boot(t, AccountScreenState.recoveryNewPassword);
    await t.enterText(find.byType(TextField).at(0), 'Secret123!');
    await t.pump();
    await t.enterText(find.byType(TextField).at(1), 'Secret123!');
    await t.pump();
    await _tap(t, find.text('حفظ كلمة السر'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1300));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('تم تغيير كلمة السر'), findsOneWidget);
    expect(auth.calls, containsAllInOrder(['updatePassword', 'signOut']));
  });

  testWidgets('the terms sheet opens from the hint and closes', (t) async {
    await _boot(t, AccountScreenState.signup);
    await _tap(t, find.text('شروط الاستخدام').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('فهمت'), findsOneWidget);
    expect(find.textContaining('باستعمالك Anivio'), findsOneWidget);
    await _tap(t, find.text('فهمت'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('فهمت'), findsNothing);
  });

  testWidgets('the login route opens this screen', (t) async {
    late BuildContext ctx;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(builder: (c) {
          ctx = c;
          return const SizedBox.shrink();
        }),
      ),
    );
    final routes = newRoutes((_) {});
    expect(routes.containsKey('login'), isTrue);
    expect(routes['login']!(ctx), isA<ReferenceAccountScreen>());
    expect(routes.containsKey('account'), isFalse);
  });
}
