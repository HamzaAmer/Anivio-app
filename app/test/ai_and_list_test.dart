// Personal list + API error surface + login strings. The old
// user-API-key AI tests are gone with that AI (Mia replaced it;
// see mia_test.dart).
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/l10n/strings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('API client surfaces the server error detail', () async {
    final client = MockClient(
      (req) async => http.Response('{"error": {"message": "nope"}}', 401),
    );
    try {
      await ApiClient(client: client).postJson('https://example.test/x', {});
      fail('expected an ApiException');
    } on ApiException catch (e) {
      expect(e.status, 401);
      expect(e.message, contains('nope'));
    }
  });

  test('API client parses the Mia structured error', () async {
    final client = MockClient(
      (req) async => http.Response(
        '{"error": {"code": "login_required", "message_ar": "يحتاج تسجيل دخول", "retryable": false}}',
        401,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ),
    );
    try {
      await ApiClient(client: client)
          .postJson('https://example.test/ai/chat', {});
      fail('expected an ApiException');
    } on ApiException catch (e) {
      expect(e.code, 'login_required');
      expect(e.messageAr, 'يحتاج تسجيل دخول');
      expect(e.retryable, isFalse);
    }
  });

  test('login strings exist in AR and EN; old AI setup strings are gone', () {
    const keys = [
      'loginInvalidInput',
      'loginNotConfigured',
      'loginEmailNotConfirmed',
      'loginWrongCredentials',
      'loginOffline',
      'loginUnknown',
      'loginConfirmEmail',
      'loginGoogleFail',
      'loginGoogleOffline',
      'authNotConfigured',
      'authNotSignedIn',
      'authSignedIn',
      'authSignedInAs',
      'authRestored',
      'authSessionExpired',
    ];
    for (final k in keys) {
      expect(Strings(const Locale('ar')).t(k), isNot(k), reason: 'ar $k');
      expect(Strings(const Locale('en')).t(k), isNot(k), reason: 'en $k');
    }
    for (final k in ['aiSetupTitle', 'aiKeyHint', 'aiErrUnauthorized']) {
      expect(Strings(const Locale('ar')).t(k), k, reason: 'gone ar $k');
      expect(Strings(const Locale('en')).t(k), k, reason: 'gone en $k');
    }
  });

  test('personal list: add, change status, persist, remove', () async {
    SharedPreferences.setMockInitialValues({});
    final l = MyList();
    await l.set(
      const ListEntry(
        id: 1,
        manga: false,
        title: 'A',
        cover: 'x',
        status: 'planned',
      ),
    );
    await l.set(
      const ListEntry(
        id: 2,
        manga: true,
        title: 'B',
        cover: 'y',
        status: 'reading',
      ),
    );
    await l.set(
      const ListEntry(
        id: 1,
        manga: false,
        title: 'A',
        cover: 'x',
        status: 'watching',
      ),
    );
    expect(l.withStatus('watching').map((e) => e.id), [1]);
    expect(l.withStatus('planned'), isEmpty);
    final again = MyList();
    await again.load();
    expect(again.count, 2);
    expect(again.of(2)!.status, 'reading');
    await again.remove(2);
    expect(again.of(2), isNull);
    expect(MyList.statusesFor(manga: true).first, 'reading');
    expect(MyList.statusesFor(manga: false).first, 'watching');
  });
}
