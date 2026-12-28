import 'dart:io';

import 'package:anivio/data/rewards.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('preview catalog literal', () {
    test('19 preview items + 8 extra approved companions', () {
      // Preview store showed 19 rows (4 companions); its build plan
      // names the twelve approved companions at the same price.
      expect(rewardCatalog.length, 27);
      expect(
        rewardCatalog.where((i) => i.category == RewardCategory.companion),
        hasLength(12),
      );
    });

    test('exact preview prices', () {
      int price(String id) => rewardItemById(id)!.price;
      expect(price('frame_sakura'), 200);
      expect(price('frame_gold'), 450);
      expect(price('frame_ice'), 300);
      expect(price('frame_winter'), 1000);
      expect(price('name_crimson'), 150);
      expect(price('name_gold'), 300);
      expect(price('name_sky'), 150);
      expect(price('name_violet'), 200);
      expect(price('bg_sakura_night'), 250);
      expect(price('bg_ocean'), 250);
      expect(price('bg_pink_dawn'), 400);
      expect(price('companion_kai'), 800);
      expect(price('companion_layla'), 800);
      expect(price('companion_kuro'), 800);
      expect(price('companion_saki'), 800);
      expect(price('mia_calm'), 0);
      expect(price('mia_jump'), 300);
      expect(price('mia_spin'), 450);
      expect(price('mia_sleepy'), 300);
    });

    test('Dart catalog matches SQL catalog prices', () {
      final sql = File('../supabase/migrations/0019_rewards_store_titles.sql')
          .readAsStringSync();
      final rows = RegExp(r"\('([a-z_]+)','([a-z_]+)',(\d+)\)")
          .allMatches(sql)
          .toList();
      expect(rows.length, rewardCatalog.length);
      for (final row in rows) {
        final item = rewardItemById(row.group(1));
        expect(item, isNotNull, reason: row.group(1));
        expect(item!.category.serverKey, row.group(2));
        expect(item.price, int.parse(row.group(3)!));
      }
    });

    test('companion assets exist', () {
      for (final item in rewardCatalog.where(
        (i) => i.category == RewardCategory.companion,
      )) {
        expect(File(item.asset!).existsSync(), isTrue, reason: item.id);
      }
    });
  });

  group('titles literal', () {
    test('eight store titles plus door opener with preview goals', () {
      expect(rewardTitles.length, 9);
      expect(rewardTitleById('title_beginning')!.name, 'بداية الحكاية');
      expect(rewardTitleById('title_seven_days')!.goal, 7);
      expect(rewardTitleById('title_hundred_episodes')!.goal, 100);
      expect(rewardTitleById('title_five_hundred_chapters')!.goal, 500);
      expect(rewardTitleById('title_ten_complete')!.goal, 10);
      expect(rewardTitleById('title_community_voice')!.goal, 50);
      expect(rewardTitleById('title_season_legend')!.name, 'أسطورة الموسم');
      expect(rewardTitleById('title_door_opener')!.name, 'فاتح الأبواب');
      expect(rewardTitleById('title_door_opener')!.goal, 14);
    });

    test('nearest title excludes legend, picks highest fraction', () {
      final state = RewardsState.fromJson({
        'balance': 420,
        'streak_days': 6,
        'quests': {'episode': false, 'chapter': true, 'comment': false},
        'inventory': ['mia_calm'],
        'equipped': {'mia_motion': 'mia_calm', 'title_id': 'title_beginning'},
        'titles_unlocked': ['title_beginning', 'title_first_complete'],
        'stats': {
          'episodes': 87,
          'chapters': 142,
          'completed': 4,
          'comments': 12,
          'streak': 6,
        },
      });
      expect(state.questsDone, 1);
      expect(state.questsLeft, 2);
      // 87/100 episodes beats 6/7 streak.
      expect(state.nearestTitle!.id, 'title_hundred_episodes');
      expect(state.titleProgress(rewardTitleById('title_seven_days')!), 6);
    });
  });

  group('leaderboard parsing', () {
    test('rows, trend, me gap', () {
      final board = Leaderboard.fromJson({
        'week_days_left': 3,
        'rows': [
          {
            'rank': 1,
            'user_id': 'a',
            'name': 'يوسف',
            'points': 342,
            'trend': 1,
            'is_me': false,
            'frame': 'frame_gold',
            'name_color': 'name_gold',
            'title_id': 'title_season_legend',
          },
          {
            'rank': 5,
            'user_id': 'me',
            'name': 'حمزة',
            'points': 214,
            'trend': null,
            'is_me': true,
            'title_id': 'title_beginning',
          },
        ],
        'me': {
          'rank': 5,
          'points': 214,
          'above_points': 231,
          'above_name': 'آدم',
        },
      });
      expect(board.rows.first.cosmetics.title!.name, 'أسطورة الموسم');
      expect(board.rows.last.isMe, isTrue);
      expect(board.myRank, 5);
      // Preview gap: above - me + 1 = 18.
      expect(board.abovePoints! - board.myPoints + 1, 18);
      expect(board.weekDaysLeft, 3);
    });
  });
}
