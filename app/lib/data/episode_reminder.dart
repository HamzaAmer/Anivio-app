import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'my_list.dart';
import 'notification_preferences.dart';
import 'api/api_client.dart';
import 'sources/anilist_source.dart';

/// One planned phone alert for a library work's next episode.
typedef EpisodeAlert = ({int mediaId, String title, int episode, DateTime at});

/// Pure planning: which library works get a phone alert, from the
/// real upcoming-airing map. Only anime the user is watching or
/// planned, only future airings, soonest first, capped so the iOS
/// 64-pending limit still leaves room for streak/season alerts.
/// Nothing is invented: a work with no known airing time gets none.
List<EpisodeAlert> planEpisodeAlerts({
  required Iterable<ListEntry> entries,
  required Map<int, ({int episode, DateTime at})> upcoming,
  required DateTime now,
  int cap = 50,
}) {
  final plan = <EpisodeAlert>[];
  for (final e in entries) {
    if (e.manga || e.id <= 0) continue;
    if (e.status != 'watching' && e.status != 'planned') continue;
    final next = upcoming[e.id];
    if (next == null || !next.at.isAfter(now)) continue;
    plan.add((mediaId: e.id, title: e.title, episode: next.episode, at: next.at));
  }
  plan.sort((a, b) => a.at.compareTo(b.at));
  return plan.take(cap).toList();
}

/// Phone (system) alerts for new episodes of library works, as
/// scheduled LOCAL notifications — there is no APNs/FCM push in
/// Anivio (no entitlements, sideloaded IPA), so alerts are planned
/// while the app runs and then fire on the device even when the
/// app is closed. Refreshing on launch keeps the plan current;
/// a work added/changed while the app stays closed for weeks can
/// miss an alert until the next open — that is the honest limit
/// of local scheduling without a push server.
class EpisodeReminder {
  EpisodeReminder._();
  static final instance = EpisodeReminder._();

  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;
  bool _refreshing = false;
  ({List<ListEntry> entries, bool askPermission})? _pending;

  static int notificationId(int mediaId) => 730000 + (mediaId % 100000);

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

  /// Asks for the OS permission in context (the settings toggle).
  Future<bool> requestPermission() async {
    if (!_supported || !await _ensureInitialized()) return false;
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

  Future<void> cancelAll(Iterable<int> mediaIds) async {
    if (!_supported || !await _ensureInitialized()) return;
    for (final id in mediaIds) {
      try {
        await _plugin.cancel(id: notificationId(id));
      } catch (_) {}
    }
  }

  /// Re-plans alerts from the current library + preferences.
  /// [askPermission] is true only from the settings toggle; a
  /// launch refresh never prompts unasked.
  Future<void> refresh({
    required Iterable<ListEntry> entries,
    bool askPermission = false,
  }) async {
    if (!_supported) return;
    if (_refreshing) {
      // Never drop a later request (e.g. the settings toggle asking
      // permission while a launch refresh is in flight): queue the
      // newest one and run it right after.
      _pending = (entries: entries.toList(), askPermission: askPermission);
      return;
    }
    _refreshing = true;
    try {
      final list = entries.toList();
      final prefs = await NotificationPreferences.load();
      if (!prefs.allows('episodes')) {
        await cancelAll([for (final e in list) if (!e.manga) e.id]);
        return;
      }
      final granted =
          await permissionGranted() ||
          (askPermission && await requestPermission());
      if (!granted || !await _ensureInitialized()) return;
      final ids = [
        for (final e in list)
          if (!e.manga && e.id > 0 &&
              (e.status == 'watching' || e.status == 'planned'))
            e.id,
      ];
      if (ids.isEmpty) {
        await cancelAll([for (final e in list) if (!e.manga) e.id]);
        return;
      }
      final upcoming = await AniListSource(ApiClient()).upcomingFor(ids);
      final plan = planEpisodeAlerts(
        entries: list,
        upcoming: upcoming,
        now: DateTime.now(),
      );
      // Replace the whole plan: cancel ids no longer planned so a
      // removed/finished work never alerts.
      final planned = {for (final a in plan) a.mediaId};
      await cancelAll(ids.where((id) => !planned.contains(id)));
      for (final a in plan) {
        await _plugin.zonedSchedule(
          id: notificationId(a.mediaId),
          title: 'حلقة جديدة',
          body: 'الحلقة ${a.episode} من ${a.title} نزلت — افتح Anivio وشاهدها بترجمة عربية.',
          scheduledDate: tz.TZDateTime.from(a.at, tz.local),
          notificationDetails: const NotificationDetails(
            android: AndroidNotificationDetails(
              'episode_alerts',
              'حلقات جديدة',
              channelDescription: 'تنبيه عند نزول حلقة جديدة لعمل في مكتبتك',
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
          payload: 'episode:${a.mediaId}:${a.episode}',
        );
      }
    } catch (_) {
      // Offline / AniList down: keep the previous plan untouched.
    } finally {
      _refreshing = false;
      final pending = _pending;
      _pending = null;
      if (pending != null) {
        await refresh(
          entries: pending.entries,
          askPermission: pending.askPermission,
        );
      }
    }
  }
}
