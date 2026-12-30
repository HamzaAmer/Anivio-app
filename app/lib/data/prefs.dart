import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'account_scope.dart';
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

  /// Playback & quality settings, read by the player on open.
  static String defaultQuality = 'auto'; // auto | 480p | 720p | 1080p
  static double defaultSpeed = 1;
  static bool resumePlayback = true;
  static bool showSubtitles = true;
  static double subtitleSize = 16; // settings sizes: 13 / 16 / 20

  /// Player choice (approved external-player preview, 2026-12-30):
  /// 'internal' (default, Anivio's own player) or 'external' (hand
  /// the episode to [externalPlayer]). Read by the player on open.
  static String playerMode = 'internal'; // internal | external

  /// Which external player: 'auto' | 'vlc' | 'mx' | 'infuse'.
  /// Platform filtering (MX Android-only, Infuse iOS-only) happens
  /// where the choice is read, so a stored value from the other
  /// platform degrades to auto instead of a dead row.
  static String externalPlayer = 'auto';

  static bool get externalPlayerChosen => playerMode == 'external';

  /// AniList ids the user marked with the season screen's reminder bell.
  /// A local mark only (see the class doc): no push is sent for these.
  /// Per-account: the marks are one account's follows, not the
  /// device's; [reloadSeasonReminders] re-reads them on switch.
  static Set<int> seasonReminders = {};

  static String get _seasonRemindersKey =>
      AccountScope.key('pref_season_reminders');

  /// Genres picked in the first-run walkthrough (Arabic labels),
  /// persisted on this device and read back by the walkthrough
  /// summary and Mia's taste fallback. Install-level, not account
  /// data: the walkthrough runs before any sign-in.
  static List<String> favoriteGenres = [];

  static Future<void> saveFavoriteGenres(List<String> genres) async {
    favoriteGenres = List.of(genres);
    try {
      final p = _p ??= await SharedPreferences.getInstance();
      await p.setStringList('favorite_genres_v1', favoriteGenres);
    } catch (_) {}
  }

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
      if (locale != null && locale != 'ar') {
        locale = 'ar';
        await p.setString('locale', 'ar');
      }
      profileId = p.getString('profile');
      activeProfileId.value = profileId;
      notifyNewEpisodes = p.getBool('pref_notify_new_episodes') ?? true;
      skipIntro = p.getBool('pref_skip_intro') ?? false;
      autoplayNext = p.getBool('pref_autoplay_next') ?? false;
      dataSaver = p.getBool('pref_data_saver') ?? false;
      markWatched90 = p.getBool('pref_mark_watched_90') ?? true;
      syncProgress = p.getBool('pref_sync_progress') ?? true;
      final q = p.getString('pref_default_quality');
      defaultQuality = const {'auto', '480p', '720p', '1080p'}.contains(q)
          ? q!
          : 'auto';
      defaultSpeed = p.getDouble('pref_default_speed') ?? 1;
      resumePlayback = p.getBool('pref_resume_playback') ?? true;
      showSubtitles = p.getBool('pref_show_subtitles') ?? true;
      subtitleSize = p.getDouble('pref_subtitle_size') ?? 16;
      playerMode = p.getString('pref_player_mode') == 'external'
          ? 'external'
          : 'internal';
      final ep = p.getString('pref_external_player');
      externalPlayer = const {'auto', 'vlc', 'mx', 'infuse'}.contains(ep)
          ? ep!
          : 'auto';
      seasonReminders = {
        for (final s
            in p.getStringList(_seasonRemindersKey) ?? const <String>[])
          if (int.tryParse(s) != null) int.parse(s),
      };
      favoriteGenres = p.getStringList('favorite_genres_v1') ?? const [];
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
    if (_p != null) {
      _p!.setString('locale', code);
    } else {
      SharedPreferences.getInstance()
          .then((p) => (_p = p).setString('locale', code))
          .catchError((_) => false);
    }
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

  static void setDefaultQuality(String v) {
    defaultQuality = v;
    _p?.setString('pref_default_quality', v);
  }

  static void setDefaultSpeed(double v) {
    defaultSpeed = v;
    _p?.setDouble('pref_default_speed', v);
  }

  static void setResumePlayback(bool v) {
    resumePlayback = v;
    _p?.setBool('pref_resume_playback', v);
  }

  static void setShowSubtitles(bool v) {
    showSubtitles = v;
    _p?.setBool('pref_show_subtitles', v);
  }

  static void setSubtitleSize(double v) {
    subtitleSize = v;
    _p?.setDouble('pref_subtitle_size', v);
  }

  static void setPlayerMode(String v) {
    playerMode = v == 'external' ? 'external' : 'internal';
    _p?.setString('pref_player_mode', playerMode);
  }

  static void setExternalPlayer(String v) {
    externalPlayer = const {'auto', 'vlc', 'mx', 'infuse'}.contains(v)
        ? v
        : 'auto';
    _p?.setString('pref_external_player', externalPlayer);
  }

  /// Re-reads the per-account season reminder marks after an
  /// account switch, so the bell never shows the previous
  /// account's follows.
  static Future<void> reloadSeasonReminders() async {
    try {
      final p = _p ??= await SharedPreferences.getInstance();
      seasonReminders = {
        for (final s
            in p.getStringList(_seasonRemindersKey) ?? const <String>[])
          if (int.tryParse(s) != null) int.parse(s),
      };
    } catch (_) {
      seasonReminders = {};
    }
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
    _p?.setStringList(_seasonRemindersKey, [
      for (final id in seasonReminders) '$id',
    ]);
    return on;
  }
}
