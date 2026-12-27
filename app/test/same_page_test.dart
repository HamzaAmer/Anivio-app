import 'package:anivio/data/same_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SamePagePoll.fromJson', () {
    test('hidden aggregates before reveal', () {
      final poll = SamePagePoll.fromJson({
        'id': 'p1',
        'question': 'شن بيصير؟',
        'options': ['أ', 'ب'],
        'my_option': 1,
        'revealed': false,
        'correct_option': null,
        'counts': null,
      })!;
      expect(poll.myOption, 1);
      expect(poll.revealed, isFalse);
      expect(poll.correctOption, isNull);
      expect(poll.counts, isEmpty);
    });

    test('revealed shares', () {
      final poll = SamePagePoll.fromJson({
        'id': 'p1',
        'question': '؟',
        'options': ['أ', 'ب'],
        'revealed': true,
        'correct_option': 0,
        'counts': [3, 1],
      })!;
      expect(poll.share(0), 0.75);
      expect(poll.share(1), 0.25);
    });

    test('garbage is null', () {
      expect(SamePagePoll.fromJson(null), isNull);
      expect(SamePagePoll.fromJson({'id': 4}), isNull);
    });
  });

  group('SamePageReaction.atLabel', () {
    test('episode timestamp', () {
      const r = SamePageReaction(
        id: 'r',
        username: 'x',
        body: 'b',
        atSeconds: 754,
      );
      expect(r.atLabel, '12:34');
    });
    test('chapter page', () {
      const r = SamePageReaction(id: 'r', username: 'x', body: 'b', atPage: 7);
      expect(r.atLabel, 'صفحة 7');
    });
  });
}
