import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Per-account namespace for every personal on-device record.
/// Legacy unscoped records have no provable owner, so they are purged
/// rather than handed to whichever account signs in first after update.
class AccountScope {
  static String? userId;
  static String get prefix => userId == null || userId!.isEmpty ? 'guest' : 'u_${userId!}';
  static String key(String base) => '${prefix}_$base';
  static const _legacy = [
    'my_list_v1','history_events_v1','watched_episodes_v1','unwatched_episodes_v1',
    'read_chapters_v1','user_ratings_v1','avatar_choice_v1','avatar_url_v1',
    'last_episode_v1','mia_conversations_v1','player_watched_v1','player_resume_v1',
    'anivio.search.recent','notifications_dismissed_v1','notifications_episode_read_v1','profile'
  ];
  static Future<void> purgeLegacy() async {
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys().toList()) {
        if (_legacy.contains(k) || k.startsWith('read_pos_') || k.startsWith('continue_choice_') || k.startsWith('reader_bookmarks_')) {
          await p.remove(k);
        }
      }
    } catch (_) {}
    try {
      const s = FlutterSecureStorage();
      for (final provider in ['animecloud','animeslayer','animewitcher','cloud','slayer','witcher']) {
        for (final name in ['email','username','userid','uniqid','uid','access_token','refresh_token','id_token','device_id','label','last_import','last_import_titles','last_import_episodes','reimport']) {
          await s.delete(key: 'import_${provider}_$name');
        }
      }
    } catch (_) {}
  }
}
