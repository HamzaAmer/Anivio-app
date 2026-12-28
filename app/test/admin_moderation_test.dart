import 'package:anivio/data/repositories/admin_repository.dart';
import 'package:anivio/design/anivio_icons.dart' show AnivioIcon;
import 'package:anivio/screens/admin_actions.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;

class _FakeAdmin implements AdminSource {
  _FakeAdmin(this.admin);
  final bool admin;
  @override
  String get me => 'me';
  @override
  final ValueNotifier<bool> isAdmin = ValueNotifier<bool>(false);
  @override
  Future<void> refreshStatus() async => isAdmin.value = admin;
  @override
  Future<void> deleteContent(String kind, String id) async {}
  @override
  Future<ModerationState> userModeration(String userId) async =>
      const ModerationState();
  @override
  Future<ModerationState> moderateUser(
    String userId,
    String action, {
    int? hours,
  }) async => const ModerationState();
}

void main() {
  test('moderation errors read in plain Arabic', () {
    expect(moderationErrorAr(Exception('user_muted')), contains('مكتوم'));
    expect(moderationErrorAr(Exception('user_banned')), contains('محظور'));
    expect(moderationErrorAr(Exception('offline')), isNull);
  });

  test('moderation state parses mute and ban', () {
    final state = ModerationState.parse({
      'muted_until': DateTime.now()
          .add(const Duration(hours: 2))
          .toIso8601String(),
      'banned': true,
    });
    expect(state.muted, isTrue);
    expect(state.banned, isTrue);
    expect(ModerationState.parse(null).banned, isFalse);
  });

  testWidgets('shield button hides for normal users, shows for admin', (
    tester,
  ) async {
    Future<void> pump(bool admin) => tester.pumpWidget(
      MaterialApp(
        home: AdminShieldButton(source: _FakeAdmin(admin), onTap: () {}),
      ),
    );
    await pump(false);
    await tester.pump();
    expect(find.byType(AnivioIcon), findsNothing);
    await pump(true);
    await tester.pump();
    expect(find.byType(AnivioIcon), findsOneWidget);
  });
}
