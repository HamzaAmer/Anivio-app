// Batch 1 (2026-12-22): critical account/privacy fixes from the
// full audit items 1-8 — author names never from email, private
// rooms filtered server-side, per-account local data, guest bug
// reports delivered after sign-in, delete password required.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/account_scope.dart';
import 'package:anivio/data/bug_report.dart';
import 'package:anivio/data/import/import_models.dart';
import 'package:anivio/data/mia_preferences.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/community_repository.dart';
import 'package:anivio/data/repositories/rooms_repository.dart';
import 'package:anivio/data/subtitle_addons/subtitle_addon_models.dart';
import 'package:anivio/data/subtitle_addons/subtitle_addon_store.dart';
import 'package:anivio/data/supabase/supabase_client.dart';
import 'package:anivio/screens/delete_account_reference.dart';

SupabaseClient _sb(MockClient client, {String? displayName}) {
  final sb = SupabaseClient(
    client: client,
    url: 'https://x.test',
    anonKey: 'k',
    persist: false,
  );
  sb.session = AuthSession(
    accessToken: 'tok',
    refreshToken: 'ref',
    userId: 'me',
    email: 'secret.person@example.com',
    displayName: displayName,
  );
  return sb;
}

class _Sink implements BugReportSink {
  bool signedInFlag = false;
  final rows = <Map<String, dynamic>>[];
  @override
  bool get signedIn => signedInFlag;
  @override
  String get me => signedInFlag ? 'user-1' : '';
  @override
  Future<void> insert(Map<String, dynamic> row) async => rows.add(row);
}

void main() {
  group('author name never from email', () {
    test('post/reply/message use مستخدم without a display name', () async {
      final bodies = <Map<String, dynamic>>[];
      final client = MockClient((req) async {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        return http.Response('[]', 201);
      });
      await CommunityRepository(_sb(client)).createPost('مرحباً');
      await CommunityRepository(_sb(client)).addReply('p1', 'رد');
      await RoomsRepository(
        _sb(client),
      ).sendMessage('r1', 'سلام', episode: 1);
      for (final b in bodies) {
        expect(b['author_name'], 'مستخدم');
        expect('${b['author_name']}', isNot(contains('secret')));
      }
    });

    test('display name wins when present', () async {
      Map<String, dynamic>? body;
      final client = MockClient((req) async {
        body = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response('[]', 201);
      });
      await CommunityRepository(
        _sb(client, displayName: 'سارة'),
      ).createPost('مرحباً');
      expect(body?['author_name'], 'سارة');
    });
  });

  group('private rooms filtered server-side', () {
    test('list query asks only public/own, joined fetched by id', () async {
      final urls = <String>[];
      final client = MockClient((req) async {
        urls.add(req.url.toString());
        if (req.url.path.endsWith('/room_members')) {
          return http.Response(
            jsonEncode([
              {'room_id': 'priv1'},
            ]),
            200,
          );
        }
        if (req.url.query.contains('priv1')) {
          return http.Response.bytes(
            utf8.encode(jsonEncode([
              {
                'id': 'priv1',
                'host_id': 'other',
                'title': 'خاصة',
                'media_title': 'X',
                'episode': 1,
                'code': 'PRVABC123',
                'playing': false,
                'position_seconds': 0,
                'playback_updated_at': '2026-12-22T00:00:00Z',
                'created_at': '2026-12-22T00:00:00Z',
                'is_public': false,
                'room_members': [
                  {'user_id': 'me'},
                ],
              },
            ])),
            200,
          );
        }
        return http.Response('[]', 200);
      });
      final rooms = await RoomsRepository(_sb(client)).rooms();
      expect(rooms.map((r) => r.id), ['priv1']);
      expect(rooms.single.joined, isTrue);
      final listUrl = urls.firstWhere((u) => u.contains('/rooms?'));
      expect(
        Uri.decodeComponent(listUrl),
        contains('or=(is_public.eq.true,host_id.eq.me)'),
      );
    });
  });

  group('per-account local data', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));
    tearDown(() => AccountScope.userId = null);

    test('subtitle addons do not cross accounts', () async {
      final store = SubtitleAddonStore.sharedPreferences();
      AccountScope.userId = 'a';
      await store.install(
        InstalledSubtitleAddon(
          manifestUrl: 'https://example.com/manifest.json',
          manifest: const AddonManifest(
            id: 'x',
            name: 'X',
            version: '1.0.0',
            resources: [AddonResource(name: 'subtitles')],
            types: ['movie'],
          ),
          installedAt: DateTime(2026, 12, 22),
        ),
      );
      expect(await store.load(), hasLength(1));
      AccountScope.userId = 'b';
      expect(await store.load(), isEmpty);
      AccountScope.userId = 'a';
      expect(await store.load(), hasLength(1));
    });

    test('mia settings and season reminders are scoped', () async {
      AccountScope.userId = 'a';
      await const MiaSettings(style: MiaResponseStyle.short).save();
      Prefs.seasonReminders = {42};
      await SharedPreferences.getInstance().then(
        (p) => p.setStringList(
          AccountScope.key('pref_season_reminders'),
          ['42'],
        ),
      );
      AccountScope.userId = 'b';
      expect((await MiaSettings.load()).style, MiaResponseStyle.balanced);
      await Prefs.reloadSeasonReminders();
      expect(Prefs.seasonReminders, isEmpty);
      AccountScope.userId = 'a';
      expect((await MiaSettings.load()).style, MiaResponseStyle.short);
      await Prefs.reloadSeasonReminders();
      expect(Prefs.seasonReminders, {42});
    });

    test('legacy unscoped keys are purged, not inherited', () async {
      SharedPreferences.setMockInitialValues({
        'subtitle_addons_v1': '[]',
        'mia_response_style_v1': 'short',
        'pref_season_reminders': ['7'],
        'support_card_dismissed_v1': true,
      });
      await AccountScope.purgeLegacy();
      final p = await SharedPreferences.getInstance();
      expect(p.getString('subtitle_addons_v1'), isNull);
      expect(p.getString('mia_response_style_v1'), isNull);
      expect(p.getStringList('pref_season_reminders'), isNull);
      expect(p.getBool('support_card_dismissed_v1'), isNull);
    });
  });

  group('guest bug reports', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('queued signed-out, delivered after sign-in', () async {
      final sink = _Sink();
      final service = BugReportService(sink);
      const draft = BugReportDraft(
        title: 'خطأ في التشغيل',
        description: 'الحلقة توقف بعد ثواني من البداية',
        category: BugCategory.playback,
        includeTechContext: false,
      );
      expect(
        await service.submit(draft),
        BugReportOutcome.queuedNeedsSignIn,
      );
      sink.signedInFlag = true;
      expect(await service.flushQueue(), 1);
      expect(sink.rows.single['user_id'], 'user-1');
      expect(await service.flushQueue(), 0);
    });
  });

  group('honest helpers', () {
    test('import errors are Arabic, raw server text mapped', () {
      expect(
        importErrorAr(ImportException('Invalid password for user')),
        contains('بيانات الدخول'),
      );
      expect(
        importErrorAr(ImportException('something exploded 500')),
        contains('صار خطأ'),
      );
      expect(
        importErrorAr(ImportException('انتهت الجلسة. سجّل الدخول مجدداً.')),
        'انتهت الجلسة. سجّل الدخول مجدداً.',
      );
    });

    test('first-run genres ground a Mia taste plan', () {
      final plan = miaFavoriteGenrePlan(['أكشن', 'دراما', 'غير معروف']);
      expect(plan?.genresAr, ['أكشن', 'دراما']);
      expect(plan?.sentMessage, contains('أكشن'));
      expect(miaFavoriteGenrePlan(['إيتشي']), isNull);
    });

    test('providers decide password requirement', () {
      const google = AuthUser(id: '1', providers: ['google']);
      const email = AuthUser(id: '2', providers: ['email']);
      const unknown = AuthUser(id: '3');
      expect(google.passwordlessOnly, isTrue);
      expect(email.hasPassword, isTrue);
      expect(unknown.passwordlessOnly, isFalse);
    });
  });

  testWidgets('delete: word alone is not enough for email accounts', (
    t,
  ) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    var deleted = false;
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceDeleteAccountScreen(
          initialState: DeleteAccountState.confirm,
          requiresPassword: () async => true,
          onDelete: (_) async => deleted = true,
        ),
      ),
    );
    await t.pump();
    expect(find.textContaining('إلزامية لحساب البريد'), findsWidgets);
    await t.enterText(find.byType(TextField).first, 'حذف');
    await t.pump();
    // Full hold without a password must not delete.
    final hold = find.text('حذف حسابي نهائياً');
    await t.ensureVisible(hold);
    final gesture = await t.startGesture(t.getCenter(hold));
    await t.pump();
    await t.pump(const Duration(milliseconds: 2600));
    await t.pump(const Duration(milliseconds: 1500));
    await gesture.up();
    await t.pump();
    expect(deleted, isFalse);
    // With the password the same hold deletes, and the done screen
    // offers the real login gate, not a fake form.
    await t.enterText(find.byType(TextField).at(1), 'secret-pass');
    await t.pump();
    final gesture2 = await t.startGesture(t.getCenter(hold));
    await t.pump();
    await t.pump(const Duration(milliseconds: 2600));
    await t.pump(const Duration(milliseconds: 1500));
    await gesture2.up();
    await t.pump(const Duration(milliseconds: 300));
    expect(deleted, isTrue);
    expect(find.text('تم حذف حسابك'), findsOneWidget);
    expect(find.text('الرجوع لتسجيل الدخول'), findsOneWidget);
  });
}
