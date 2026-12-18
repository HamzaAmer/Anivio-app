import 'package:anivio/data/account_scope.dart';
import 'package:anivio/data/import/import_models.dart';
import 'package:anivio/data/import/import_store.dart';
import 'package:anivio/data/my_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AccountScope.userId = 'alice';
  });
  tearDown(() => AccountScope.userId = null);

  test('provider credentials remain with the account that started the login', () async {
    final backing = MemoryCredentialStore();
    final store = ImportStore(store: backing);
    final login = store.scoped();
    AccountScope.userId = 'bob';
    await login.write(ImportProvider.animeCloud, 'userid', 'alice-provider-id');
    expect(await store.read(ImportProvider.animeCloud, 'userid'), isNull);
    AccountScope.userId = 'alice';
    expect(await store.read(ImportProvider.animeCloud, 'userid'), 'alice-provider-id');
  });

  test('late local save cannot enqueue an edit for the next account', () async {
    var callbacks = 0;
    final list = MyList()..onEdit = (_, _) async { callbacks++; };
    final save = list.set(const ListEntry(
      id: 7, manga: false, title: 'Private title', cover: '', status: 'planned'));
    AccountScope.userId = 'bob';
    await save;
    expect(callbacks, 0);
    await list.load(force: true);
    expect(list.entries, isEmpty);
    AccountScope.userId = 'alice';
    await list.load(force: true);
    expect(list.entries.single.title, 'Private title');
  });
}
