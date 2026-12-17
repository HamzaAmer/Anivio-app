// One-time clean replacement of the old user-API-key AI (decision
// 2026-12-15 §22.11): the saved provider key, provider/model/base
// choices and the local last-60 chat are deleted from the device when
// Mia ships. Nothing is migrated into Mia; her history is the
// backend's, not the old local chat.
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract final class MiaLegacyCleanup {
  /// Secure-storage key of the old user API key.
  static const secureKey = 'anivio_ai_key_v1';

  /// SharedPreferences keys of the old AI settings + local chat.
  static const prefsKeys = ['ai_provider', 'ai_model', 'ai_base', 'ai_chat_v1'];

  static Future<void> run({
    FlutterSecureStorage? store,
    SharedPreferences? prefs,
  }) async {
    try {
      await (store ?? const FlutterSecureStorage()).delete(key: secureKey);
    } catch (_) {
      // Best effort: a locked keychain must not block startup; the old
      // code that could read the key is gone either way.
    }
    try {
      final p = prefs ?? await SharedPreferences.getInstance();
      for (final k in prefsKeys) {
        await p.remove(k);
      }
    } catch (_) {}
  }
}
