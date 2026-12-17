import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anivio/l10n/strings.dart';

// The old PlayerScreen widget tests were removed with the old player UI
// (user rule 2026-12-14: anything from the old UI is deleted). The wired
// player's behaviour is covered by phase4_real_test.dart. What remains
// here is the AR/EN string-key completeness check.
void main() {
  test('every new string key exists in AR and EN', () {
    const keys = ['buffering', 'wakingServer', 'playerError', 'retry', 'audio', 'sub', 'dub', 'subtitles', 'off', 'settings', 'speed', 'normal', 'nextEp', 'testPlayer', 'forgotPassword', 'resetTitle', 'resetHint', 'email', 'sendLink', 'resetSent', 'resetFail', 'newPassword', 'newPasswordTitle', 'savePassword', 'passwordShort', 'passwordSaved', 'passwordFail', 'done'];
    for (final k in keys) {
      expect(Strings(const Locale('ar')).t(k), isNot(k), reason: 'ar $k');
      expect(Strings(const Locale('en')).t(k), isNot(k), reason: 'en $k');
    }
  });
}
