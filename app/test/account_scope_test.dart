import 'package:anivio/data/account_scope.dart';
import 'package:anivio/data/my_list.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
void main(){test('new account does not inherit library',() async{
 SharedPreferences.setMockInitialValues({'my_list_v1':'[{"id":1,"m":false,"t":"Old","c":"","s":"watching","g":[],"u":null}]'});
 await AccountScope.purgeLegacy();
 AccountScope.userId='new-user';
 final list=MyList(); await list.load();
 expect(list.count,0);
 AccountScope.userId=null;
});}
