import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Per-account namespace for every personal on-device record.
/// Legacy unscoped records have no provable owner, so they are purged
/// rather than handed to whichever account signs in first after update.
class AccountScope {
  static String? _userId;
  static int revision = 0;
  static String? get userId => _userId;
  static set userId(String? value) {
    if (_userId == value) return;
    _userId = value;
    revision++;
  }

  static String get prefix =>
      userId == null || userId!.isEmpty ? 'guest' : 'u_${userId!}';
  static String key(String base) => '${prefix}_$base';
  static const _pendingErasureKey = 'pending_account_erasures_v1';

  static Future<void> scheduleErasure(String uid) async {
    final prefs = await SharedPreferences.getInstance();
    final pending = {...?prefs.getStringList(_pendingErasureKey), uid};
    await prefs.setStringList(_pendingErasureKey, pending.toList());
  }

  static Future<void> finishErasures() async {
    final prefs = await SharedPreferences.getInstance();
    final pending = prefs.getStringList(_pendingErasureKey) ?? [];
    for (final uid in pending.toList()) {
      try {
        final prefix = 'u_${uid}_';
        for (final key
            in prefs.getKeys().where((k) => k.startsWith(prefix)).toList()) {
          await prefs.remove(key);
        }
        const storage = FlutterSecureStorage();
        for (final key in (await storage.readAll()).keys.where(
          (k) => k.startsWith(prefix),
        )) {
          await storage.delete(key: key);
        }
        final root = await getApplicationDocumentsDirectory();
        final directory = Directory(
          '${root.path}/downloads/${Uri.encodeComponent('u_$uid')}',
        );
        if (await directory.exists()) await directory.delete(recursive: true);
        final remaining = prefs.getStringList(_pendingErasureKey) ?? [];
        remaining.remove(uid);
        await prefs.setStringList(_pendingErasureKey, remaining);
      } catch (_) {
        // Keep the account in the durable cleanup queue for the next launch.
      }
    }
  }

  static const _legacy = [
    'my_list_v1',
    'history_events_v1',
    'watched_episodes_v1',
    'unwatched_episodes_v1',
    'read_chapters_v1',
    'user_ratings_v1',
    'avatar_choice_v1',
    'avatar_url_v1',
    'last_episode_v1',
    'mia_conversations_v1',
    'player_watched_v1',
    'player_resume_v1',
    'anivio.search.recent',
    'notifications_dismissed_v1',
    'notifications_episode_read_v1',
    'profile',
    // Newly per-account (2026-12-22): the unscoped originals have no
    // provable owner, so they are purged rather than inherited.
    'subtitle_addons_v1',
    'subtitle_addons_auto_translate_v1',
    'mia_response_style_v1',
    'mia_use_library_v1',
    'mia_allow_reveal_v1',
    'pref_season_reminders',
    'support_card_dismissed_v1',
  ];
  static Future<void> purgeLegacy() async {
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys().toList()) {
        if (_legacy.contains(k) ||
            k.startsWith('read_pos_') ||
            k.startsWith('continue_choice_') ||
            k.startsWith('reader_bookmarks_')) {
          await p.remove(k);
        }
      }
    } catch (_) {}
    try {
      const s = FlutterSecureStorage();
      for (final provider in [
        'animecloud',
        'animeslayer',
        'animewitcher',
        'cloud',
        'slayer',
        'witcher',
      ]) {
        for (final name in [
          'email',
          'username',
          'userid',
          'uniqid',
          'uid',
          'access_token',
          'refresh_token',
          'id_token',
          'device_id',
          'label',
          'last_import',
          'last_import_titles',
          'last_import_episodes',
          'reimport',
        ]) {
          await s.delete(key: 'import_${provider}_$name');
        }
      }
    } catch (_) {}
  }
}
