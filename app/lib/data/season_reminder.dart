import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// When a season reminder fires: 09:00 local on the release date
/// (AniList gives a date, not a time). Null when there is no full
/// date or it already passed — the bell must not promise then.
DateTime? seasonReminderTime({
  required DateTime? startDate,
  required DateTime now,
}) {
  if (startDate == null) return null;
  final when = DateTime(startDate.year, startDate.month, startDate.day, 9);
  return when.isAfter(now) ? when : null;
}

/// Real scheduled local notifications for season reminder bells —
/// one per work, id derived from the AniList id so toggling the
/// bell replaces/cancels exactly its own schedule.
class SeasonReminder {
  SeasonReminder._();
  static final instance = SeasonReminder._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static int notificationId(int mediaId) => 720000 + (mediaId % 100000);

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<bool> _ensureInitialized() async {
    if (_initialized) return true;
    try {
      tz_data.initializeTimeZones();
      try {
        final zone = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(zone.identifier));
      } catch (_) {}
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

  Future<bool> _permissionGranted() async {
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

  /// Schedules the reminder for [mediaId] at [when], asking for the
  /// OS permission in context (the bell tap). True only when a real
  /// notification is scheduled — the caller marks the bell only
  /// then, never on a promise.
  Future<bool> schedule({
    required int mediaId,
    required String title,
    required DateTime when,
  }) async {
    if (!_supported || !await _ensureInitialized()) return false;
    try {
      final granted = await _permissionGranted() || await _requestPermission();
      if (!granted) return false;
      await _plugin.zonedSchedule(
        id: notificationId(mediaId),
        title: 'صدر اليوم',
        body: '$title صدر — افتح Anivio وشاهده بترجمة عربية.',
        scheduledDate: tz.TZDateTime.from(when, tz.local),
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'season_reminder',
            'تذكير الإصدارات',
            channelDescription: 'تنبيه يوم صدور عمل تتابع موعده',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: false,
            presentSound: true,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: 'season:$mediaId',
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> cancel(int mediaId) async {
    if (!_supported) return;
    try {
      if (await _ensureInitialized()) {
        await _plugin.cancel(id: notificationId(mediaId));
      }
    } catch (_) {}
  }
}
