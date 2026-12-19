import 'package:anivio/data/first_run.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/main.dart';
import 'package:anivio/screens/account_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadThmanyahSans);

  testWidgets('returning signed-out user is offered account login', (tester) async {
    SharedPreferences.setMockInitialValues({FirstRun.key: true});
    await FirstRun.load();
    await Prefs.load();
    await tester.pumpWidget(AnivioApp());
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(ReferenceAccountScreen), findsOneWidget);
    expect(find.text('دخول'), findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
