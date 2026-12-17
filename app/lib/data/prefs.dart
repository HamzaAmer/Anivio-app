import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'app_state.dart';

/// Small on-device settings: theme, language, AI button position, the More
/// tab's four toggles, and season reminder marks.
///
/// The toggles are read by the player (skip intro, autoplay next, data
/// saver) from Phase 4 on; the new-episode notification toggle and the
/// season reminders are persisted marks only — there is no push
/// infrastructure yet, so nothing here schedules or sends a notification.
class Prefs {
  static SharedPreferences? _p;
  static bool aiLeft = false;
  static double? aiYFrac;
  static String? locale;
  static String? profileId;

  /// More-tab toggles. Defaults are the reference screen's own starting
  /// states, so a fresh install shows exactly what the preview shows.
  static bool notifyNewEpisodes = true;
  static bool skipIntro = false; // user choice, OFF by default (2026-12-16)
  static bool autoplayNext = false;
  static bool dataSaver = false;

  /// Player tracking sheet (approved preview): mark watched at 90%,
  /// sync progress. Read by the player; persisted like the rest.
  static bool markWatched90 = true;
  static bool syncProgress = true;

  /// AniList ids the user marked with the season screen's reminder bell.
  /// A local mark only (see the class doc): no push is sent for these.
  static Set<int> seasonReminders = {};

  static bool _themeListenerOn = false;

  static Future<void> load() async {
    try {
      final p = _p = await SharedPreferences.getInstance();
      // Pick up values written outside this isolate's cache (and, in
      // tests, values seeded through the mock store).
      await p.reload();
      aiLeft = p.getBool('ai_left') ?? false;
      aiYFrac = p.getDouble('ai_y');
      locale = p.getString('locale');
      profileId = p.getString('profile');
      activeProfileId.value = profileId;
      notifyNewEpisodes = p.getBool('pref_notify_new_episodes') ?? true;
      skipIntro = p.getBool('pref_skip_intro') ?? false;
      autoplayNext = p.getBool('pref_autoplay_next') ?? false;
      dataSaver = p.getBool('pref_data_saver') ?? false;
      markWatched90 = p.getBool('pref_mark_watched_90') ?? true;
      syncProgress = p.getBool('pref_sync_progress') ?? true;
      seasonReminders = {
        for (final s
            in p.getStringList('pref_season_reminders') ?? const <String>[])
          if (int.tryParse(s) != null) int.parse(s),
      };
      // New installs default dark; a saved choice wins.
      final t = p.getString('theme');
      themeModeN.value = t == null
          ? ThemeMode.dark
          : ThemeMode.values.firstWhere(
              (m) => m.name == t,
              orElse: () => ThemeMode.dark,
            );
    } catch (_) {}
    if (!_themeListenerOn) {
      _themeListenerOn = true;
      themeModeN.addListener(
        () => _p?.setString('theme', themeModeN.value.name),
      );
    }
  }

  static String? get catalogJson => _p?.getString('catalog_cache_v1');
  static void saveCatalogJson(String j) => _p?.setString('catalog_cache_v1', j);

  static void saveAi(bool left, double yFrac) {
    aiLeft = left;
    aiYFrac = yFrac;
    _p?.setBool('ai_left', left);
    _p?.setDouble('ai_y', yFrac);
  }

  static void saveProfile(String id) {
    profileId = id;
    _p?.setString('profile', id);
  }

  static void saveLocale(String code) {
    locale = code;
    _p?.setString('locale', code);
  }

  static void setNotifyNewEpisodes(bool v) {
    notifyNewEpisodes = v;
    _p?.setBool('pref_notify_new_episodes', v);
  }

  static void setSkipIntro(bool v) {
    skipIntro = v;
    _p?.setBool('pref_skip_intro', v);
  }

  static void setAutoplayNext(bool v) {
    autoplayNext = v;
    _p?.setBool('pref_autoplay_next', v);
  }

  static void setMarkWatched90(bool v) {
    markWatched90 = v;
    _p?.setBool('pref_mark_watched_90', v);
  }

  static void setSyncProgress(bool v) {
    syncProgress = v;
    _p?.setBool('pref_sync_progress', v);
  }

  static void setDataSaver(bool v) {
    dataSaver = v;
    _p?.setBool('pref_data_saver', v);
  }

  static bool reminderOn(int mediaId) => seasonReminders.contains(mediaId);

  /// Flips the reminder mark for [mediaId], persists it, and returns the
  /// new state. Local mark only — no push notification is scheduled.
  static bool toggleReminder(int mediaId) {
    final on = !seasonReminders.contains(mediaId);
    if (on) {
      seasonReminders.add(mediaId);
    } else {
      seasonReminders.remove(mediaId);
    }
    _p?.setStringList('pref_season_reminders', [
      for (final id in seasonReminders) '$id',
    ]);
    return on;
  }
}
