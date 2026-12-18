import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

/// Filters for the in-app notification inbox.
class NotificationPreferences {
  const NotificationPreferences({
    this.enabled = true,
    this.episodes = true,
    this.community = true,
    this.system = true,
  });

  final bool enabled, episodes, community, system;
  static String get _key => AccountScope.key('notification_filters_v1');

  static Future<NotificationPreferences> load() async {
    final key = _key;
    final prefs = await SharedPreferences.getInstance();
    final values = prefs.getStringList(key);
    if (values == null || values.length != 4) {
      return const NotificationPreferences();
    }
    return NotificationPreferences(
      enabled: values[0] == 'true',
      episodes: values[1] == 'true',
      community: values[2] == 'true',
      system: values[3] == 'true',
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
