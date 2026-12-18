// Bug report («زر إبلاغ») + About («حول أنيفيو»): form validation,
// consent-gated tech context, honest queueing, and the About render
// (logo, version, support placeholder, owner's line).
import 'package:anivio/data/bug_report.dart';
import 'package:anivio/screens/about_reference.dart';
import 'package:anivio/screens/bug_report_reference.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSink implements BugReportSink {
  _FakeSink({this.signedIn = true, this.fail = false});
  @override
  bool signedIn;
  bool fail;
  final List<Map<String, dynamic>> rows = [];
  @override
  String me = 'user-1';
  @override
  Future<void> insert(Map<String, dynamic> row) async {
    if (fail) throw Exception('relation "bug_reports" does not exist');
    rows.add(row);
  }
}

BugReportDraft _draft({bool consent = false}) => BugReportDraft(
  title: 'الحلقة توقّف في النص',
  description: 'كل ما نوصل للنص توقّف الحلقة وما تكملش.',
  category: BugCategory.playback,
  includeTechContext: consent,
  screenContext: 'المزيد',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('validation', () {
    test('short title and description are rejected in Arabic', () {
      const short = BugReportDraft(
        title: 'خطأ',
        description: 'قصير',
        category: BugCategory.other,
        includeTechContext: false,
      );
      expect(short.validate(), isNotNull);
      expect(_draft().validate(), isNull);
    });
  });

  group('consent', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('no tech context without consent, minimal context with it', () async {
      final sink = _FakeSink();
      final service = BugReportService(
        sink,
        techContext: (screen) => {
          'app_version': anivioAppVersion,
          'screen': screen,
          'platform': 'test-os',
        },
      );
      expect(await service.submit(_draft()), BugReportOutcome.sent);
      expect(sink.rows.single.containsKey('tech_context'), isFalse);
      expect(sink.rows.single['category'], 'playback');
      expect(sink.rows.single.containsKey('status'), isFalse);

      expect(
        await service.submit(_draft(consent: true)),
        BugReportOutcome.sent,
      );
      final ctx = sink.rows.last['tech_context'] as Map;
      expect(ctx.keys, containsAll(['app_version', 'screen', 'platform']));
      expect(ctx.length, 3);
    });

    test('failure queues honestly and flush retries', () async {
      final sink = _FakeSink(fail: true);
      final service = BugReportService(sink);
      expect(await service.submit(_draft()), BugReportOutcome.queued);
      expect(await service.queuedCount(), 1);
      sink.fail = false;
      expect(await service.flushQueue(), 1);
      expect(await service.queuedCount(), 0);
      expect(sink.rows, hasLength(1));
    });

    test('another account cannot submit the first account queued report', () async {
      final sink = _FakeSink(fail: true);
      final service = BugReportService(sink);
      await service.submit(_draft());
      sink.me = 'user-2';
      sink.fail = false;
      expect(await service.queuedCount(), 0);
      expect(await service.flushQueue(), 0);
      expect(sink.rows, isEmpty);
      sink.me = 'user-1';
      expect(await service.flushQueue(), 1);
      expect(sink.rows.single['user_id'], 'user-1');
    });

    test('signed out queues and asks for sign-in, never sends', () async {
      final sink = _FakeSink(signedIn: false);
      final service = BugReportService(sink);
      expect(
        await service.submit(_draft()),
        BugReportOutcome.queuedNeedsSignIn,
      );
      expect(sink.rows, isEmpty);
      expect(await service.flushQueue(), 0);
    });
  });

  group('screens', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    testWidgets('about renders identity, owner support copy, no report row', (
      tester,
    ) async {
      await tester.pumpWidget(const MaterialApp(home: ReferenceAboutScreen()));
      await tester.pump();
      expect(find.text('حول أنيفيو'), findsOneWidget);
      expect(find.text('دعم أنيفيو'), findsOneWidget);
      // Crypto support replaced the «قريباً» placeholder (2026-12-16);
      // the wallets themselves are pinned in support_wallets_test.dart.
      expect(find.text('قريباً'), findsNothing);
      expect(find.text('اختياري'), findsOneWidget);
      expect(find.textContaining('لا قفل على ميزة'), findsOneWidget);
      expect(find.textContaining('شكراً لأنك جزء من الحكاية'), findsOneWidget);
      // «الإبلاغ عن خطأ» lives outside About (المزيد / account settings).
      expect(find.text('الإبلاغ عن خطأ'), findsNothing);
      expect(find.text('صنع بكل حب من حمزة'), findsOneWidget);
      expect(
        find.text('$anivioAppVersion ($anivioBuildNumber)'),
        findsOneWidget,
      );
      // Source/provider names are never shown to the user.
      expect(find.text('AniList'), findsNothing);
      expect(find.text('بيانات الأعمال'), findsNothing);
    });

    testWidgets('form blocks an empty submit with an Arabic reason', (
      tester,
    ) async {
      final service = BugReportService(_FakeSink());
      await tester.pumpWidget(
        MaterialApp(home: ReferenceBugReportScreen(service: service)),
      );
      await tester.pump();
      expect(find.text('الإبلاغ عن خطأ'), findsOneWidget);
      expect(find.text('أرفق معلومات تقنية بسيطة'), findsOneWidget);
      await tester.ensureVisible(find.text('ابعت البلاغ'));
      await tester.tap(find.text('ابعت البلاغ'));
      await tester.pump();
      expect(find.textContaining('عنوان قصير'), findsOneWidget);
    });

    testWidgets('valid submit shows the sent state only on success', (
      tester,
    ) async {
      final sink = _FakeSink();
      await tester.pumpWidget(
        MaterialApp(
          home: ReferenceBugReportScreen(service: BugReportService(sink)),
        ),
      );
      await tester.pump();
      final fields = find.byType(EditableText);
      await tester.enterText(fields.first, 'الحلقة توقّف في النص');
      await tester.enterText(
        fields.last,
        'كل ما نوصل للنص توقّف الحلقة وما تكملش.',
      );
      await tester.ensureVisible(find.text('ابعت البلاغ'));
      await tester.tap(find.text('ابعت البلاغ'));
      await tester.pumpAndSettle();
      expect(find.text('وصل بلاغك، شكراً ليك'), findsOneWidget);
      expect(sink.rows, hasLength(1));
    });

    testWidgets('failed delivery says not sent yet, never fake success', (
      tester,
    ) async {
      final sink = _FakeSink(fail: true);
      await tester.pumpWidget(
        MaterialApp(
          home: ReferenceBugReportScreen(service: BugReportService(sink)),
        ),
      );
      await tester.pump();
      final fields = find.byType(EditableText);
      await tester.enterText(fields.first, 'الحلقة توقّف في النص');
      await tester.enterText(
        fields.last,
        'كل ما نوصل للنص توقّف الحلقة وما تكملش.',
      );
      await tester.ensureVisible(find.text('ابعت البلاغ'));
      await tester.tap(find.text('ابعت البلاغ'));
      await tester.pumpAndSettle();
      expect(find.text('بلاغك مازال ما وصلش'), findsOneWidget);
      expect(find.text('وصل بلاغك، شكراً ليك'), findsNothing);
    });
  });
}
