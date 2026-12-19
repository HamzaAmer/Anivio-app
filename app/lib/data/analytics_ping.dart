import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/backend_client.dart';

/// Privacy aggregate analytics: ONE ping per install per day with
/// only platform + app version (+ a one-time "first counted day"
/// flag so total installs can be estimated). No user id, no device
/// id, nothing that identifies a person. The backend derives the
/// country from its edge header and never stores the IP.
///
/// The local marks are only written after the backend confirms the
/// ping was stored, so a not-yet-configured backend or a failed
/// request simply retries on a later launch. Silent always: this
/// must never delay startup or show anything.
class AnalyticsPing {
  static const _lastDayKey = 'analytics_last_day';
  static const _firstDoneKey = 'analytics_first_done';

  /// Build version; the release workflow can override with
  /// --dart-define=ANIVIO_APP_VERSION=x.y.z (pubspec version).
  static const appVersion = String.fromEnvironment(
    'ANIVIO_APP_VERSION',
    defaultValue: '0.1.18',
  );

  static String get platform {
    if (kIsWeb) return 'web';
    return switch (defaultTargetPlatform) {
      TargetPlatform.iOS => 'ios',
      TargetPlatform.android => 'android',
      TargetPlatform.macOS => 'macos',
      TargetPlatform.windows => 'windows',
      TargetPlatform.linux => 'linux',
      _ => 'other',
    };
  }

  static String _today() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
  }

  static Future<void> maybeSend(BackendClient backend) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = _today();
      if (prefs.getString(_lastDayKey) == today) return;
      final first = !(prefs.getBool(_firstDoneKey) ?? false);
      final stored = await backend.analyticsPing(
        platform: platform,
        appVersion: appVersion,
        firstSeen: first,
      );
      if (!stored) return;
      await prefs.setString(_lastDayKey, today);
      if (first) await prefs.setBool(_firstDoneKey, true);
    } catch (_) {
      // Silent by design.
    }
  }
}
