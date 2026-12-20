import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/notification_preferences.dart';
import 'package:anivio/data/streak_reminder.dart';
import 'package:anivio/screens/notification_settings_reference.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

HistoryEvent _ev(DateTime at, {int mediaId = 1, num number = 1, bool manga = false}) =>
    HistoryEvent(mediaId: mediaId, manga: manga, number: number, at: at);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('streakDays (Snapchat rule)', () {
    late HistoryStore store;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = HistoryStore(await SharedPreferences.getInstance());
      await store.load();
    });

    test('yesterday + today increments; same-day repeat counts once', () async {
      final now = DateTime(2026, 12, 20, 15);
      await store.record(_ev(DateTime(2026, 12, 18, 21)));
      await store.record(_ev(DateTime(2026, 12, 19, 9), number: 2));
      await store.record(_ev(DateTime(2026, 12, 20, 10), number: 3));
      // Same day again (another title + a chapter): still one day.
      await store.record(_ev(DateTime(2026, 12, 20, 12), mediaId: 2));
      await store.record(_ev(DateTime(2026, 12, 20, 13), manga: true));
      expect(store.streakDays(now: now), 3);
      expect(store.hasActivityOn(now), isTrue);
    });

    test('today inactive keeps yesterday streak until day ends', () async {
      await store.record(_ev(DateTime(2026, 12, 18, 21)));
      await store.record(_ev(DateTime(2026, 12, 19, 21), number: 2));
      final evening = DateTime(2026, 12, 20, 23, 59);
      expect(store.streakDays(now: evening), 2);
      expect(store.hasActivityOn(evening), isFalse);
    });

    test('one full missed day kills the fire; next activity starts at 1',
        () async {
      await store.record(_ev(DateTime(2026, 12, 17, 21)));
      await store.record(_ev(DateTime(2026, 12, 18, 21), number: 2));
      // 19th fully missed.
      expect(store.streakDays(now: DateTime(2026, 12, 20, 10)), 0);
      await store.record(_ev(DateTime(2026, 12, 20, 11), number: 3));
      expect(store.streakDays(now: DateTime(2026, 12, 20, 12)), 1);
    });

    test('imported bulk history (no dated events) never counts', () async {
      await store.markWatchedBulk(9, {1, 2, 3, 4, 5});
      expect(store.streakDays(now: DateTime(2026, 12, 20)), 0);
      expect(store.hasActivityOn(DateTime(2026, 12, 20)), isFalse);
    });

    test('month boundary counts consecutive calendar days', () async {
      await store.record(_ev(DateTime(2026, 11, 30, 23)));
      await store.record(_ev(DateTime(2026, 12, 1, 1), number: 2));
      expect(store.streakDays(now: DateTime(2026, 12, 1, 12)), 2);
    });
  });

  group('streakReminderTime decision', () {
    final morning = DateTime(2026, 12, 20, 10);
    test('inactive today, before 20:00 -> today 20:00', () {
      expect(
        streakReminderTime(
            now: morning, streak: 4, activeToday: false, enabled: true),
        DateTime(2026, 12, 20, 20),
      );
    });
    test('active today -> tomorrow 20:00', () {
      expect(
        streakReminderTime(
            now: morning, streak: 4, activeToday: true, enabled: true),
        DateTime(2026, 12, 21, 20),
      );
      // Even late at night after activity.
      expect(
        streakReminderTime(
            now: DateTime(2026, 12, 20, 23, 30),
            streak: 4,
            activeToday: true,
            enabled: true),
        DateTime(2026, 12, 21, 20),
      );
    });
    test('inactive today after 20:00 -> none (window passed)', () {
      expect(
        streakReminderTime(
            now: DateTime(2026, 12, 20, 20, 1),
            streak: 4,
            activeToday: false,
            enabled: true),
        isNull,
      );
    });
    test('no streak or notifications off -> none', () {
      expect(
        streakReminderTime(
            now: morning, streak: 0, activeToday: false, enabled: true),
        isNull,
      );
      expect(
        streakReminderTime(
            now: morning, streak: 4, activeToday: false, enabled: false),
        isNull,
      );
    });
    test('phone reminder opt-in defaults off and persists', () async {
      SharedPreferences.setMockInitialValues({});
      expect((await NotificationPreferences.load()).streakReminder, isFalse);
      await const NotificationPreferences(streakReminder: true).save();
      expect((await NotificationPreferences.load()).streakReminder, isTrue);
    });
    test('copy names the streak and the action', () {
      expect(streakReminderTitle, contains('سلسلتك في خطر'));
      expect(streakReminderBody(7), contains('7 يوم متتالي'));
      expect(streakReminderBody(7), contains('شاهد حلقة أو اقرأ فصل'));
    });
  });

  testWidgets('settings show the streak reminder opt-in row', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.rtl,
        child: ReferenceNotificationSettingsScreen(),
      ),
    );
    await tester.pump();
    expect(find.text('تذكير السلسلة 🔥'), findsOneWidget);
    expect(find.textContaining('الساعة 8 مساءً'), findsOneWidget);
  });
}
