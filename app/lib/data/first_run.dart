import 'package:shared_preferences/shared_preferences.dart';

/// Whether the first-run walkthrough has been completed on this device.
///
/// It is a one-way flag: the walkthrough is for a new install, so once it is
/// done the app opens on the tabs and the walkthrough is never shown again.
/// Clearing the app's data is the only way back, which is what a new user
/// would see anyway.
class FirstRun {
  static const String key = 'first_run_done';

  static bool _done = false;

  /// True once the walkthrough has been finished on this device.
  static bool get done => _done;

  /// Reads the flag. Called once at launch, before the app is built, so the
  /// shell knows which screen to open on without a flash of the other one.
  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      _done = p.getBool(key) ?? false;
    } catch (_) {
      // A device that cannot read its own preferences is treated as a new
      // one: showing the walkthrough again is recoverable, skipping it for a
      // real new user is not.
      _done = false;
    }
  }

  /// Marks the walkthrough finished and remembers it for the next launch.
  static Future<void> markDone() async {
    _done = true;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(key, true);
    } catch (_) {}
  }
}
