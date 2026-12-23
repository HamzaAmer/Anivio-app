import 'package:anivio/data/episode_reminder.dart';
import 'package:anivio/data/my_list.dart';
import 'package:flutter_test/flutter_test.dart';

ListEntry entry(int id, {bool manga = false, String status = 'watching'}) =>
    ListEntry(
      id: id,
      manga: manga,
      title: 'Work $id',
      cover: '',
      status: status,
    );

void main() {
  final now = DateTime(2026, 12, 23, 14);

  test('plans only future anime the user follows, soonest first', () {
    final plan = planEpisodeAlerts(
      entries: [
        entry(1),
        entry(2, status: 'planned'),
        entry(3, manga: true),
        entry(4, status: 'completed'),
        entry(5), // past airing
        entry(6), // no known airing
        entry(-7), // synthetic id, no AniList airing
      ],
      upcoming: {
        1: (episode: 12, at: now.add(const Duration(days: 2))),
        2: (episode: 3, at: now.add(const Duration(hours: 5))),
        3: (episode: 9, at: now.add(const Duration(hours: 1))),
        4: (episode: 9, at: now.add(const Duration(hours: 1))),
        5: (episode: 9, at: now.subtract(const Duration(hours: 1))),
      },
      now: now,
    );
    expect(plan.map((a) => a.mediaId), [2, 1]);
    expect(plan.first.episode, 3);
  });

  test('caps the plan under the iOS pending limit', () {
    final plan = planEpisodeAlerts(
      entries: [for (var i = 1; i <= 80; i++) entry(i)],
      upcoming: {
        for (var i = 1; i <= 80; i++)
          i: (episode: 1, at: now.add(Duration(hours: i))),
      },
      now: now,
    );
    expect(plan.length, 50);
    expect(plan.first.mediaId, 1);
  });
}
