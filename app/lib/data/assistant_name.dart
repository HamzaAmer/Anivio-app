/// اسم المساعدة — the assistant's name, chosen by the user.
///
/// Hamza's decision: on first entry the user may name the assistant
/// whatever they like; the default is ميا. The choice persists per
/// account (account-scoped SharedPreferences first, so it works
/// offline and before the server column exists) and is mirrored to
/// `profiles.assistant_name` (SQL 0021) when that column is there —
/// every server call is best-effort and swallows its errors, and a
/// locally chosen name always wins over the server copy. A device
/// that never chose adopts the server name, so the name follows the
/// account to a new phone.
///
/// Deliberately no import of rewards.dart: the shell wires the two
/// together, and neither data file should depend on the other.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';
import 'app_state.dart' show supabase;

/// The name until the user picks another.
const String defaultAssistantName = 'ميا';

/// Longest name the sheet/dialog accepts (characters, not bytes).
const int assistantNameMaxLength = 24;

/// The assistant's current display name, shown everywhere she is
/// named. Reset to [defaultAssistantName] on sign-out so the next
/// account never inherits the previous one's name.
final ValueNotifier<String> assistantName = ValueNotifier<String>(
  defaultAssistantName,
);

/// True once this account has answered the naming question (either
/// a custom name or «خليها ميا»). The shell shows the one-time
/// first-entry sheet only while this is false.
final ValueNotifier<bool> assistantNameChosen = ValueNotifier<bool>(false);

/// The chosen name as one bidi-isolated unit inside an Arabic
/// sentence. Without the isolate a Latin name (karin) is reordered
/// by the bidi algorithm and reads as if it belonged to the wrong
/// end of the sentence (Hamza's screenshot, 2026-12-28).
String get assistantNameInline => '\u2068${assistantName.value}\u2069';

/// Copy written with the default name, shown with the chosen one:
/// «باب ميا» becomes «باب karin» everywhere, never stale ميا.
String withAssistantName(String copy) =>
    copy.replaceAll(defaultAssistantName, assistantNameInline);

const String _nameKey = 'assistant_name_v1';
const String _chosenKey = 'assistant_name_chosen_v1';

/// Account key the in-memory values were loaded for, so repeat
/// [loadAssistantName] calls for the same account are free (the
/// shell retries on route changes) and an account switch reloads.
String? _loadedKey;
Future<void>? _loading;
String? _loadingKey;

/// Bumped by every save/sign-out so a slow load that started
/// before them can never overwrite the newer choice.
int _generation = 0;

bool _valid(String? name) {
  if (name == null) return false;
  final trimmed = name.trim();
  return trimmed.isNotEmpty && trimmed.runes.length <= assistantNameMaxLength;
}

/// Loads the signed-in account's assistant name: local first, then
/// the server copy only when this device never chose. Safe to call
/// on every sign-in / account switch; a no-op repeat for the same
/// account unless [force].
Future<void> loadAssistantName({bool force = false}) {
  final key = AccountScope.key(_nameKey);
  if (!force && _loadedKey == key) return Future.value();
  if (_loading != null && _loadingKey == key) return _loading!;
  final gen = _generation;
  _loadingKey = key;
  return _loading = _load(key, gen).whenComplete(() {
    if (_loadingKey == key) {
      _loading = null;
      _loadingKey = null;
    }
  });
}

Future<void> _load(String key, int gen) async {
  final chosenKey = AccountScope.key(_chosenKey);
  var localChosen = false;
  try {
    final prefs = await SharedPreferences.getInstance();
    if (gen != _generation || AccountScope.key(_nameKey) != key) return;
    final local = prefs.getString(key);
    localChosen = prefs.getBool(chosenKey) ?? false;
    if (_valid(local)) {
      // A stored name is a choice even if the flag was lost.
      assistantName.value = local!.trim();
      assistantNameChosen.value = true;
      localChosen = true;
    } else if (localChosen) {
      assistantName.value = defaultAssistantName;
      assistantNameChosen.value = true;
    } else {
      assistantName.value = defaultAssistantName;
      assistantNameChosen.value = false;
    }
  } catch (_) {
    // Unreadable prefs: default name, not chosen — the sheet asks.
    assistantName.value = defaultAssistantName;
    assistantNameChosen.value = false;
  }
  if (gen != _generation) return;
  _loadedKey = key;
  if (localChosen) {
    // Local wins, and re-mirror it: a save whose server patch
    // failed (offline) must not stay device-only forever.
    unawaited(_mirrorToServer(assistantName.value));
    return;
  }

  // This device never chose: adopt the account's server name when
  // profiles.assistant_name exists (SQL 0021) so a new phone keeps
  // the name instead of asking again. Any failure (column missing,
  // offline, signed out) just leaves the question for the sheet.
  try {
    if (!supabase.configured || !supabase.signedIn) return;
    final uid = supabase.session?.userId;
    if (uid == null || uid.isEmpty) return;
    // Bounded: the first-entry sheet waits on this, and an offline
    // phone must not hold it (or أول ٣٠ ثانية behind it) hostage.
    final rows = await supabase
        .select('profiles', query: 'select=assistant_name&id=eq.$uid')
        .timeout(const Duration(seconds: 4));
    if (gen != _generation || AccountScope.key(_nameKey) != key) return;
    if (supabase.session?.userId != uid) return;
    if (rows.isEmpty) return;
    final server = (rows.first as Map)['assistant_name'] as String?;
    if (!_valid(server)) return;
    assistantName.value = server!.trim();
    assistantNameChosen.value = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, assistantName.value);
      await prefs.setBool(chosenKey, true);
    } catch (_) {}
  } catch (_) {
    // Column not applied yet / offline: local state stands.
  }
}

/// Saves [name] as this account's assistant name. Trims and accepts
/// 1..[assistantNameMaxLength] characters; returns false (and
/// changes nothing) for an empty or over-long name. Persists
/// locally at once, then mirrors to `profiles.assistant_name`
/// best-effort — a missing column never blocks the choice.
Future<void> _mirrorToServer(String name) async {
  try {
    if (!supabase.configured || !supabase.signedIn) return;
    final uid = supabase.session?.userId;
    if (uid == null || uid.isEmpty) return;
    await supabase.patch('profiles', 'id=eq.$uid', {'assistant_name': name});
  } catch (_) {
    // Column missing / offline: the local choice stands and the
    // next load re-mirrors it.
  }
}

Future<bool> saveAssistantName(String name) async {
  final trimmed = name.trim();
  if (!_valid(trimmed)) return false;
  _generation++;
  assistantName.value = trimmed;
  assistantNameChosen.value = true;
  _loadedKey = AccountScope.key(_nameKey);
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AccountScope.key(_nameKey), trimmed);
    await prefs.setBool(AccountScope.key(_chosenKey), true);
  } catch (_) {}
  await _mirrorToServer(trimmed);
  return true;
}

/// Sign-out: forget the in-memory name (the per-account local copy
/// stays for that account's next sign-in).
void clearAssistantNameForSignOut() {
  _generation++;
  _loading = null;
  _loadingKey = null;
  assistantName.value = defaultAssistantName;
  assistantNameChosen.value = false;
  _loadedKey = null;
}
