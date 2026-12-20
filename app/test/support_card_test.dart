// Support card + Settings placement (owner 2026-12-20): support
// options sit first in المزيد/Settings, right below the profile card,
// and open the support screen; About no longer carries them (pinned
// in bug_report_about_test.dart / support_wallets_test.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/screens/profile_reference.dart';

import 'fake_auth.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('خيارات الدعم is the first row below the profile card '
      'and opens the support route', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    String? opened;
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceProfileScreen(
          auth: FakeAuthGateway(),
          onOpenRoute: (r) => opened = r,
        ),
      ),
    );
    await t.pump();
    // The avatar asset does not decode in the test bundle; that
    // image error is unrelated to the row under test.
    t.takeException();

    expect(find.text('خيارات الدعم'), findsOneWidget);
    expect(find.text('Anivio مجاني — الدعم اختياري'), findsOneWidget);
    // Above الحسابات والمزامنة (the previous first group).
    final supportY = t.getTopLeft(find.text('خيارات الدعم')).dy;
    final syncY = t.getTopLeft(find.text('الحسابات والمزامنة')).dy;
    expect(supportY, lessThan(syncY));

    await t.tap(find.text('خيارات الدعم'));
    await t.pump();
    expect(opened, 'support');
  });
}
