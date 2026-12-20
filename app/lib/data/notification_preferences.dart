import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

/// Filters for the in-app notification inbox, plus the opt-in for
/// phone (system) notifications. [streakReminder] defaults OFF: the
/// user turns it on in Settings, which is when the OS permission is
/// requested (Hamza 2026-12-20 — Anivio must appear in the system
/// notification list only after the user approves).
class NotificationPreferences {
  const NotificationPreferences({
    this.enabled = true,
    this.episodes = true,
    this.community = true,
    this.system = true,
    this.streakReminder = false,
  });

  final bool enabled, episodes, community, system;

  /// «تذكير السلسلة» phone notification opt-in.
  final bool streakReminder;
  static String get _key => AccountScope.key('notification_filters_v1');

  static Future<NotificationPreferences> load() async {
    final key = _key;
    final prefs = await SharedPreferences.getInstance();
    final values = prefs.getStringList(key);
    if (values == null || values.length < 4) {
      return const NotificationPreferences();
    }
    return NotificationPreferences(
      enabled: values[0] == 'true',
      episodes: values[1] == 'true',
      community: values[2] == 'true',
      system: values[3] == 'true',
      // Older saves have 4 entries: opt-in stays off until chosen.
      streakReminder: values.length > 4 && values[4] == 'true',
    );
  }

  Future<void> save() async {
    final key = _key;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(key, [
      '$enabled',
      '$episodes',
      '$community',
      '$system',
      '$streakReminder',
    ]);
  }

  bool allows(String category) =>
      enabled &&
      switch (category) {
        'episodes' => episodes,
        'community' => community,
        'system' => system,
        _ => false,
      };
}
