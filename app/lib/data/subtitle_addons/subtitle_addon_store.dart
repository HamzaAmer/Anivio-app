import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../account_scope.dart';
import 'subtitle_addon_models.dart';

/// Minimal key/value seam so the store is testable without the
/// platform channel. Production uses [SharedPreferencesAddonStore].
abstract class AddonKeyValueStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
}

class SharedPreferencesAddonStore implements AddonKeyValueStore {
  SharedPreferences? _prefs;

  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  @override
  Future<String?> getString(String key) async => (await _p).getString(key);

  @override
  Future<void> setString(String key, String value) async {
    await (await _p).setString(key, value);
  }

  @override
  Future<void> remove(String key) async {
    await (await _p).remove(key);
  }
}

/// On-device persistence for installed subtitle addons and the
/// auto-translate toggle. Everything stays on the device: manifest
/// URLs can carry a user's own addon configuration, so they are never
/// synced or shared.
class SubtitleAddonStore {
  SubtitleAddonStore(this._kv);

  factory SubtitleAddonStore.sharedPreferences() =>
      SubtitleAddonStore(SharedPreferencesAddonStore());

  final AddonKeyValueStore _kv;

  // Per-account: installed addons (whose manifest URLs can carry a
  // user's own configuration) never cross to another account on
  // this device, and account erasure removes them with the rest of
  // the account's scoped keys. Legacy unscoped keys are purged by
  // AccountScope.purgeLegacy (no provable owner).
  static String get _addonsKey => AccountScope.key('subtitle_addons_v1');
  static String get _autoTranslateKey =>
      AccountScope.key('subtitle_addons_auto_translate_v1');

  /// Upper bound on installed addons: each one is queried per episode,
  /// so an unbounded list would slow every playback start.
  static const maxInstalledAddons = 20;

  /// Installed addons in install order. Corrupt or legacy data reads
  /// as an empty list rather than crashing playback.
  Future<List<InstalledSubtitleAddon>> load() async {
    try {
      final raw = await _kv.getString(_addonsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded) ?InstalledSubtitleAddon.fromJson(item),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _save(List<InstalledSubtitleAddon> addons) async {
    await _kv.setString(
      _addonsKey,
      jsonEncode([for (final a in addons) a.toJson()]),
    );
  }

  /// Installs [addon], replacing any previous install of the same
  /// manifest id (re-adding a link refreshes it instead of
  /// duplicating). Returns the stored list. Throws [StateError] when
  /// the cap is reached and this is a new addon.
  Future<List<InstalledSubtitleAddon>> install(
    InstalledSubtitleAddon addon,
  ) async {
    final current = await load();
    final existing = current.indexWhere((a) => a.id == addon.id);
    if (existing < 0 && current.length >= maxInstalledAddons) {
      throw StateError('subtitle addon limit reached');
    }
    final next = [...current];
    if (existing >= 0) {
      // Keep the user's enabled choice across a refresh.
      next[existing] = addon.copyWith(enabled: current[existing].enabled);
    } else {
      next.add(addon);
    }
    await _save(next);
    return next;
  }

  Future<List<InstalledSubtitleAddon>> remove(String addonId) async {
    final next = [
      for (final a in await load())
        if (a.id != addonId) a,
    ];
    await _save(next);
    return next;
  }

  Future<List<InstalledSubtitleAddon>> setEnabled(
    String addonId,
    bool enabled,
  ) async {
    final next = [
      for (final a in await load())
        a.id == addonId ? a.copyWith(enabled: enabled) : a,
    ];
    await _save(next);
    return next;
  }

  /// Moves [addonId] one step in priority order ([delta] -1 up,
  /// +1 down); install order is the priority the engine queries in.
  /// Out-of-range moves are a no-op returning the current list.
  Future<List<InstalledSubtitleAddon>> move(String addonId, int delta) async {
    final next = [...await load()];
    final from = next.indexWhere((a) => a.id == addonId);
    final to = from + delta;
    if (from < 0 || to < 0 || to >= next.length) return next;
    final moved = next.removeAt(from);
    next.insert(to, moved);
    await _save(next);
    return next;
  }

  /// Re-inserts a just-removed addon at its old position (the
  /// settings section's undo). A duplicate id is a no-op.
  Future<List<InstalledSubtitleAddon>> restore(
    InstalledSubtitleAddon addon,
    int index,
  ) async {
    final next = [...await load()];
    if (next.any((a) => a.id == addon.id)) return next;
    next.insert(index.clamp(0, next.length), addon);
    await _save(next);
    return next;
  }

  /// Whether an English subtitle file may be auto-translated to Arabic
  /// when no Arabic file exists. On by default (the approved preview
  /// shows it on); the user turns it off in Settings → Player.
  Future<bool> autoTranslateEnabled() async =>
      (await _kv.getString(_autoTranslateKey)) != 'false';

  Future<void> setAutoTranslateEnabled(bool enabled) async {
    await _kv.setString(_autoTranslateKey, '$enabled');
  }
}
