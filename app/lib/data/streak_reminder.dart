import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'history_store.dart';
import 'notification_preferences.dart';

/// When the streak-at-risk reminder should fire, or null for none.
///
/// Rules (Hamza, 2026-12-20 — Snapchat-style fire):
/// - No streak, or notifications off in settings: nothing.
/// - Active today: tomorrow 20:00 local. If tomorrow passes with no
///   activity the fire dies at midnight, so the warning belongs to
///   tomorrow evening; tomorrow's activity reschedules it a day on.
/// - Not active yet today and it is before 20:00: today 20:00.
/// - Not active today and 20:00 already passed: nothing — the
///   warning window for today is gone, and a tomorrow warning would
///   be a lie if today stays inactive (streak already 0). Activity
///   later tonight reschedules via the history listener.
DateTime? streakReminderTime({
  required DateTime now,
  required int streak,
  required bool activeToday,
  required bool enabled,
}) {
  if (!enabled || streak <= 0) return null;
  final today20 = DateTime(now.year, now.month, now.day, 20);
  if (activeToday) {
    return DateTime(now.year, now.month, now.day + 1, 20);
  }
  return now.isBefore(today20) ? today20 : null;
}

const streakReminderTitle = '🔥 سلسلتك في خطر';
String streakReminderBody(int streak) =>
    'عندك $streak يوم متتالي. شاهد حلقة أو اقرأ فصل اليوم قبل ما ينتهي اليوم باش ما تضيعش النار.';

/// Schedules the single local streak reminder. One fixed id, so
/// every refresh replaces the previous schedule instead of stacking.
class StreakReminder {
  StreakReminder._();
  static final instance = StreakReminder._();

  static const _id = 7101;
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _attached = false;
  Timer? _debounce;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  /// Listen for activity/account changes and keep the schedule in
  /// sync. Never requests permission here — cold start must not
  /// prompt; [refresh] with requestPermission is called only from
  /// in-context surfaces (Library streak card, notification
  /// settings toggle).
  void attach() {
    if (_attached || !_supported) return;
    _attached = true;
    historyStore.addListener(_onHistoryChanged);
    unawaited(refresh());
  }

  void _onHistoryChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), () => unawaited(refresh()));
  }

  Future<bool> _ensureInitialized() async {
    if (_initialized) return true;
    try {
      tz_data.initializeTimeZones();
      try {
        final zone = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(zone.identifier));
      } catch (_) {
        // Keep the timezone package default; scheduling still works,
        // the wall-clock hour may be off until the zone resolves.
      }
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      _initialized = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _requestPermission() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false;
      }
      return await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: false, sound: true) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Whether the OS currently allows Anivio notifications.
  Future<bool> permissionGranted() async {
    if (!_supported || !await _ensureInitialized()) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.areNotificationsEnabled() ??
            false;
      }
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
      return options?.isEnabled ?? false;
    } catch (_) {
      return false;
    }
  }

  /// The Settings opt-in moment: request the OS permission even
  /// when there is no streak to schedule yet, so Anivio registers
  /// in the system notification settings (iOS lists an app only
  /// after its first authorization request). Then sync the schedule.
  Future<bool> optIn() async {
    if (!_supported || !await _ensureInitialized()) return false;
    final granted = await permissionGranted() || await _requestPermission();
    if (granted) await refresh();
    return granted;
  }

  /// Recompute and (re)schedule or cancel the reminder from the
  /// current streak, today's activity and the settings opt-in
  /// (default off — nothing schedules until the user turns
  /// «تذكير السلسلة» on). Returns the OS permission state so the
  /// settings screen can show the honest denied state.
  Future<bool> refresh({bool requestPermission = false}) async {
    if (!_supported) return false;
    try {
      final prefs = await NotificationPreferences.load();
      final now = DateTime.now();
      final streak = historyStore.streakDays(now: now);
      final when = streakReminderTime(
        now: now,
        streak: streak,
        activeToday: historyStore.hasActivityOn(now),
        enabled: prefs.enabled && prefs.streakReminder,
      );
      if (!await _ensureInitialized()) return false;
      if (when == null) {
        await _plugin.cancel(id: _id);
        return await permissionGranted();
      }
      var granted = await permissionGranted();
      if (requestPermission && !granted) {
        granted = await _requestPermission();
      }
      if (!granted) return false;
      await _plugin.zonedSchedule(
        id: _id,
        title: streakReminderTitle,
        body: streakReminderBody(streak),
        scheduledDate: tz.TZDateTime.from(when, tz.local),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'streak_reminder',
            'تذكير السلسلة',
            channelDescription: 'تنبيه قبل انتهاء سلسلة الأيام المتتالية',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: false,
            presentSound: true,
          ),
        ),
        // Inexact: no exact-alarm permission to ask for; Android may
        // deliver a few minutes around 20:00, still well before
        // midnight when the fire dies.
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: 'streak',
      );
      return true;
    } catch (_) {
      // A reminder must never break the app around it.
      return false;
    }
  }

  Future<void> cancel() async {
    if (!_supported) return;
    try {
      if (await _ensureInitialized()) await _plugin.cancel(id: _id);
    } catch (_) {}
  }
}
