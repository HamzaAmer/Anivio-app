// Mia integration: backend contract, guest mode, spoiler states,
// confirm+undo, legacy AI cleanup, home greeting. No network: the
// backend is a MockClient, screens use FakeMiaRepo.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/app_state.dart' show miaGreetingLine;
import 'package:anivio/data/mia_legacy_cleanup.dart';
import 'package:anivio/data/mia_preferences.dart';
import 'package:anivio/data/mia_repository.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/screens/mia_reference.dart';
import 'package:anivio/screens/nav_args.dart';

import 'phase4_fakes.dart';

Widget _host(Widget child) =>
    MaterialApp(debugShowCheckedModeBanner: false, home: child);

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

Map<String, dynamic> _replyJson({
  String text = 'تمام',
  List<dynamic> cards = const [],
  List<dynamic> actions = const [],
  Map<String, dynamic> spoiler = const {
    'state': 'not_applicable',
    'medium': null,
    'cap': null,
    'effective_cap': null,
    'needs_progress': false,
  },
  bool guest = false,
}) => {
  'conversation_id': 'conv-1',
  'message_id': 'msg-1',
  'reply_text': text,
  'cards': cards,
  'actions': actions,
  'spoiler_state': spoiler,
  'needs_confirmation': false,
  'guest': guest,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('intent classification', () {
    test('story/personal/write/search/general', () {
      expect(miaIntentFor('شن صار في الحلقة 60؟'), 'story');
      expect(miaIntentFor('وين وصلت في مكتبتي؟'), 'personal');
      expect(miaIntentFor('ضيف Frieren لقائمتي'), 'write_action');
      expect(miaIntentFor('رشح لي أكشن قصير'), 'search');
      expect(miaIntentFor('شن هو الأنمي؟'), 'general');
    });
    test('reveal detection', () {
      expect(miaAsksReveal('اكشف الحرق لعند الحلقة 60'), isTrue);
      expect(miaRevealUpTo('اكشف الحرق لعند الحلقة 60'), 60);
      expect(miaAsksReveal('رشح لي شيء'), isFalse);
    });
  });

  group('repository contract', () {
    test('guest: no Authorization, no progress, no user_id', () async {
      Map<String, String>? headers;
      Map<String, dynamic>? body;
      final client = MockClient((req) async {
        headers = req.headers;
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(_replyJson(guest: true)),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final repo = MiaRepository(
        BackendClient(ApiClient(client: client)),
        tokenProvider: () async => null,
        signedIn: () => false,
        progressProvider: () async => const [
          MiaProgress(workId: '1', medium: 'anime', lastCompleted: 5),
        ],
      );
      final reply = await repo.chat('رشح لي أكشن');
      expect(reply.guest, isTrue);
      expect(headers!.containsKey('Authorization'), isFalse);
      expect(body!.containsKey('user_id'), isFalse);
      expect(body!.containsKey('progress'), isFalse);
      expect(body!['intent'], 'search');
    });

    test('signed in: JWT bearer + progress snapshot + context', () async {
      Map<String, String>? headers;
      Map<String, dynamic>? body;
      Uri? url;
      final client = MockClient((req) async {
        url = req.url;
        headers = req.headers;
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(
            _replyJson(
              spoiler: const {
                'state': 'protected',
                'medium': 'anime',
                'cap': 50,
                'effective_cap': 50,
                'needs_progress': false,
              },
            ),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final repo = MiaRepository(
        BackendClient(ApiClient(client: client)),
        tokenProvider: () async => 'jwt-token',
        signedIn: () => true,
        progressProvider: () async => const [
          MiaProgress(
            workId: '21',
            medium: 'anime',
            lastCompleted: 50,
            lastStarted: 51,
            inLibrary: true,
          ),
        ],
      );
      final reply = await repo.chat(
        'شن صار في One Piece؟',
        screenContext: const MiaScreenContext(
          workId: '21',
          medium: 'anime',
          titleEn: 'One Piece',
        ),
      );
      expect(url!.path, '/ai/chat');
      expect(headers!['Authorization'], 'Bearer jwt-token');
      expect(body!.containsKey('user_id'), isFalse);
      expect(body!['intent'], 'story');
      expect((body!['progress'] as List).single['last_completed'], 50);
      expect(body!['screen_context']['work_id'], '21');
      expect(reply.spoiler.protected, isTrue);
      expect(reply.spoiler.cap, 50);
    });

    test('snapshot cap is 100 and the discussed work rides first', () async {
      Map<String, dynamic>? body;
      final client = MockClient((req) async {
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode(_replyJson()),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final repo = MiaRepository(
        BackendClient(ApiClient(client: client)),
        tokenProvider: () async => 'jwt-token',
        signedIn: () => true,
        progressProvider: () async => [
          for (var i = 1; i <= 150; i++)
            MiaProgress(
              workId: '$i',
              medium: 'anime',
              lastCompleted: i,
              inLibrary: true,
            ),
        ],
      );
      await repo.chat(
        'شن صار؟',
        intent: 'story',
        screenContext: const MiaScreenContext(
          workId: '150',
          medium: 'anime',
          titleEn: 'Discussed',
        ),
      );
      final progress = body!['progress'] as List;
      expect(miaProgressSnapshotLimit, 100);
      expect(progress, hasLength(100));
      expect(
        progress.first['work_id'],
        '150',
        reason: 'the discussed work is never the one cut',
      );
      expect(progress.map((p) => p['work_id']), contains('99'));
      expect(progress.map((p) => p['work_id']), isNot(contains('100')));
    });

    test('backend Arabic error surfaces verbatim, no raw code shown', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'error': {
              'code': 'auth_not_configured',
              'message_ar': 'تسجيل الدخول مش مفعّل في الخدمة توا.',
              'retryable': false,
            },
          }),
          503,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      final repo = MiaRepository(
        BackendClient(ApiClient(client: client)),
        tokenProvider: () async => 'jwt',
        signedIn: () => true,
      );
      try {
        await repo.chat('رشح لي شيء');
        fail('expected MiaFailure');
      } on MiaFailure catch (f) {
        expect(f.messageAr, 'تسجيل الدخول مش مفعّل في الخدمة توا.');
        expect(f.messageAr, isNot(contains('503')));
        expect(f.retryable, isFalse);
      }
    });

    test('confirm action posts the token with JWT', () async {
      Map<String, dynamic>? body;
      final client = MockClient((req) async {
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'status': 'confirmed',
            'executed': false,
            'kind': 'add_to_library',
            'undo_token': 'undo-9',
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final repo = MiaRepository(
        BackendClient(ApiClient(client: client)),
        tokenProvider: () async => 'jwt',
        signedIn: () => true,
      );
      final r = await repo.confirmAction('tok-1');
      expect(body!['token'], 'tok-1');
      expect(r.undoToken, 'undo-9');
      expect(r.executed, isFalse);
    });
  });

  group('legacy cleanup', () {
    test('deletes saved key, settings and local chat', () async {
      FlutterSecureStorage.setMockInitialValues({
        'anivio_ai_key_v1': 'sk-old',
        'anivio_session_v1': 'keep-me',
      });
      SharedPreferences.setMockInitialValues({
        'ai_provider': 'openrouter',
        'ai_model': 'm',
        'ai_base': 'https://x',
        'ai_chat_v1': '[]',
        'my_list_v1': 'keep',
      });
      await MiaLegacyCleanup.run();
      const store = FlutterSecureStorage();
      expect(await store.read(key: 'anivio_ai_key_v1'), isNull);
      expect(await store.read(key: 'anivio_session_v1'), 'keep-me');
      final p = await SharedPreferences.getInstance();
      for (final k in MiaLegacyCleanup.prefsKeys) {
        expect(p.getString(k), isNull, reason: k);
      }
      expect(p.getString('my_list_v1'), 'keep');
    });
  });

  group('home greeting', () {
    test('varied greeting, no invented weather', () {
      expect(
        miaGreetingLine(now: DateTime(2026, 12, 16, 9)),
        isNotEmpty,
      );
      expect(
        miaGreetingLine(now: DateTime(2026, 12, 16, 21)),
        isNot(contains('جو')),
      );
    });
  });

  group('screen', () {
    testWidgets('taste: genre request from library, cards tappable', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      await myList.set(
        const ListEntry(
          id: 9001,
          manga: false,
          title: 'Library Action',
          cover: '',
          status: 'watching',
          genres: ['Action', 'Adventure'],
        ),
      );
      await myList.set(
        const ListEntry(
          id: 9002,
          manga: false,
          title: 'Library Action 2',
          cover: '',
          status: 'completed',
          genres: ['Action'],
        ),
      );
      addTearDown(() async {
        await myList.remove(9001);
        await myList.remove(9002);
      });
      DetailsArgs? opened;
      final repo = FakeMiaRepo(signedIn: true)
        ..structuredReply = const MiaReply(
          conversationId: 'c1',
          text: 'رشحت لك:',
          cards: [
            MiaCard(workId: '9001', medium: 'anime', titleEn: 'Library Action'),
            MiaCard(
              workId: '154587',
              medium: 'anime',
              titleEn: 'Frieren',
              subtitleAr: 'أنمي • 2023',
            ),
          ],
        );
      await t.pumpWidget(
        _host(
          ReferenceMiaScreen(
            onBack: () {},
            repo: repo,
            onOpenDetails: (a) => opened = a,
          ),
        ),
      );
      await t.pump();
      await t.ensureVisible(find.text('رشّح لي حسب ذوقي'));
      await t.pump();
      await t.tap(find.text('رشّح لي حسب ذوقي'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      // Bubble keeps the user's words; the sent request carries the
      // library's top genres so backend discovery can fire.
      expect(find.text('رشّح لي حسب ذوقي'), findsOneWidget);
      expect(repo.questions, ['رشح لي أنمي أكشن ومغامرة']);
      expect(repo.intents, ['search']);
      expect(repo.progressOverrides.single, isEmpty);
      // Already-in-library card filtered out, and said so.
      expect(find.byKey(const ValueKey('miaCard-9001')), findsNothing);
      expect(find.textContaining('وشلت منها'), findsOneWidget);
      expect(find.byKey(const ValueKey('miaCard-154587')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('miaCard-154587')));
      await t.pump();
      expect(opened?.id, 154587);
      expect(opened?.title, 'Frieren');
      expect(opened?.manga, isFalse);
    });

    testWidgets('protected answer shows cap chip', (t) async {
      _phone(t);
      final repo = FakeMiaRepo(signedIn: true)
        ..structuredReply = const MiaReply(
          conversationId: 'c1',
          text: 'لحد وين وصلت، الأمور هادية.',
          spoiler: MiaSpoiler(
            state: 'protected',
            medium: 'anime',
            cap: 50,
            effectiveCap: 50,
          ),
        );
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.enterText(find.byType(TextField).first, 'شن صار؟');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const ValueKey('miaSpoilerChip')), findsOneWidget);
      expect(find.textContaining('الحلقة 50'), findsOneWidget);
    });

    testWidgets('ask-first: no progress opens وين وصلت sheet', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      await myList.set(
        const ListEntry(
          id: 21,
          manga: false,
          title: 'One Piece',
          cover: '',
          status: 'planned',
        ),
      );
      final repo = FakeMiaRepo(signedIn: true)
        ..structuredReply = const MiaReply(
          conversationId: 'c1',
          text: 'وين وصلت فيه؟',
          spoiler: MiaSpoiler(state: 'needs_progress', needsProgress: true),
          needsConfirmation: true,
        );
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.enterText(find.byType(TextField).first, 'شن صار في One Piece؟');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('وين وصلت؟'), findsOneWidget);
      expect(find.byKey(const ValueKey('miaProgressSave')), findsOneWidget);
      await myList.remove(21);
    });

    testWidgets('reveal needs warning + confirmation, per answer', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      await myList.set(
        const ListEntry(
          id: 21,
          manga: false,
          title: 'One Piece',
          cover: '',
          status: 'watching',
        ),
      );
      final repo = FakeMiaRepo(signedIn: true)..reply = 'هذا اللي صار…';
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.enterText(
        find.byType(TextField).first,
        'اكشف الحرق في One Piece لعند الحلقة 60',
      );
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      // Warning first: nothing sent yet.
      expect(find.textContaining('بيكشف حرق'), findsOneWidget);
      expect(repo.questions, isEmpty);
      await t.tap(find.byKey(const ValueKey('miaRevealConfirm')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.questions, hasLength(1));
      expect(repo.reveals.single?.upTo, 60);
      expect(repo.reveals.single?.workId, '21');
      await myList.remove(21);
    });

    testWidgets('write action: confirm sheet, local apply, undo', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      final repo = FakeMiaRepo(signedIn: true)
        ..structuredReply = const MiaReply(
          conversationId: 'c1',
          text: 'نضيفه لقائمتك؟',
          cards: [
            MiaCard(workId: '154587', medium: 'anime', titleEn: 'Frieren'),
          ],
          actions: [
            MiaAction(
              kind: 'add_to_library',
              labelAr: 'ضيفه لقائمتي',
              workId: '154587',
              medium: 'anime',
              requiresConfirmation: true,
              confirmationToken: 'tok-1',
            ),
          ],
          needsConfirmation: true,
        );
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.enterText(find.byType(TextField).first, 'ضيف Frieren لقائمتي');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byKey(const ValueKey('miaAction-add_to_library')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('نضيفه لمكتبتك؟'), findsWidgets);
      expect(myList.of(154587), isNull); // not applied before confirm
      await t.tap(find.byKey(const ValueKey('miaWriteConfirm')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.confirmedTokens, ['tok-1']);
      expect(myList.of(154587)?.status, 'planned');
      expect(find.byKey(const ValueKey('miaUndo')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('miaUndo')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.confirmedTokens, ['tok-1', 'undo-1']);
      expect(myList.of(154587), isNull);
    });

    testWidgets('empty state matches approved preview elements', (t) async {
      _phone(t);
      final repo = FakeMiaRepo(signedIn: true);
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      // Header identity + spoiler status, hello, suggestion label/chips,
      // composer placeholder — all verbatim from anivio-mia-preview.
      expect(find.text('ميا'), findsOneWidget);
      expect(find.text('Mia'), findsOneWidget);
      expect(find.text('حماية الحرق مفعّلة'), findsWidgets);
      // User-named assistant (default Mia), bidi-isolated inline.
      expect(find.textContaining('أنا \u2068ميا\u2069'), findsOneWidget);
      expect(find.text('جرّب تسألني'), findsOneWidget);
      expect(find.text('لخّص لي وين وقفت'), findsOneWidget);
      expect(find.text('أكمل المانغا من وين وقف الأنمي'), findsOneWidget);
      expect(find.text('اسأل \u2068ميا\u2069 عن أنمي أو مانغا أو مانهوا…'), findsOneWidget);
      expect(find.byKey(const ValueKey('miaNewConversation')), findsOneWidget);
      expect(find.byKey(const ValueKey('miaMic')), findsOneWidget);
      expect(find.byKey(const ValueKey('miaSend')), findsOneWidget);
    });

    testWidgets('guest login action opens login', (t) async {
      _phone(t);
      var loginOpened = false;
      final repo = FakeMiaRepo()
        ..structuredReply = const MiaReply(
          conversationId: 'c1',
          text: 'الطلب هذا يحتاج حساب.',
          actions: [MiaAction(kind: 'login', labelAr: 'تسجيل الدخول')],
          guest: true,
        );
      await t.pumpWidget(
        _host(
          ReferenceMiaScreen(
            onBack: () {},
            repo: repo,
            onOpenLogin: () => loginOpened = true,
          ),
        ),
      );
      await t.pump();
      await t.enterText(find.byType(TextField).first, 'وين وصلت؟');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(find.byKey(const ValueKey('miaAction-login')));
      await t.pump();
      expect(loginOpened, isTrue);
    });
  });

  group('settings persistence + taste plan', () {
    test('settings round-trip through SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({});
      await const MiaSettings(
        style: MiaResponseStyle.detailed,
        useLibrary: false,
        allowReveal: false,
      ).save();
      final loaded = await MiaSettings.load();
      expect(loaded.style, MiaResponseStyle.detailed);
      expect(loaded.useLibrary, isFalse);
      expect(loaded.allowReveal, isFalse);
      SharedPreferences.setMockInitialValues({});
      final defaults = await MiaSettings.load();
      expect(defaults.style, MiaResponseStyle.balanced);
      expect(defaults.useLibrary, isTrue);
      expect(defaults.allowReveal, isTrue);
    });

    test('taste request detection', () {
      expect(miaIsTasteRequest('رشّح لي حسب ذوقي'), isTrue);
      expect(miaIsTasteRequest('اقترح لي شيء يناسب ذوقي'), isTrue);
      expect(miaIsTasteRequest('رشح لي أكشن'), isFalse);
      expect(miaIsTasteRequest('شن ذوقي في الأكل؟'), isFalse);
    });

    test('taste plan: top genres, dropped and unknown excluded', () {
      ListEntry e(
        int id,
        List<String> g, {
        String s = 'watching',
        bool m = false,
      }) => ListEntry(
        id: id,
        manga: m,
        title: 'T$id',
        cover: '',
        status: s,
        genres: g,
      );
      final plan = miaTastePlan([
        e(1, ['Action', 'Adventure']),
        e(2, ['Action', 'Ecchi']),
        e(3, ['Drama'], s: 'dropped'),
        e(4, ['Drama'], s: 'dropped'),
        e(5, ['Drama'], s: 'dropped'),
      ])!;
      expect(plan.genresAr, ['أكشن', 'مغامرة']);
      expect(plan.sentMessage, 'رشح لي أنمي أكشن ومغامرة');
      // Fantasy + Sci-Fi never pair (parser would drop Fantasy).
      final clash = miaTastePlan([
        e(1, ['Sci-Fi', 'Fantasy']),
        e(2, ['Sci-Fi', 'Fantasy']),
        e(3, ['Comedy']),
      ])!;
      expect(clash.genresAr, ['خيال علمي', 'كوميديا']);
      // Manga-dominant library asks for manga.
      final manga = miaTastePlan([
        e(1, ['Romance'], m: true, s: 'reading'),
        e(2, ['Romance'], m: true, s: 'reading'),
        e(3, ['Action']),
      ])!;
      expect(manga.sentMessage, 'رشح لي مانغا رومانسي وأكشن');
      // No signal: empty, genre-less, or unknown-genre-only library.
      expect(miaTastePlan(const []), isNull);
      expect(miaTastePlan([e(1, const [])]), isNull);
      expect(
        miaTastePlan([
          e(1, ['Ecchi', 'Mahou Shoujo']),
        ]),
        isNull,
      );
    });

    test(
      'repository: style instruction + fields, library/reveal gates',
      () async {
        Map<String, dynamic>? body;
        final client = MockClient((req) async {
          body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(_replyJson()),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        var progressPulled = false;
        final repo = MiaRepository(
          BackendClient(ApiClient(client: client)),
          tokenProvider: () async => 'jwt',
          signedIn: () => true,
          progressProvider: () async {
            progressPulled = true;
            return const [
              MiaProgress(workId: '1', medium: 'anime', lastCompleted: 5),
            ];
          },
        );
        // General + short style: instruction appended, fields ride,
        // library off pulls no snapshot, reveal off sends no reveal.
        await repo.chat(
          'شن هو الأنمي؟',
          style: MiaResponseStyle.short,
          useLibrary: false,
          allowReveal: false,
          reveal: const MiaReveal(workId: '1', medium: 'anime', upTo: 9),
        );
        expect(body!['message'], contains('مختصراً جداً'));
        expect(body!['response_style'], 'short');
        expect(body!['use_library'], isFalse);
        expect(body!['allow_reveal'], isFalse);
        expect(body!.containsKey('progress'), isFalse);
        expect(body!.containsKey('reveal'), isFalse);
        expect(progressPulled, isFalse);
        // Search stays clean so discovery/title parsing is untouched.
        await repo.chat('رشح لي أنمي أكشن', style: MiaResponseStyle.detailed);
        expect(body!['message'], 'رشح لي أنمي أكشن');
        expect(body!['response_style'], 'detailed');
        expect(progressPulled, isTrue);
        expect(body!.containsKey('progress'), isTrue);
      },
    );
  });

  group('settings + taste screen behaviour', () {
    testWidgets('settings sheet: real toggles, visible toast, effect', (
      t,
    ) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      final repo = FakeMiaRepo(signedIn: true);
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('miaSettings')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('إعدادات \u2068ميا\u2069'), findsOneWidget);
      // Style segment persists and confirms above the open sheet.
      await t.tap(find.text('مختصر'));
      await t.pump();
      expect(find.text('إعدادات \u2068ميا\u2069'), findsOneWidget);
      expect(find.textContaining('أسلوب الرد: مختصر'), findsOneWidget);
      var prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(MiaSettings.styleKey), 'short');
      // Library toggle persists.
      await t.tap(find.byKey(const ValueKey('miaSwitchLibrary')));
      await t.pump();
      expect(find.textContaining('ما عادش تبعث تقدمك'), findsOneWidget);
      prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(MiaSettings.useLibraryKey), isFalse);
      // Protection row explains (always-on) instead of toggling.
      await t.tap(find.byKey(const ValueKey('miaSwitchSpoilerGuard')));
      await t.pump();
      expect(find.textContaining('ثابتة ومفعّلة دائماً'), findsOneWidget);
      // Close the sheet (tap the scrim above it) and ask: the saved
      // style + library-off reach the request.
      await t.tapAt(const Offset(200, 60));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(find.byType(TextField).first, 'شن هو الأنمي؟');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.styles.single, MiaResponseStyle.short);
      expect(repo.useLibraryFlags.single, isFalse);
      expect(repo.progressOverrides.single, isEmpty);
    });

    testWidgets('guest settings honest; guest reveal never sent', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      final repo = FakeMiaRepo();
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('miaSettings')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('إجاباتك بلا حماية وانت ضيف'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('miaSwitchSpoilerGuard')));
      await t.pump();
      expect(find.textContaining('حماية الحرق تحتاج حساب'), findsOneWidget);
      await t.tapAt(const Offset(200, 60));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      await t.enterText(
        find.byType(TextField).first,
        'اكشف الحرق لعند الحلقة 60',
      );
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.questions, isEmpty);
      expect(
        find.textContaining('كشف الحرق وحمايته يحتاجوا حساب'),
        findsOneWidget,
      );
    });

    testWidgets('reveal off: never offered, text request refused locally', (
      t,
    ) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({
        MiaSettings.allowRevealKey: false,
      });
      final repo = FakeMiaRepo(signedIn: true)
        ..structuredReply = const MiaReply(
          conversationId: 'c1',
          text: 'لحد وين وصلت، الأمور هادية.',
          actions: [
            MiaAction(
              kind: 'reveal_spoiler',
              labelAr: 'اكشف الحرق',
              workId: '21',
              medium: 'anime',
              position: 60,
            ),
          ],
        );
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.enterText(find.byType(TextField).first, 'شن صار؟');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(
        find.byKey(const ValueKey('miaAction-reveal_spoiler')),
        findsNothing,
      );
      await t.enterText(
        find.byType(TextField).first,
        'اكشف الحرق لعند الحلقة 60',
      );
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.questions, hasLength(1));
      expect(find.textContaining('كشف الحرق مقفول'), findsOneWidget);
      expect(find.textContaining('بيكشف حرق'), findsNothing);
    });

    testWidgets('taste with empty library asks honestly, sends nothing', (
      t,
    ) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      expect(myList.count, 0);
      final repo = FakeMiaRepo(signedIn: true);
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.tap(find.text('رشّح لي حسب ذوقي'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.questions, isEmpty);
      expect(find.textContaining('مكتبتك فاضية'), findsOneWidget);
    });

    testWidgets('taste retries broader when all cards already in library', (
      t,
    ) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      await myList.set(
        const ListEntry(
          id: 9004,
          manga: false,
          title: 'Owned Action',
          cover: '',
          status: 'watching',
          genres: ['Action', 'Adventure'],
        ),
      );
      addTearDown(() => myList.remove(9004));
      final repo = FakeMiaRepo(signedIn: true)
        ..replyQueue.addAll(const [
          MiaReply(
            conversationId: 'c1',
            text: 'رشحت لك:',
            cards: [
              MiaCard(workId: '9004', medium: 'anime', titleEn: 'Owned Action'),
            ],
          ),
          MiaReply(
            conversationId: 'c1',
            text: 'رشحت لك:',
            cards: [
              MiaCard(workId: '154587', medium: 'anime', titleEn: 'Frieren'),
            ],
          ),
        ]);
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.ensureVisible(find.text('رشّح لي حسب ذوقي'));
      await t.pump();
      await t.tap(find.text('رشّح لي حسب ذوقي'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.questions, ['رشح لي أنمي أكشن ومغامرة', 'رشح لي أنمي أكشن']);
      expect(find.byKey(const ValueKey('miaCard-154587')), findsOneWidget);
      expect(find.byKey(const ValueKey('miaCard-9004')), findsNothing);
    });

    testWidgets('taste with library use off is refused honestly', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({
        MiaSettings.useLibraryKey: false,
      });
      await myList.set(
        const ListEntry(
          id: 9003,
          manga: false,
          title: 'Library Drama',
          cover: '',
          status: 'watching',
          genres: ['Drama'],
        ),
      );
      addTearDown(() => myList.remove(9003));
      final repo = FakeMiaRepo(signedIn: true);
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.tap(find.text('رشّح لي حسب ذوقي'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.questions, isEmpty);
      expect(
        find.textContaining('استخدام المكتبة والتقدم مقفول'),
        findsOneWidget,
      );
    });
  });
}
