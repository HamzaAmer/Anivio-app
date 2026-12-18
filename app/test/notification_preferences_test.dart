import 'package:anivio/data/account_scope.dart';
import 'package:anivio/data/notification_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AccountScope.userId = null;
  });
  tearDown(() => AccountScope.userId = null);

  test(
    'notification filters persist and remain private to their account',
    () async {
      AccountScope.userId = 'alice';
      await const NotificationPreferences(
        episodes: false,
        community: true,
      ).save();
      var filters = await NotificationPreferences.load();
      expect(filters.allows('episodes'), isFalse);
      expect(filters.allows('community'), isTrue);
      AccountScope.userId = 'bob';
      filters = await NotificationPreferences.load();
      expect(filters.allows('episodes'), isTrue);
      await const NotificationPreferences(enabled: false).save();
      filters = await NotificationPreferences.load();
      expect(filters.allows('community'), isFalse);
      AccountScope.userId = 'alice';
      filters = await NotificationPreferences.load();
      expect(filters.allows('community'), isTrue);
      expect(filters.allows('episodes'), isFalse);
    },
  );
}
