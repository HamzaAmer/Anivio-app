// Phase 1 wiring: the Supabase client's new auth calls (request shape, no
// network), error classification, and the settings/profile screens driven
// by a fake gateway.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/app_state.dart' show userTick;
import 'package:anivio/data/auth_gateway.dart';
import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:anivio/screens/account_settings_reference.dart';
import 'package:anivio/screens/profile_reference.dart';
import 'package:anivio/data/import/import_job.dart';
import 'package:anivio/data/import/import_models.dart';
import 'package:anivio/data/import/import_store.dart';

import 'fake_auth.dart';
import 'phase3_fakes.dart';

String _tok() => jsonEncode({
  'access_token': 'A1',
  'refresh_token': 'R1',
  'user': {'id': 'u1', 'email': 'a@b.c'},
});

SupabaseClient _client(MockClient httpClient) =>
    SupabaseClient(client: httpClient, url: 'https://x.test', anonKey: 'k');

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
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  group('client auth calls', () {
    setUp(() => FlutterSecureStorage.setMockInitialValues({}));

    test(
      'sign-up asks for the app redirect and reports confirmation pending',
      () async {
        late http.Request seen;
        final sb = _client(
          MockClient((req) async {
            seen = req;
            return http.Response(
              jsonEncode({
                'id': 'u1',
                'email': 'a@b.c',
                'identities': [
                  {'provider': 'email'},
                ],
              }),
              200,
            );
          }),
        );
        final signedIn = await sb.signUp(
          'a@b.c',
          'secret123',
          displayName: 'حمزة',
        );
        expect(signedIn, isFalse);
        expect(sb.signedIn, isFalse);
        expect(seen.url.path, '/auth/v1/signup');
        expect(
          seen.url.queryParameters['redirect_to'],
          'anivio://login-callback',
        );
        expect(jsonDecode(seen.body)['data'], {'display_name': 'حمزة'});
        // PKCE: the confirmation link returns a code that only
        // exchanges with this device's verifier.
        expect(jsonDecode(seen.body)['code_challenge'], isNotEmpty);
        expect(jsonDecode(seen.body)['code_challenge_method'], 's256');
      },
    );

    test('verifyOtp posts the recovery code and signs in', () async {
      late http.Request seen;
      final sb = _client(
        MockClient((req) async {
          seen = req;
          return http.Response(_tok(), 200);
        }),
      );
      await sb.verifyOtp('a@b.c', '123456');
      expect(seen.url.path, '/auth/v1/verify');
      expect(jsonDecode(seen.body), {
        'type': 'recovery',
        'email': 'a@b.c',
        'token': '123456',
      });
      expect(sb.signedIn, isTrue);
    });

    test(
      'renamed display name survives a restart via the session cache',
      () async {
        // Sign in, rename, then a brand-new client (app restart) restores
        // the saved session: the new name must be there synchronously,
        // before any currentUser() round-trip.
        final sb = _client(
          MockClient((req) async {
            if (req.url.path == '/auth/v1/token') {
              return http.Response(_tok(), 200);
            }
            if (req.method == 'PUT') {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'id': 'u1',
                    'email': 'a@b.c',
                    'user_metadata': {'display_name': 'الاسم الجديد'},
                  }),
                ),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response('{}', 200);
          }),
        );
        await sb.signIn('a@b.c', 'secret123');
        expect(await sb.updateDisplayName('الاسم الجديد'), 'الاسم الجديد');
        expect(sb.session?.displayName, 'الاسم الجديد');
        // Let the fire-and-forget session save land.
        await Future<void>.delayed(Duration.zero);

        final restarted = _client(
          MockClient((req) async => http.Response(_tok(), 200)),
        );
        expect(await restarted.restore(), isTrue);
        expect(restarted.session?.displayName, 'الاسم الجديد');
      },
    );

    test('resend posts the type and the app redirect', () async {
      late http.Request seen;
      final sb = _client(
        MockClient((req) async {
          seen = req;
          return http.Response('{}', 200);
        }),
      );
      await sb.resend('a@b.c', type: 'email_change');
      expect(seen.url.path, '/auth/v1/resend');
      expect(
        seen.url.queryParameters['redirect_to'],
        'anivio://login-callback',
      );
      final body = jsonDecode(seen.body) as Map;
      expect(body['type'], 'email_change');
      expect(body['email'], 'a@b.c');
      expect(body['code_challenge'], isNotEmpty);
      expect(body['code_challenge_method'], 's256');
    });

    test(
      'updateEmail returns the pending address; currentUser parses it',
      () async {
        final sb = _client(
          MockClient((req) async {
            if (req.method == 'PUT') {
              return http.Response(
                jsonEncode({
                  'id': 'u1',
                  'email': 'a@b.c',
                  'new_email': 'n@b.c',
                }),
                200,
              );
            }
            if (req.url.path.endsWith('/user')) {
              return http.Response.bytes(
                utf8.encode(
                  jsonEncode({
                    'id': 'u1',
                    'email': 'a@b.c',
                    'new_email': 'n@b.c',
                    'email_confirmed_at': '2026-01-01T00:00:00Z',
                    'user_metadata': {'display_name': 'حمزة'},
                  }),
                ),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            return http.Response(_tok(), 200);
          }),
        );
        await sb.signIn('a@b.c', 'pw');
        expect(await sb.updateEmail('n@b.c'), 'n@b.c');
        final user = await sb.currentUser();
        expect(user?.newEmail, 'n@b.c');
        expect(user?.emailConfirmed, isTrue);
        expect(user?.displayName, 'حمزة');
      },
    );

    test(
      'deleteAccount calls the RPC and clears the session only on success',
      () async {
        var rpcCalls = 0;
        var rpcOk = false;
        final sb = _client(
          MockClient((req) async {
            if (req.url.path.endsWith('/rpc/delete_account_now')) {
              rpcCalls++;
              return rpcOk
                  ? http.Response('null', 200)
                  : http.Response(
                      '{"code":"PGRST202","message":"function not found"}',
                      404,
                    );
            }
            return http.Response(_tok(), 200);
          }),
        );
        await sb.signIn('a@b.c', 'pw');
        // The migration does not exist yet: the call must fail honestly and
        // the session must survive.
        await expectLater(sb.deleteAccount(), throwsA(isA<ApiException>()));
        expect(sb.signedIn, isTrue);
        rpcOk = true;
        await sb.deleteAccount();
        expect(rpcCalls, 2);
        expect(sb.signedIn, isFalse);
      },
    );

    test(
      'deleteAccount continues when Storage reports the avatar missing '
      'as HTTP 400 with statusCode 404 in the body',
      () async {
        var rpcCalls = 0;
        var storageStatus = 400;
        final sb = _client(
          MockClient((req) async {
            if (req.url.path.contains('/storage/v1/object/avatars/')) {
              return storageStatus == 400
                  ? http.Response(
                      '{"statusCode":"404","error":"not_found",'
                      '"message":"Object not found"}',
                      400,
                    )
                  : http.Response('{"message":"boom"}', storageStatus);
            }
            if (req.url.path.endsWith('/rpc/delete_account_now')) {
              rpcCalls++;
              return http.Response('null', 200);
            }
            return http.Response(_tok(), 200);
          }),
        );
        await sb.signIn('a@b.c', 'pw');
        // No avatar: deletion must still reach the RPC.
        await sb.deleteAccount();
        expect(rpcCalls, 1);
        expect(sb.signedIn, isFalse);

        // A real storage failure still aborts before the RPC.
        await sb.signIn('a@b.c', 'pw');
        storageStatus = 500;
        await expectLater(sb.deleteAccount(), throwsA(isA<ApiException>()));
        expect(rpcCalls, 1);
        expect(sb.signedIn, isTrue);
      },
    );

    test('gateway delete verifies the password before the RPC', () async {
      final paths = <String>[];
      final sb = _client(
        MockClient((req) async {
          paths.add(req.url.path);
          if (req.url.path.endsWith('/token')) {
            final pw = jsonDecode(req.body)['password'];
            return pw == 'right'
                ? http.Response(_tok(), 200)
                : http.Response('{"msg":"Invalid login credentials"}', 400);
          }
          return http.Response('null', 200);
        }),
      );
      await sb.signIn('a@b.c', 'right');
      final gateway = SupabaseAuthGateway(sb);
      await expectLater(
        gateway.deleteAccount(password: 'wrong'),
        throwsA(isA<ApiException>()),
      );
      expect(paths.where((p) => p.contains('rpc')), isEmpty);
      await gateway.deleteAccount(password: 'right');
      expect(paths.where((p) => p.contains('rpc')), hasLength(1));
    });

    test(
      'fragment links never sign in; recovery returns a PKCE code',
      () async {
        final sb = _client(
          MockClient(
            (_) async => http.Response('{"id":"user-1","email":"a@b.c"}', 200),
          ),
        );
        expect(
          await sb.completeFragmentSession(
            Uri.parse(
              'anivio://login-callback#access_token=x&refresh_token=y&type=signup',
            ),
          ),
          isFalse,
        );
        expect(sb.signedIn, isFalse);

        // Recovery request carries a PKCE challenge; the returning
        // code exchanges with the stored verifier and reports its
        // purpose so the app opens the new-password screen.
        final seen = <http.Request>[];
        final sb2 = _client(
          MockClient((req) async {
            seen.add(req);
            return http.Response(_tok(), 200);
          }),
        );
        await sb2.requestPasswordReset('a@b.c');
        expect(seen.first.url.path, '/auth/v1/recover');
        expect(jsonDecode(seen.first.body)['code_challenge'], isNotEmpty);
        expect(
          await sb2.completeOAuth(
            Uri.parse('anivio://login-callback?code=abc'),
          ),
          isTrue,
        );
        expect(sb2.signedIn, isTrue);
        expect(sb2.lastPkcePurpose, 'recovery');
        final exchange = jsonDecode(seen.last.body) as Map;
        expect(exchange['auth_code'], 'abc');
        expect(exchange['code_verifier'], isNotEmpty);
      },
    );

    test('repeat signup with empty identities is already-registered', () async {
      final sb = _client(
        MockClient(
          (_) async =>
              http.Response('{"id":"u1","email":"a@b.c","identities":[]}', 200),
        ),
      );
      await expectLater(
        sb.signUp('a@b.c', 'Password1'),
        throwsA(
          isA<ApiException>().having(
            (e) => classifyAuthError(e, configured: true),
            'kind',
            AuthErrorKind.alreadyRegistered,
          ),
        ),
      );
      expect(sb.signedIn, isFalse);
    });

    test('new error kinds classify and every kind has an Arabic line', () {
      expect(
        classifyAuthError(
          ApiException('User already registered', status: 422),
          configured: true,
        ),
        AuthErrorKind.alreadyRegistered,
      );
      expect(
        classifyAuthError(
          ApiException('Password should be at least 6 characters', status: 422),
          configured: true,
        ),
        AuthErrorKind.weakPassword,
      );
      expect(
        classifyAuthError(
          ApiException('over_email_send_rate_limit', status: 429),
          configured: true,
        ),
        AuthErrorKind.rateLimited,
      );
      expect(
        classifyAuthError(ApiException('not signed in'), configured: true),
        AuthErrorKind.notSignedIn,
      );
      // GoTrue error_code decides even when the message is generic.
      expect(
        classifyAuthError(
          ApiException(
            'Email address is invalid',
            status: 400,
            code: 'email_address_invalid',
          ),
          configured: true,
        ),
        AuthErrorKind.invalidEmail,
      );
      expect(
        classifyAuthError(
          ApiException(
            'slow down',
            status: 429,
            code: 'over_email_send_rate_limit',
          ),
          configured: true,
        ),
        AuthErrorKind.rateLimited,
      );
      for (final kind in AuthErrorKind.values) {
        expect(authErrorMessageAr(kind), isNotEmpty);
      }
    });
  });

  group('account settings sheets', () {
    Future<FakeAuthGateway> boot(
      WidgetTester t,
      FakeAuthGateway auth, {
      FakeImporter? importer,
    }) async {
      t.view.physicalSize = const Size(402, 1200);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceAccountSettingsScreen(
            auth: auth,
            importer: importer ?? FakeImporter(),
            job: ImportJob(),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      return auth;
    }

    FakeAuthGateway signedIn() => FakeAuthGateway()
      ..signedIn = true
      ..email = 'hamza@example.com'
      ..usernameValue = 'hamza'
      ..user = const AuthUser(
        id: 'u1',
        email: 'hamza@example.com',
        emailConfirmed: true,
      );

    testWidgets('the card shows the real email and username', (t) async {
      await boot(t, signedIn());
      expect(find.text('hamza@example.com'), findsWidgets);
      expect(find.text('@hamza'), findsWidgets);
      expect(find.text('hamza@anivio.app'), findsNothing);
    });

    testWidgets('edit name saves to the profile and the card reflects it', (
      t,
    ) async {
      final auth = signedIn()
        ..user = const AuthUser(
          id: 'u1',
          email: 'hamza@example.com',
          emailConfirmed: true,
          displayName: 'testuser',
        );
      await boot(t, auth);
      expect(find.text('testuser'), findsWidgets);
      await t.tap(find.text('تعديل الاسم'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      // Prefilled with the current name; saving it unchanged is refused.
      await t.enterText(find.byType(TextField).last, 'testuse');
      await t.enterText(find.byType(TextField).last, 'testuser');
      await t.pump();
      expect(find.text('هذا اسمك الحالي أصلاً'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'حمزة الرابطي');
      await t.pump();
      expect(find.text('جاهز للحفظ'), findsOneWidget);
      final tickBefore = userTick.value;
      await t.tap(find.text('حفظ الاسم'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(auth.calls, contains('updateDisplayName:حمزة الرابطي'));
      // Profile/greeting surfaces re-read the name on userTick.
      expect(userTick.value, greaterThan(tickBefore));
      expect(find.text('تم حفظ اسمك'), findsOneWidget);
      // The account card and the row show the new name immediately.
      expect(find.text('حمزة الرابطي'), findsWidgets);
      expect(find.text('testuser'), findsNothing);
    });

    testWidgets('a failed name save stays in the sheet and says so', (t) async {
      final auth = signedIn()..updateDisplayNameError = ApiException('offline');
      await boot(t, auth);
      await t.tap(find.text('تعديل الاسم'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(find.byType(TextField).last, 'حمزة');
      await t.pump();
      await t.tap(find.text('حفظ الاسم'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('حفظ الاسم'), findsOneWidget);
      expect(find.text('تم حفظ اسمك'), findsNothing);
    });

    testWidgets('sync sheet shows the shared connected state and fields type', (
      t,
    ) async {
      // Connected on the external sync surface: the shared store
      // says so, and this sheet must show it too.
      final importer = FakeImporter()
        ..slayerConfigured = true
        ..witcherConfigured = true
        ..connections[ImportProvider.animeCloud] = ImportConnection(
          provider: ImportProvider.animeCloud,
          connected: true,
          displayName: 'hamza@example.com',
          lastImportAt: DateTime.now().subtract(const Duration(hours: 2)),
          lastImportTitles: 346,
          lastImportEpisodes: 5200,
        );
      await boot(t, signedIn(), importer: importer);
      expect(find.text('1 متصل من 3'), findsOneWidget);
      await t.tap(find.text('الحسابات والمزامنة'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      // Cloud card: connected, who, when, how much — no login form.
      await t.tap(find.text('أنمي كلاود'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('حسابك مربوط بـ hamza@example.com'),
        findsOneWidget,
      );
      expect(find.textContaining('استُورد 346 عملًا'), findsOneWidget);
      expect(find.text('مزامنة الآن'), findsOneWidget);
      expect(find.text('قطع الربط'), findsOneWidget);

      // Slayer card: fields are real and typeable, email-labelled.
      await t.ensureVisible(find.text('أنمي سلاير'));
      await t.pump();
      await t.tap(find.text('أنمي سلاير'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('حسابك في سلاير مربوط بجوجل؟'),
        findsOneWidget,
      );
      final fields = find.byType(TextField);
      await t.ensureVisible(fields.last);
      await t.pump();
      // The whole field is tappable, not just its text line: a tap
      // on the email field's top edge focuses it (keyboard up).
      final emailField = fields.at(fields.evaluate().length - 2);
      await t.ensureVisible(emailField);
      await t.pump();
      final rect = t.getRect(emailField);
      await t.tapAt(Offset(rect.left + 24, rect.top + 3));
      await t.pump();
      expect(t.testTextInput.isVisible, isTrue);
      await t.enterText(
        fields.at(fields.evaluate().length - 2),
        'hamza@example.com',
      );
      await t.enterText(fields.last, 'secret');
      await t.pump();
      expect(find.text('hamza@example.com'), findsWidgets);
      // Draft survives closing and reopening the card.
      await t.ensureVisible(find.text('أنمي سلاير'));
      await t.pump();
      await t.tap(find.text('أنمي سلاير'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.tap(find.text('أنمي سلاير'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('hamza@example.com'), findsWidgets);
    });

    testWidgets('username availability is the server word, then it saves', (
      t,
    ) async {
      final auth = await boot(t, signedIn());
      await t.tap(find.text('اسم المستخدم'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(find.byType(TextField).last, 'hamzah2');
      await t.pump();
      // Availability check is debounced 400ms.
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('@hamzah2 متاح'), findsOneWidget);
      await t.tap(find.text('حفظ اسم المستخدم'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(auth.calls, contains('setUsername:hamzah2'));
      expect(find.text('صار اسمك @hamzah2'), findsOneWidget);
    });

    testWidgets('a taken username cannot be saved', (t) async {
      final auth = signedIn()..usernameAvailableValue = false;
      await boot(t, auth);
      await t.tap(find.text('اسم المستخدم'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(find.byType(TextField).last, 'someone');
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('هذا الاسم مستخدم — جرّب غيره'), findsOneWidget);
    });

    testWidgets('email change sends the confirmation and shows pending', (
      t,
    ) async {
      final auth = await boot(t, signedIn());
      await t.tap(find.text('تغيير البريد'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(find.byType(TextField).last, 'new@example.com');
      await t.pump();
      await t.tap(find.text('إرسال رابط التأكيد'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(auth.calls, contains('updateEmail:new@example.com'));
      expect(find.text('تحقق من بريدك'), findsOneWidget);
      // Confirming before the link is opened does not fake it.
      auth.user = const AuthUser(
        id: 'u1',
        email: 'hamza@example.com',
        newEmail: 'new@example.com',
        emailConfirmed: true,
      );
      // Let the first toast expire so it cannot sit over the button.
      await t.pump(const Duration(milliseconds: 2700));
      await t.ensureVisible(find.text('تأكيد البريد الآن'));
      await t.pump();
      await t.tap(find.text('تأكيد البريد الآن'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('ما تأكدش البريد بعد'), findsOneWidget);
    });

    testWidgets('a wrong current password changes nothing', (t) async {
      final auth = signedIn()
        ..signInError = ApiException('Invalid login credentials', status: 400);
      await boot(t, auth);
      await t.tap(find.text('تغيير كلمة السر'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      final fields = find.byType(TextField);
      await t.enterText(fields.at(fields.evaluate().length - 3), 'wrong123');
      await t.enterText(fields.at(fields.evaluate().length - 2), 'Secret123!');
      await t.enterText(fields.at(fields.evaluate().length - 1), 'Secret123!');
      await t.pump();
      await t.tap(find.text('حفظ كلمة السر الجديدة'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('كلمة السر الحالية مش صحيحة'), findsOneWidget);
      expect(auth.calls.where((c) => c == 'updatePassword'), isEmpty);
    });

    testWidgets('logout signs out and shows the end state', (t) async {
      final auth = await boot(t, signedIn());
      await t.tap(find.text('تسجيل الخروج').first);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      final hold = await t.startGesture(
        t.getCenter(find.text('تسجيل الخروج').last),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 2300));
      await t.pump(const Duration(milliseconds: 1000));
      await hold.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(auth.calls, contains('signOut'));
      expect(find.text('سجلت خروجك'), findsOneWidget);
    });

    testWidgets('a failed delete stays in the sheet and says so', (t) async {
      final auth = signedIn()
        ..deleteError = ApiException('function not found', status: 404);
      await boot(t, auth);
      await t.ensureVisible(find.text('حذف الحساب'));
      await t.pump();
      await t.tap(find.text('حذف الحساب'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(find.byType(TextField).first, 'حذف');
      // Email accounts must also prove the password.
      await t.enterText(find.byType(TextField).last, 'secret-pass');
      await t.pump();
      final hold = await t.startGesture(
        t.getCenter(find.text('حذف حسابي نهائياً')),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 2300));
      await t.pump(const Duration(milliseconds: 1000));
      await hold.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('ما تمّش الحذف'), findsOneWidget);
      expect(find.text('تم حذف حسابك'), findsNothing);
    });
  });

  group('more tab session state', () {
    Future<void> boot(
      WidgetTester t,
      FakeAuthGateway auth, {
      VoidCallback? onOpenLogin,
    }) async {
      t.view.physicalSize = const Size(402, 1200);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceProfileScreen(
            auth: auth,
            importer: FakeImporter(),
            onOpenLogin: onOpenLogin,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('signed out: the card and row offer sign-in', (t) async {
      var opened = 0;
      await boot(t, FakeAuthGateway(), onOpenLogin: () => opened++);
      expect(find.text('سجّل دخولك'), findsOneWidget);
      expect(find.text('تسجيل الخروج'), findsNothing);
      await t.ensureVisible(find.text('تسجيل الدخول').last);
      await t.pump();
      await t.tap(find.text('تسجيل الدخول').last);
      await t.pump();
      expect(opened, 1);
    });

    testWidgets('signed in: real email shows and logout works', (t) async {
      final auth = FakeAuthGateway()
        ..signedIn = true
        ..email = 'hamza@example.com'
        ..user = const AuthUser(
          id: 'u1',
          email: 'hamza@example.com',
          emailConfirmed: true,
          displayName: 'حمزة',
        );
      await boot(t, auth);
      expect(find.text('hamza@example.com'), findsWidgets);
      await t.ensureVisible(find.text('تسجيل الخروج'));
      await t.pump();
      // A plain tap only opens the Hold sheet; signing out needs
      // the full hold.
      await t.tap(find.text('تسجيل الخروج'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(auth.calls, isNot(contains('signOut')));
      final hold = await t.startGesture(
        t.getCenter(find.text('تسجيل الخروج').last),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 2600));
      await t.pump(const Duration(milliseconds: 1500));
      await hold.up();
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(auth.calls, contains('signOut'));
      expect(find.text('سجّل دخولك'), findsOneWidget);
    });
  });
}
