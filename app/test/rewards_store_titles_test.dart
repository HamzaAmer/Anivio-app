import 'dart:io';

import 'package:anivio/data/rewards.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

RewardsState _state({
  Map<String, int> stats = const {},
  List<String> inventory = const ['mia_calm'],
  String? equippedCompanion,
}) => RewardsState.fromJson({
  'inventory': inventory,
  'equipped': {
    'companion': equippedCompanion,
    'mia_motion': 'mia_calm',
    'title_id': 'title_beginning',
  },
  'titles_unlocked': ['title_beginning'],
  'stats': stats,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    companionOverride.value = null;
    rewardsState.value = null;
    rewardsToast.value = null;
  });
  tearDown(() {
    companionOverride.value = null;
    rewardsState.value = null;
  });

  group('preview catalog literal', () {
    test('15 purchasable looks + 12 earned companions', () {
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
      // Companions are earned, never sold: price 0 everywhere.
      for (final item in rewardCatalog.where(
        (i) => i.category == RewardCategory.companion,
      )) {
        expect(item.price, 0, reason: item.id);
      }
      expect(price('mia_calm'), 0);
      expect(price('mia_jump'), 300);
      expect(price('mia_spin'), 450);
      expect(price('mia_sleepy'), 300);
    });

    test('Dart catalog matches SQL 0021 catalog (no companions)', () {
      final sql = File(
        '../supabase/migrations/0021_companions_achievements.sql',
      ).readAsStringSync();
      final rows = RegExp(r"\('([a-z_]+)','([a-z_]+)',(\d+)\)")
          .allMatches(sql)
          .toList();
      final purchasable = rewardCatalog
          .where((i) => i.category != RewardCategory.companion)
          .toList();
      expect(rows.length, purchasable.length);
      expect(rows.any((r) => r.group(1)!.startsWith('companion_')), isFalse);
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

  group('companion achievements', () {
    test('twelve exact thresholds, description = requirement', () {
      const expected = {
        'companion_kai': (100, 'episodes'),
        'companion_yuna': (7, 'streak'),
        'companion_ren': (500, 'chapters'),
        'companion_saki': (50, 'comments'),
        'companion_taro': (1, 'completed'),
        'companion_mika': (25, 'episodes'),
        'companion_haru': (100, 'chapters'),
        'companion_noa': (10, 'completed'),
        'companion_layla': (30, 'streak'),
        'companion_jin': (500, 'episodes'),
        'companion_aya': (1000, 'chapters'),
        'companion_kuro': (25, 'completed'),
      };
      expect(expected.length, 12);
      for (final e in expected.entries) {
        final item = rewardItemById(e.key)!;
        final a = companionAchievement(item)!;
        expect(a.goal, e.value.$1, reason: e.key);
        expect(a.statKey, e.value.$2, reason: e.key);
        expect(a.requirement, item.description, reason: e.key);
        expect(a.requirement, isNotEmpty, reason: e.key);
      }
      expect(rewardItemById('companion_kai')!.description, 'شاهد 100 حلقة');
      // Non-companions have no achievement.
      expect(companionAchievement(rewardItemById('frame_sakura')!), isNull);
    });

    test('SQL 0021 unlock thresholds match Dart goals', () {
      final sql = File(
        '../supabase/migrations/0021_companions_achievements.sql',
      ).readAsStringSync();
      final rows = RegExp(r"select '(companion_[a-z]+)' where [^\n]*>= (\d+)")
          .allMatches(sql)
          .toList();
      expect(rows.length, 12);
      for (final row in rows) {
        final item = rewardItemById(row.group(1))!;
        expect(
          companionAchievement(item)!.goal,
          int.parse(row.group(2)!),
          reason: row.group(1),
        );
      }
    });

    test('earned by stats or inventory, progress clamped', () {
      final kai = rewardItemById('companion_kai')!;
      final ren = rewardItemById('companion_ren')!;
      final byStats = _state(stats: {'episodes': 250, 'chapters': 142});
      expect(byStats.isCompanionEarned(kai), isTrue);
      expect(byStats.companionProgress(kai), 100);
      expect(byStats.isCompanionEarned(ren), isFalse);
      expect(byStats.companionProgress(ren), 142);
      final byInventory = _state(inventory: ['mia_calm', 'companion_ren']);
      expect(byInventory.isCompanionEarned(ren), isTrue);
      expect(byInventory.companionProgress(ren), 500);
      final frame = rewardItemById('frame_sakura')!;
      expect(byStats.isCompanionEarned(frame), isFalse);
      expect(byStats.companionProgress(frame), 0);
    });

    test('buy refuses companions', () async {
      final kai = rewardItemById('companion_kai')!;
      expect(await RewardsRepository.instance.buy(kai), -1);
      expect(rewardsToast.value, 'الرفقاء ينكسبوا بالإنجازات، ما ينشروش');
    });
  });

  group('effective companion', () {
    final kai = rewardItemById('companion_kai')!;
    final mika = rewardItemById('companion_mika')!;

    test('equipped earned shows; equipped unearned hides', () {
      final earned = _state(
        stats: {'episodes': 100},
        equippedCompanion: 'companion_kai',
      );
      expect(earned.effectiveCompanionId, 'companion_kai');
      expect(earned.effectiveCompanion!.name, 'كاي');
      final unearned = _state(equippedCompanion: 'companion_kai');
      expect(unearned.effectiveCompanionId, isNull);
      expect(unearned.effectiveCompanion, isNull);
    });

    test('override wins, empty sentinel is Mia, unearned falls back', () {
      final s = _state(
        stats: {'episodes': 100},
        equippedCompanion: 'companion_mika',
      );
      companionOverride.value = 'companion_kai';
      expect(s.effectiveCompanionId, 'companion_kai');
      companionOverride.value = '';
      expect(s.effectiveCompanionId, isNull);
      companionOverride.value = 'companion_jin'; // not earned
      expect(s.effectiveCompanionId, 'companion_mika');
    });

    test('selectCompanion earned, unearned, and back to Mia', () async {
      rewardsState.value = _state(
        stats: {'episodes': 100},
        equippedCompanion: 'companion_mika',
      );
      expect(await RewardsRepository.instance.selectCompanion(kai), isTrue);
      expect(companionOverride.value, 'companion_kai');
      expect(rewardsState.value!.effectiveCompanionId, 'companion_kai');
      expect(rewardsToast.value, 'رفيقك توا «كاي» 🌸');

      final jin = rewardItemById('companion_jin')!;
      expect(await RewardsRepository.instance.selectCompanion(jin), isFalse);
      expect(companionOverride.value, 'companion_kai');

      expect(await RewardsRepository.instance.selectCompanion(null), isTrue);
      expect(companionOverride.value, '');
      expect(rewardsState.value!.equipped.companion, isNull);
      expect(rewardsState.value!.effectiveCompanionId, isNull);
      expect(rewardsToast.value, 'رجعت ميا 🌸');
      expect(mika.name, 'ميكا');
    });
  });

  group('streakLit', () {
    String day(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-'
        '${d.month.toString().padLeft(2, '0')}-'
        '${d.day.toString().padLeft(2, '0')}';
    RewardsState streak(int days, DateTime? last) => RewardsState.fromJson({
      'streak_days': days,
      if (last != null) 'last_active_day': day(last),
      'inventory': ['mia_calm'],
      'equipped': {'mia_motion': 'mia_calm', 'title_id': 'title_beginning'},
      'titles_unlocked': ['title_beginning'],
      'stats': {'streak': days},
    });

    test('today/yesterday lit, older extinguished, null falls back', () {
      final now = DateTime.now();
      expect(streak(6, now).lastActiveDay!.day, now.day);
      expect(streak(6, now).streakLit, isTrue);
      expect(
        streak(6, now.subtract(const Duration(days: 1))).streakLit,
        isTrue,
      );
      expect(
        streak(6, now.subtract(const Duration(days: 2))).streakLit,
        isFalse,
      );
      expect(streak(6, null).lastActiveDay, isNull);
      expect(streak(6, null).streakLit, isTrue);
      expect(streak(0, now).streakLit, isFalse);
    });
  });
}
