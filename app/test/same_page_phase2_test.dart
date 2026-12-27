import 'package:anivio/data/same_page.dart';
import 'package:anivio/screens/same_page_phase2.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('title ladder from real points', () {
    expect(samePageTitle(0), 'وافد جديد');
    expect(samePageTitle(25), 'صاحب توقّع');
    expect(samePageTitle(500), 'حارس الصفحة');
  });
  test('streak counts consecutive days, grace for today', () {
    final today = DateTime(2026, 12, 27);
    expect(
      samePageStreak([DateTime(2026, 12, 25), DateTime(2026, 12, 26)], today),
      2,
    );
    expect(samePageStreak([DateTime(2026, 12, 20)], today), 0);
  });
  test('privacy defaults: progress hidden, invites open', () {
    final p = SamePagePrivacy.fromJson(null);
    expect(p.shareProgress, isFalse);
    expect(p.acceptCompanions, isTrue);
    expect(p.copyWith(shareProgress: true).shareProgress, isTrue);
  });
  test('phase2 models parse', () {
    expect(SamePageCompanion.fromJson({'username': 'x'})!.username, 'x');
    expect(
      SamePageLeagueEntry.fromJson({'username': 'x', 'points': 30})!.points,
      30,
    );
    expect(SamePagePremiere.fromJson({'title': 't'})!.title, 't');
  });
}
