import 'package:anivio/data/account_scope.dart';
import 'package:anivio/data/assistant_name.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AccountScope.userId = 'user-a';
    clearAssistantNameForSignOut();
  });

  tearDown(() {
    clearAssistantNameForSignOut();
    AccountScope.userId = null;
  });

  test('rename persists per account and survives sign-out reload', () async {
    expect(await saveAssistantName(' karin '), isTrue);
    expect(assistantName.value, 'karin');
    expect(assistantNameInline, '\u2068karin\u2069');
    expect(withAssistantName('باب ميا اليومي'), 'باب \u2068karin\u2069 اليومي');

    clearAssistantNameForSignOut();
    expect(assistantName.value, defaultAssistantName);

    await loadAssistantName();
    expect(assistantName.value, 'karin');
    expect(assistantNameChosen.value, isTrue);

    // Another account never inherits the name.
    AccountScope.userId = 'user-b';
    clearAssistantNameForSignOut();
    await loadAssistantName();
    expect(assistantName.value, defaultAssistantName);
    expect(assistantNameChosen.value, isFalse);
  });

  test('invalid names change nothing', () async {
    expect(await saveAssistantName('   '), isFalse);
    expect(await saveAssistantName('x' * 25), isFalse);
    expect(assistantName.value, defaultAssistantName);
  });
}
