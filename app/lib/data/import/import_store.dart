import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../account_scope.dart';
import 'import_models.dart';

/// Where import credentials live (feature/import-sync).
///
/// Credentials and session tokens live in FlutterSecureStorage ONLY — never
/// in shared preferences, never in a file, never in logs, never committed.
/// Passwords are NEVER stored: they exist only in memory for the single
/// login call that needs them, then are dropped.
///
/// Per-app disconnect deletes that app's stored keys.
///
/// Requires the `flutter_secure_storage` dependency in pubspec.yaml.
/// A custom [CredentialStore] can be injected for tests.

/// Minimal key/value store abstraction so tests can run without the plugin.
abstract class CredentialStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
  Future<void> deleteKeys(List<String> keys) async {
    for (final key in keys) {
      await delete(key);
    }
  }
}

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);

  @override
  Future<void> deleteKeys(List<String> keys) async {
    for (final key in keys) {
      await delete(key);
    }
  }
}

/// In-memory store for tests. Never used in the app.
class MemoryCredentialStore implements CredentialStore {
  final Map<String, String> values = {};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<void> deleteKeys(List<String> keys) async {
    for (final key in keys) {
      await delete(key);
    }
  }
}

/// Stored state for one provider's connection.
class ImportConnection {
  const ImportConnection({
    required this.provider,
    required this.connected,
    this.displayName,
    this.lastImportAt,
    this.lastImportTitles,
    this.lastImportEpisodes,
    this.reimportEnabled = false,
  });

  final ImportProvider provider;
  final bool connected;

  /// Account label shown in the UI (username or email). Never a password
  /// or token.
  final String? displayName;
  final DateTime? lastImportAt;

  /// Titles/episodes the last completed import applied, when recorded.
  /// Shared by every sync surface so they all report the same import.
  final int? lastImportTitles;
  final int? lastImportEpisodes;

  /// Optional periodic re-import toggle (one-time import is the default).
  final bool reimportEnabled;
}

class ImportStore {
  ImportStore({CredentialStore? store, this.scopePrefix})
    : _store = store ?? SecureCredentialStore();
  final CredentialStore _store;

  final String? scopePrefix;
  ImportStore scoped() => ImportStore(
    store: _store,
    scopePrefix: scopePrefix ?? AccountScope.prefix,
  );
  String _key(ImportProvider p, String name) =>
      '${scopePrefix ?? AccountScope.prefix}_import_${p.id}_$name';

  /// Keys holding secrets/tokens per provider. Disconnect deletes all of
  /// these (plus the display label and last-import stamp).
  List<String> keysFor(ImportProvider p) => switch (p) {
    ImportProvider.animeCloud => [
      _key(p, 'email'),
      _key(p, 'userid'),
      _key(p, 'uniqid'),
      _key(p, 'label'),
      _key(p, 'last_import'),
      _key(p, 'last_import_titles'),
      _key(p, 'last_import_episodes'),
      _key(p, 'reimport'),
    ],
    ImportProvider.animeSlayer => [
      _key(p, 'username'),
      _key(p, 'userid'),
      _key(p, 'access_token'),
      _key(p, 'refresh_token'),
      _key(p, 'device_id'),
      _key(p, 'label'),
      _key(p, 'last_import'),
      _key(p, 'last_import_titles'),
      _key(p, 'last_import_episodes'),
      _key(p, 'reimport'),
    ],
    ImportProvider.animeWitcher => [
      _key(p, 'email'),
      _key(p, 'uid'),
      _key(p, 'id_token'),
      _key(p, 'refresh_token'),
      _key(p, 'label'),
      _key(p, 'last_import'),
      _key(p, 'last_import_titles'),
      _key(p, 'last_import_episodes'),
      _key(p, 'reimport'),
    ],
  };

  Future<String?> read(ImportProvider p, String name) =>
      _store.read(_key(p, name));
  Future<void> write(ImportProvider p, String name, String value) =>
      _store.write(_key(p, name), value);

  /// Deletes every stored value for [provider], including tokens.
  Future<void> disconnect(ImportProvider p) => _store.deleteKeys(keysFor(p));

  Future<ImportConnection> connection(ImportProvider p) async {
    if (scopePrefix == null) return scoped().connection(p);
    final label = await read(p, 'label');
    final lastRaw = await read(p, 'last_import');
    final titlesRaw = await read(p, 'last_import_titles');
    final episodesRaw = await read(p, 'last_import_episodes');
    final reimportRaw = await read(p, 'reimport');
    final connected = switch (p) {
      ImportProvider.animeCloud =>
        (await read(p, 'userid')) != null && (await read(p, 'uniqid')) != null,
      ImportProvider.animeSlayer =>
        (await read(p, 'userid')) != null ||
            (await read(p, 'access_token')) != null,
      ImportProvider.animeWitcher =>
        (await read(p, 'uid')) != null && (await read(p, 'id_token')) != null,
    };
    return ImportConnection(
      provider: p,
      connected: connected,
      displayName: label,
      lastImportAt: lastRaw == null ? null : DateTime.tryParse(lastRaw),
      lastImportTitles: int.tryParse(titlesRaw ?? ''),
      lastImportEpisodes: int.tryParse(episodesRaw ?? ''),
      reimportEnabled: reimportRaw == '1',
    );
  }

  Future<void> setLastImport(
    ImportProvider p,
    DateTime when, {
    int? titles,
    int? episodes,
  }) async {
    if (scopePrefix == null) {
      return scoped().setLastImport(
        p,
        when,
        titles: titles,
        episodes: episodes,
      );
    }
    await write(p, 'last_import', when.toIso8601String());
    if (titles != null) await write(p, 'last_import_titles', '$titles');
    if (episodes != null) {
      await write(p, 'last_import_episodes', '$episodes');
    }
  }

  Future<void> setReimport(ImportProvider p, bool enabled) =>
      write(p, 'reimport', enabled ? '1' : '0');
}
