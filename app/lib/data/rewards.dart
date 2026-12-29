/// بتلات ساكورا — store, titles, leaderboards.
///
/// Approved preview `anivio-store-titles-preview`, implemented
/// literally: petals are earned only (episode +10, chapter +8,
/// comment +5, daily login +15, three daily quests +20, completed
/// work +50, daily cap 60 from episodes+chapters), spent on looks
/// only, and titles unlock from real achievements. Companions are
/// never sold either: each is earned by its own achievement (like
/// titles) and stays hidden until earned. The server
/// (migration 0019) owns the ledger, prices and unlocks; this file
/// mirrors the catalog for display and talks to its RPCs.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;

import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart' show AccountScope;
import 'assistant_name.dart' show assistantNameInline;
import 'app_state.dart' show supabase;

enum RewardCategory {
  frame,
  nameColor,
  background,
  companion,
  miaMotion,
  miaOutfit,
}

extension RewardCategoryLabel on RewardCategory {
  String get label => switch (this) {
    RewardCategory.frame => 'إطارات الصورة',
    RewardCategory.nameColor => 'ألوان الاسم',
    RewardCategory.background => 'خلفيات الملف',
    RewardCategory.companion => 'الرفقاء',
    RewardCategory.miaMotion => 'حركات المساعدة',
    RewardCategory.miaOutfit => 'ملابس المساعدة',
  };
  String get serverKey => switch (this) {
    RewardCategory.frame => 'frame',
    RewardCategory.nameColor => 'name_color',
    RewardCategory.background => 'background',
    RewardCategory.companion => 'companion',
    RewardCategory.miaMotion => 'mia_motion',
    RewardCategory.miaOutfit => 'mia_outfit',
  };
}

class RewardItem {
  const RewardItem(
    this.id,
    this.category,
    this.name,
    this.description,
    this.price, {
    this.colour,
    this.gradient,
    this.asset,
    this.dashed = false,
  });
  final String id;
  final RewardCategory category;
  final String name;
  final String description;
  final int price;

  /// Frame ring / name colour.
  final Color? colour;

  /// Profile background gradient (top → bottom).
  final List<Color>? gradient;

  /// Companion image asset.
  final String? asset;

  /// Seasonal winter frame ring.
  final bool dashed;
}

/// The preview catalog, exact names/descriptions/prices for the
/// purchasable looks. The twelve approved companions are here too,
/// but they are NOT for sale: price 0, description = the achievement
/// that earns them (see [companionAchievement]), and the store never
/// lists them.
const List<RewardItem> rewardCatalog = [
  // إطارات الصورة
  RewardItem(
    'frame_sakura',
    RewardCategory.frame,
    'إطار الساكورا',
    'حلقة وردية متوهجة ببتلات',
    200,
    colour: Color(0xFFFB4D6D),
  ),
  RewardItem(
    'frame_gold',
    RewardCategory.frame,
    'إطار الذهب',
    'حلقة ذهبية فخمة',
    450,
    colour: Color(0xFFF5C451),
  ),
  RewardItem(
    'frame_ice',
    RewardCategory.frame,
    'إطار الجليد',
    'أزرق سماوي هادي',
    300,
    colour: Color(0xFF38BDF8),
  ),
  RewardItem(
    'frame_winter',
    RewardCategory.frame,
    'إطار موسم الشتاء ',
    'نادر — يختفي من المتجر بعد الموسم',
    1000,
    colour: Color(0xFFE0F2FE),
    dashed: true,
  ),
  // ألوان الاسم
  RewardItem(
    'name_crimson',
    RewardCategory.nameColor,
    'اسم قرمزي',
    'لون Anivio الرسمي',
    150,
    colour: Color(0xFFFB4D6D),
  ),
  RewardItem(
    'name_gold',
    RewardCategory.nameColor,
    'اسم ذهبي',
    'يلمع في التعليقات',
    300,
    colour: Color(0xFFF5C451),
  ),
  RewardItem(
    'name_sky',
    RewardCategory.nameColor,
    'اسم سماوي',
    'أزرق فاتح مريح',
    150,
    colour: Color(0xFF7DD3FC),
  ),
  RewardItem(
    'name_violet',
    RewardCategory.nameColor,
    'اسم بنفسجي',
    'غامض وأنيق',
    200,
    colour: Color(0xFFC4B5FD),
  ),
  // خلفيات الملف
  RewardItem(
    'bg_sakura_night',
    RewardCategory.background,
    'ليل الساكورا',
    'تدرج قرمزي غامق خلف ملفك',
    250,
    gradient: [Color(0xFF3B0A1A), Color(0xFF12060C)],
  ),
  RewardItem(
    'bg_ocean',
    RewardCategory.background,
    'عمق المحيط',
    'أزرق غامق هادي',
    250,
    gradient: [Color(0xFF082F49), Color(0xFF04121F)],
  ),
  RewardItem(
    'bg_pink_dawn',
    RewardCategory.background,
    'فجر وردي',
    'تدرج دافي يفتح النفس',
    400,
    gradient: [Color(0xFF7C2D4E), Color(0xFF2A0E1C)],
  ),
  RewardItem(
    'frame_gen_01',
    RewardCategory.frame,
    'إطار مزخرف 1',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    200,
    asset: 'assets/store/frame_01.webp',
  ),
  RewardItem(
    'frame_gen_02',
    RewardCategory.frame,
    'إطار مزخرف 2',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    300,
    asset: 'assets/store/frame_02.webp',
  ),
  RewardItem(
    'frame_gen_03',
    RewardCategory.frame,
    'إطار مزخرف 3',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    450,
    asset: 'assets/store/frame_03.webp',
  ),
  RewardItem(
    'frame_gen_04',
    RewardCategory.frame,
    'إطار مزخرف 4',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    600,
    asset: 'assets/store/frame_04.webp',
  ),
  RewardItem(
    'frame_gen_05',
    RewardCategory.frame,
    'إطار مزخرف 5',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    200,
    asset: 'assets/store/frame_05.webp',
  ),
  RewardItem(
    'frame_gen_06',
    RewardCategory.frame,
    'إطار مزخرف 6',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    300,
    asset: 'assets/store/frame_06.webp',
  ),
  RewardItem(
    'frame_gen_07',
    RewardCategory.frame,
    'إطار مزخرف 7',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    450,
    asset: 'assets/store/frame_07.webp',
  ),
  RewardItem(
    'frame_gen_08',
    RewardCategory.frame,
    'إطار مزخرف 8',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    600,
    asset: 'assets/store/frame_08.webp',
  ),
  RewardItem(
    'frame_gen_09',
    RewardCategory.frame,
    'إطار مزخرف 9',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    200,
    asset: 'assets/store/frame_09.webp',
  ),
  RewardItem(
    'frame_gen_10',
    RewardCategory.frame,
    'إطار مزخرف 10',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    300,
    asset: 'assets/store/frame_10.webp',
  ),
  RewardItem(
    'frame_gen_11',
    RewardCategory.frame,
    'إطار مزخرف 11',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    450,
    asset: 'assets/store/frame_11.webp',
  ),
  RewardItem(
    'frame_gen_12',
    RewardCategory.frame,
    'إطار مزخرف 12',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    600,
    asset: 'assets/store/frame_12.webp',
  ),
  RewardItem(
    'frame_gen_13',
    RewardCategory.frame,
    'إطار مزخرف 13',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    200,
    asset: 'assets/store/frame_13.webp',
  ),
  RewardItem(
    'frame_gen_14',
    RewardCategory.frame,
    'إطار مزخرف 14',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    300,
    asset: 'assets/store/frame_14.webp',
  ),
  RewardItem(
    'frame_gen_15',
    RewardCategory.frame,
    'إطار مزخرف 15',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    450,
    asset: 'assets/store/frame_15.webp',
  ),
  RewardItem(
    'frame_gen_16',
    RewardCategory.frame,
    'إطار مزخرف 16',
    'إطار مولّد يظهر حول صورتك في كل مكان',
    600,
    asset: 'assets/store/frame_16.webp',
  ),
  RewardItem(
    'bg_gen_01',
    RewardCategory.background,
    'خلفية مرسومة 1',
    'شريط خلفية يذوب في سواد ملفك',
    250,
    asset: 'assets/store/bg_01.webp',
  ),
  RewardItem(
    'bg_gen_02',
    RewardCategory.background,
    'خلفية مرسومة 2',
    'شريط خلفية يذوب في سواد ملفك',
    350,
    asset: 'assets/store/bg_02.webp',
  ),
  RewardItem(
    'bg_gen_03',
    RewardCategory.background,
    'خلفية مرسومة 3',
    'شريط خلفية يذوب في سواد ملفك',
    500,
    asset: 'assets/store/bg_03.webp',
  ),
  RewardItem(
    'bg_gen_04',
    RewardCategory.background,
    'خلفية مرسومة 4',
    'شريط خلفية يذوب في سواد ملفك',
    750,
    asset: 'assets/store/bg_04.webp',
  ),
  RewardItem(
    'bg_gen_05',
    RewardCategory.background,
    'خلفية مرسومة 5',
    'شريط خلفية يذوب في سواد ملفك',
    250,
    asset: 'assets/store/bg_05.webp',
  ),
  RewardItem(
    'bg_gen_06',
    RewardCategory.background,
    'خلفية مرسومة 6',
    'شريط خلفية يذوب في سواد ملفك',
    350,
    asset: 'assets/store/bg_06.webp',
  ),
  RewardItem(
    'bg_gen_07',
    RewardCategory.background,
    'خلفية مرسومة 7',
    'شريط خلفية يذوب في سواد ملفك',
    500,
    asset: 'assets/store/bg_07.webp',
  ),
  RewardItem(
    'bg_gen_08',
    RewardCategory.background,
    'خلفية مرسومة 8',
    'شريط خلفية يذوب في سواد ملفك',
    750,
    asset: 'assets/store/bg_08.webp',
  ),
  RewardItem(
    'bg_gen_09',
    RewardCategory.background,
    'خلفية مرسومة 9',
    'شريط خلفية يذوب في سواد ملفك',
    250,
    asset: 'assets/store/bg_09.webp',
  ),
  RewardItem(
    'bg_gen_10',
    RewardCategory.background,
    'خلفية مرسومة 10',
    'شريط خلفية يذوب في سواد ملفك',
    350,
    asset: 'assets/store/bg_10.webp',
  ),
  RewardItem(
    'bg_gen_11',
    RewardCategory.background,
    'خلفية مرسومة 11',
    'شريط خلفية يذوب في سواد ملفك',
    500,
    asset: 'assets/store/bg_11.webp',
  ),
  RewardItem(
    'bg_gen_12',
    RewardCategory.background,
    'خلفية مرسومة 12',
    'شريط خلفية يذوب في سواد ملفك',
    750,
    asset: 'assets/store/bg_12.webp',
  ),
  RewardItem(
    'bg_gen_13',
    RewardCategory.background,
    'خلفية مرسومة 13',
    'شريط خلفية يذوب في سواد ملفك',
    250,
    asset: 'assets/store/bg_13.webp',
  ),
  RewardItem(
    'bg_gen_14',
    RewardCategory.background,
    'خلفية مرسومة 14',
    'شريط خلفية يذوب في سواد ملفك',
    350,
    asset: 'assets/store/bg_14.webp',
  ),
  RewardItem(
    'bg_gen_15',
    RewardCategory.background,
    'خلفية مرسومة 15',
    'شريط خلفية يذوب في سواد ملفك',
    500,
    asset: 'assets/store/bg_15.webp',
  ),
  RewardItem(
    'bg_gen_16',
    RewardCategory.background,
    'خلفية مرسومة 16',
    'شريط خلفية يذوب في سواد ملفك',
    750,
    asset: 'assets/store/bg_16.webp',
  ),
  // الرفقاء — الاثنا عشر المعتمدون، ينكسبوا بالإنجازات ما ينشروش
  RewardItem(
    'companion_kai',
    RewardCategory.companion,
    'كاي',
    'شاهد 100 حلقة',
    0,
    asset: 'assets/companions/kai.webp',
  ),
  RewardItem(
    'companion_yuna',
    RewardCategory.companion,
    'يونا',
    'سلسلة دخول 7 أيام',
    0,
    asset: 'assets/companions/yuna.webp',
  ),
  RewardItem(
    'companion_ren',
    RewardCategory.companion,
    'رين',
    'اقرأ 500 فصل',
    0,
    asset: 'assets/companions/ren.webp',
  ),
  RewardItem(
    'companion_saki',
    RewardCategory.companion,
    'ساكي',
    'انشر 50 تعليق',
    0,
    asset: 'assets/companions/saki.webp',
  ),
  RewardItem(
    'companion_taro',
    RewardCategory.companion,
    'تارو',
    'أكمل عمل واحد من أوله لآخره',
    0,
    asset: 'assets/companions/taro.webp',
  ),
  RewardItem(
    'companion_mika',
    RewardCategory.companion,
    'ميكا',
    'شاهد 25 حلقة',
    0,
    asset: 'assets/companions/mika.webp',
  ),
  RewardItem(
    'companion_haru',
    RewardCategory.companion,
    'هارو',
    'اقرأ 100 فصل',
    0,
    asset: 'assets/companions/haru.webp',
  ),
  RewardItem(
    'companion_noa',
    RewardCategory.companion,
    'نوا',
    'أكمل 10 أعمال',
    0,
    asset: 'assets/companions/noa.webp',
  ),
  RewardItem(
    'companion_layla',
    RewardCategory.companion,
    'ليلى',
    'سلسلة دخول 30 يوم',
    0,
    asset: 'assets/companions/layla.webp',
  ),
  RewardItem(
    'companion_jin',
    RewardCategory.companion,
    'جين',
    'شاهد 500 حلقة',
    0,
    asset: 'assets/companions/jin.webp',
  ),
  RewardItem(
    'companion_aya',
    RewardCategory.companion,
    'آيا',
    'اقرأ 1000 فصل',
    0,
    asset: 'assets/companions/aya.webp',
  ),
  RewardItem(
    'companion_kuro',
    RewardCategory.companion,
    'كورو',
    'أكمل 25 عمل',
    0,
    asset: 'assets/companions/kuro.webp',
  ),
  // حركات ميا
  RewardItem(
    'mia_calm',
    RewardCategory.miaMotion,
    'التمايل الهادي',
    'حركة ميا الأصلية',
    0,
  ),
  RewardItem(
    'mia_jump',
    RewardCategory.miaMotion,
    'قفزة الفرح',
    'ميا تنط كل ما تشوفك',
    300,
  ),
  RewardItem(
    'mia_spin',
    RewardCategory.miaMotion,
    'دوّارة البتلات',
    'ميا تدور زي بتلة في الهواء',
    450,
  ),
  RewardItem(
    'mia_sleepy',
    RewardCategory.miaMotion,
    'غفوة ميا',
    'تمايل نعسان بطيء',
    300,
  ),
  RewardItem(
    'outfit_01',
    RewardCategory.miaOutfit,
    'زي المساعدة 1',
    'يظهر على المساعدة العائمة وفي المحادثة',
    300,
    asset: 'assets/store/outfit_01.webp',
  ),
  RewardItem(
    'outfit_02',
    RewardCategory.miaOutfit,
    'زي المساعدة 2',
    'يظهر على المساعدة العائمة وفي المحادثة',
    450,
    asset: 'assets/store/outfit_02.webp',
  ),
  RewardItem(
    'outfit_03',
    RewardCategory.miaOutfit,
    'زي المساعدة 3',
    'يظهر على المساعدة العائمة وفي المحادثة',
    650,
    asset: 'assets/store/outfit_03.webp',
  ),
  RewardItem(
    'outfit_04',
    RewardCategory.miaOutfit,
    'زي المساعدة 4',
    'يظهر على المساعدة العائمة وفي المحادثة',
    900,
    asset: 'assets/store/outfit_04.webp',
  ),
  RewardItem(
    'outfit_05',
    RewardCategory.miaOutfit,
    'زي المساعدة 5',
    'يظهر على المساعدة العائمة وفي المحادثة',
    300,
    asset: 'assets/store/outfit_05.webp',
  ),
  RewardItem(
    'outfit_06',
    RewardCategory.miaOutfit,
    'زي المساعدة 6',
    'يظهر على المساعدة العائمة وفي المحادثة',
    450,
    asset: 'assets/store/outfit_06.webp',
  ),
  RewardItem(
    'outfit_07',
    RewardCategory.miaOutfit,
    'زي المساعدة 7',
    'يظهر على المساعدة العائمة وفي المحادثة',
    650,
    asset: 'assets/store/outfit_07.webp',
  ),
  RewardItem(
    'outfit_08',
    RewardCategory.miaOutfit,
    'زي المساعدة 8',
    'يظهر على المساعدة العائمة وفي المحادثة',
    900,
    asset: 'assets/store/outfit_08.webp',
  ),
  RewardItem(
    'outfit_09',
    RewardCategory.miaOutfit,
    'زي المساعدة 9',
    'يظهر على المساعدة العائمة وفي المحادثة',
    300,
    asset: 'assets/store/outfit_09.webp',
  ),
  RewardItem(
    'outfit_10',
    RewardCategory.miaOutfit,
    'زي المساعدة 10',
    'يظهر على المساعدة العائمة وفي المحادثة',
    450,
    asset: 'assets/store/outfit_10.webp',
  ),
  RewardItem(
    'outfit_11',
    RewardCategory.miaOutfit,
    'زي المساعدة 11',
    'يظهر على المساعدة العائمة وفي المحادثة',
    650,
    asset: 'assets/store/outfit_11.webp',
  ),
  RewardItem(
    'outfit_12',
    RewardCategory.miaOutfit,
    'زي المساعدة 12',
    'يظهر على المساعدة العائمة وفي المحادثة',
    900,
    asset: 'assets/store/outfit_12.webp',
  ),
  RewardItem(
    'outfit_13',
    RewardCategory.miaOutfit,
    'زي المساعدة 13',
    'يظهر على المساعدة العائمة وفي المحادثة',
    300,
    asset: 'assets/store/outfit_13.webp',
  ),
  RewardItem(
    'outfit_14',
    RewardCategory.miaOutfit,
    'زي المساعدة 14',
    'يظهر على المساعدة العائمة وفي المحادثة',
    450,
    asset: 'assets/store/outfit_14.webp',
  ),
  RewardItem(
    'outfit_15',
    RewardCategory.miaOutfit,
    'زي المساعدة 15',
    'يظهر على المساعدة العائمة وفي المحادثة',
    650,
    asset: 'assets/store/outfit_15.webp',
  ),
  RewardItem(
    'outfit_16',
    RewardCategory.miaOutfit,
    'زي المساعدة 16',
    'يظهر على المساعدة العائمة وفي المحادثة',
    900,
    asset: 'assets/store/outfit_16.webp',
  ),
  RewardItem(
    'outfit_17',
    RewardCategory.miaOutfit,
    'زي المساعدة 17',
    'يظهر على المساعدة العائمة وفي المحادثة',
    300,
    asset: 'assets/store/outfit_17.webp',
  ),
  RewardItem(
    'outfit_18',
    RewardCategory.miaOutfit,
    'زي المساعدة 18',
    'يظهر على المساعدة العائمة وفي المحادثة',
    450,
    asset: 'assets/store/outfit_18.webp',
  ),
  RewardItem(
    'outfit_19',
    RewardCategory.miaOutfit,
    'زي المساعدة 19',
    'يظهر على المساعدة العائمة وفي المحادثة',
    650,
    asset: 'assets/store/outfit_19.webp',
  ),
  RewardItem(
    'outfit_20',
    RewardCategory.miaOutfit,
    'زي المساعدة 20',
    'يظهر على المساعدة العائمة وفي المحادثة',
    900,
    asset: 'assets/store/outfit_20.webp',
  ),
  RewardItem(
    'outfit_21',
    RewardCategory.miaOutfit,
    'زي المساعدة 21',
    'يظهر على المساعدة العائمة وفي المحادثة',
    300,
    asset: 'assets/store/outfit_21.webp',
  ),
  RewardItem(
    'outfit_22',
    RewardCategory.miaOutfit,
    'زي المساعدة 22',
    'يظهر على المساعدة العائمة وفي المحادثة',
    450,
    asset: 'assets/store/outfit_22.webp',
  ),
  RewardItem(
    'outfit_23',
    RewardCategory.miaOutfit,
    'زي المساعدة 23',
    'يظهر على المساعدة العائمة وفي المحادثة',
    650,
    asset: 'assets/store/outfit_23.webp',
  ),
  RewardItem(
    'outfit_24',
    RewardCategory.miaOutfit,
    'زي المساعدة 24',
    'يظهر على المساعدة العائمة وفي المحادثة',
    900,
    asset: 'assets/store/outfit_24.webp',
  ),
];

RewardItem? rewardItemById(String? id) {
  if (id == null) return null;
  for (final item in rewardCatalog) {
    if (item.id == id) return item;
  }
  return null;
}

/// The achievement that earns one companion. Companions are earned
/// exactly like titles — never bought, hidden until earned.
class CompanionAchievement {
  const CompanionAchievement(this.goal, this.statKey, this.requirement);
  final int goal;

  /// Key into [RewardsState.stats] ('episodes', 'chapters',
  /// 'completed', 'comments', 'streak').
  final String statKey;

  /// Arabic requirement line, also the catalog description.
  final String requirement;
}

const Map<String, CompanionAchievement> _companionAchievements = {
  'companion_kai': CompanionAchievement(100, 'episodes', 'شاهد 100 حلقة'),
  'companion_yuna': CompanionAchievement(7, 'streak', 'سلسلة دخول 7 أيام'),
  'companion_ren': CompanionAchievement(500, 'chapters', 'اقرأ 500 فصل'),
  'companion_saki': CompanionAchievement(50, 'comments', 'انشر 50 تعليق'),
  'companion_taro': CompanionAchievement(
    1,
    'completed',
    'أكمل عمل واحد من أوله لآخره',
  ),
  'companion_mika': CompanionAchievement(25, 'episodes', 'شاهد 25 حلقة'),
  'companion_haru': CompanionAchievement(100, 'chapters', 'اقرأ 100 فصل'),
  'companion_noa': CompanionAchievement(10, 'completed', 'أكمل 10 أعمال'),
  'companion_layla': CompanionAchievement(30, 'streak', 'سلسلة دخول 30 يوم'),
  'companion_jin': CompanionAchievement(500, 'episodes', 'شاهد 500 حلقة'),
  'companion_aya': CompanionAchievement(1000, 'chapters', 'اقرأ 1000 فصل'),
  'companion_kuro': CompanionAchievement(25, 'completed', 'أكمل 25 عمل'),
};

/// The earning achievement for [item], or null when it is not a
/// companion.
CompanionAchievement? companionAchievement(RewardItem item) =>
    item.category == RewardCategory.companion
    ? _companionAchievements[item.id]
    : null;

enum TitleTier { gold, silver, rose }

class RewardTitle {
  const RewardTitle(
    this.id,
    this.name,
    this.tier,
    this.requirement,
    this.goal,
    this.statKey,
  );
  final String id;
  final String name;
  final TitleTier tier;
  final String requirement;
  final int goal;

  /// Key into [RewardsState.stats] ('episodes', 'chapters',
  /// 'completed', 'comments', 'streak', 'legend').
  final String statKey;
}

/// The eight preview titles, exact, plus «فاتح أبواب الفجر» from the
/// Mia Daily Door preview (14 door days, migration 0020).
const List<RewardTitle> rewardTitles = [
  RewardTitle(
    'title_beginning',
    'أول العهد',
    TitleTier.rose,
    'لقب كل من يبدأ معانا',
    1,
    'beginning',
  ),
  RewardTitle(
    'title_first_complete',
    'مُتمّ أول الحكايات',
    TitleTier.silver,
    'أكمل عمل واحد من أوله لآخره',
    1,
    'completed',
  ),
  RewardTitle(
    'title_seven_days',
    'حارس اللهب الأسبوعي',
    TitleTier.silver,
    'ادخل سبعة أيام ورا بعض',
    7,
    'streak',
  ),
  RewardTitle(
    'title_hundred_episodes',
    'عابر المئة ليلة',
    TitleTier.gold,
    'شاهد 100 حلقة كاملة',
    100,
    'episodes',
  ),
  RewardTitle(
    'title_five_hundred_chapters',
    'سيد المكتبة الصامتة',
    TitleTier.gold,
    'اقرأ 500 فصل',
    500,
    'chapters',
  ),
  RewardTitle(
    'title_ten_complete',
    'حامل الأساطير العشر',
    TitleTier.gold,
    'أكمل 10 أعمال',
    10,
    'completed',
  ),
  RewardTitle(
    'title_community_voice',
    'لسان المجتمع',
    TitleTier.silver,
    'انشر 50 تعليق',
    50,
    'comments',
  ),
  RewardTitle(
    'title_door_opener',
    'فاتح أبواب الفجر',
    TitleTier.gold,
    'افتح باب ميا 14 يوم',
    14,
    'door_days',
  ),
  RewardTitle(
    'title_season_legend',
    'ملك الموسم',
    TitleTier.gold,
    'تصدّر اللوحة الأسبوعية في نهاية الأسبوع — ويقعد عندك للأبد',
    1,
    'legend',
  ),
];

RewardTitle? rewardTitleById(String? id) {
  if (id == null) return null;
  for (final t in rewardTitles) {
    if (t.id == id) return t;
  }
  return null;
}

/// One user's equipped look, as shown beside their name.
class RewardCosmetics {
  const RewardCosmetics({
    this.frame,
    this.nameColor,
    this.background,
    this.companion,
    this.miaMotion = 'mia_calm',
    this.miaOutfit,
    this.titleId = 'title_beginning',
  });
  final String? frame;
  final String? nameColor;
  final String? background;
  final String? companion;
  final String miaMotion;
  final String? miaOutfit;
  final String titleId;

  factory RewardCosmetics.fromJson(Map<dynamic, dynamic> j) => RewardCosmetics(
    frame: j['frame'] as String?,
    nameColor: j['name_color'] as String?,
    background: j['background'] as String?,
    companion: j['companion'] as String?,
    miaMotion: (j['mia_motion'] as String?) ?? 'mia_calm',
    miaOutfit: j['mia_outfit'] as String?,
    titleId: (j['title_id'] as String?) ?? 'title_beginning',
  );

  Color? get frameColour => rewardItemById(frame)?.colour;
  Color? get nameColour => rewardItemById(nameColor)?.colour;
  RewardTitle? get title => rewardTitleById(titleId);
}

class RewardsState {
  const RewardsState({
    required this.balance,
    required this.lifetimePoints,
    required this.streakDays,
    required this.capUsed,
    required this.questEpisode,
    required this.questChapter,
    required this.questComment,
    required this.questBonus,
    required this.inventory,
    required this.equipped,
    required this.titlesUnlocked,
    required this.stats,
    required this.weeklyPoints,
    required this.weekDaysLeft,
    this.lastActiveDay,
  });

  final int balance;
  final int lifetimePoints;
  final int streakDays;
  final int capUsed;
  final bool questEpisode;
  final bool questChapter;
  final bool questComment;
  final bool questBonus;
  final Set<String> inventory;
  final RewardCosmetics equipped;
  final Set<String> titlesUnlocked;
  final Map<String, int> stats;
  final int weeklyPoints;
  final int weekDaysLeft;

  /// Server `last_active_day` (Africa/Tripoli date of the last
  /// daily login); null until migration 0021 supplies it.
  final DateTime? lastActiveDay;

  /// Is the streak fire lit? Lit only when the last active day is
  /// today or yesterday (local date ≈ Africa/Tripoli for the
  /// owner); a missed day extinguishes it even though [streakDays]
  /// still holds the old count until the next login resets it.
  /// Without [lastActiveDay] (pre-0021 server) fall back to the
  /// count alone.
  bool get streakLit {
    if (streakDays <= 0) return false;
    final last = lastActiveDay;
    if (last == null) return true;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(last.year, last.month, last.day);
    final diff = today.difference(day).inDays;
    return diff == 0 || diff == 1;
  }

  int get questsDone =>
      (questEpisode ? 1 : 0) + (questChapter ? 1 : 0) + (questComment ? 1 : 0);
  int get questsLeft => 3 - questsDone;

  /// Earned = already in the server inventory (granted by migration
  /// 0021, or bought before companions left the store) OR the real
  /// stat already reached the achievement goal — so a companion
  /// shows the moment it is earned, even before the next state load
  /// grants it server-side.
  bool isCompanionEarned(RewardItem item) {
    final achievement = companionAchievement(item);
    if (achievement == null) return false;
    return inventory.contains(item.id) ||
        (stats[achievement.statKey] ?? 0) >= achievement.goal;
  }

  /// Progress toward earning [item], clamped to the goal; an earned
  /// companion reads full even when granted via inventory alone.
  int companionProgress(RewardItem item) {
    final achievement = companionAchievement(item);
    if (achievement == null) return 0;
    if (isCompanionEarned(item)) return achievement.goal;
    return (stats[achievement.statKey] ?? 0).clamp(0, achievement.goal);
  }

  /// The companion actually shown: the local selection
  /// ([companionOverride]) when it names an earned companion, else
  /// the server-equipped companion when earned, else null (= Mia).
  /// The '' override sentinel means «back to Mia» and wins over a
  /// stale server-equipped companion (the server has no unequip).
  String? get effectiveCompanionId {
    final override = companionOverride.value;
    if (override == '') return null;
    if (override != null) {
      final item = rewardItemById(override);
      if (item != null && isCompanionEarned(item)) return override;
    }
    final equippedId = equipped.companion;
    if (equippedId != null) {
      final item = rewardItemById(equippedId);
      if (item != null && isCompanionEarned(item)) return equippedId;
    }
    return null;
  }

  RewardItem? get effectiveCompanion => rewardItemById(effectiveCompanionId);

  int titleProgress(RewardTitle t) {
    if (titlesUnlocked.contains(t.id)) return t.goal;
    return switch (t.statKey) {
      'beginning' => 1,
      'legend' => 0,
      _ => (stats[t.statKey] ?? 0).clamp(0, t.goal),
    };
  }

  /// أقرب لقب جاي — nearest locked title by fraction, legend excluded
  /// (the preview's profile card).
  RewardTitle? get nearestTitle {
    RewardTitle? best;
    var bestFrac = -1.0;
    for (final t in rewardTitles) {
      if (t.id == 'title_season_legend') continue;
      if (titlesUnlocked.contains(t.id)) continue;
      final frac = titleProgress(t) / t.goal;
      if (frac > bestFrac) {
        bestFrac = frac;
        best = t;
      }
    }
    return best;
  }

  factory RewardsState.fromJson(Map<dynamic, dynamic> j) {
    int n(Object? v) => v is num ? v.toInt() : 0;
    final quests = (j['quests'] as Map?) ?? const {};
    final statsRaw = (j['stats'] as Map?) ?? const {};
    return RewardsState(
      balance: n(j['balance']),
      lifetimePoints: n(j['lifetime_points']),
      streakDays: n(j['streak_days']),
      capUsed: n(j['cap_used']),
      questEpisode: quests['episode'] == true,
      questChapter: quests['chapter'] == true,
      questComment: quests['comment'] == true,
      questBonus: quests['bonus'] == true,
      inventory: {for (final v in (j['inventory'] as List? ?? const [])) '$v'},
      equipped: RewardCosmetics.fromJson((j['equipped'] as Map?) ?? const {}),
      titlesUnlocked: {
        for (final v in (j['titles_unlocked'] as List? ?? const [])) '$v',
      },
      stats: {for (final e in statsRaw.entries) '${e.key}': n(e.value)},
      weeklyPoints: n(j['weekly_points']),
      weekDaysLeft: n(j['week_days_left']),
      lastActiveDay: j['last_active_day'] is String
          ? DateTime.tryParse(j['last_active_day'] as String)
          : null,
    );
  }
}

class LeaderboardRow {
  const LeaderboardRow({
    required this.rank,
    required this.userId,
    required this.name,
    required this.avatarUrl,
    required this.points,
    required this.trend,
    required this.isMe,
    required this.cosmetics,
  });
  final int rank;
  final String userId;
  final String name;
  final String? avatarUrl;
  final int points;

  /// Rank movement vs the previous window; null = new / none.
  final int? trend;
  final bool isMe;
  final RewardCosmetics cosmetics;

  factory LeaderboardRow.fromJson(Map<dynamic, dynamic> j) => LeaderboardRow(
    rank: (j['rank'] as num?)?.toInt() ?? 0,
    userId: '${j['user_id'] ?? ''}',
    name: '${j['name'] ?? 'مستخدم'}',
    avatarUrl: j['avatar_url'] as String?,
    points: (j['points'] as num?)?.toInt() ?? 0,
    trend: (j['trend'] as num?)?.toInt(),
    isMe: j['is_me'] == true,
    cosmetics: RewardCosmetics.fromJson(j),
  );
}

class Leaderboard {
  const Leaderboard({
    required this.rows,
    required this.myRank,
    required this.myPoints,
    required this.abovePoints,
    required this.aboveName,
    required this.weekDaysLeft,
  });
  final List<LeaderboardRow> rows;
  final int? myRank;
  final int myPoints;
  final int? abovePoints;
  final String? aboveName;
  final int weekDaysLeft;

  factory Leaderboard.fromJson(Map<dynamic, dynamic> j) {
    final me = (j['me'] as Map?) ?? const {};
    return Leaderboard(
      rows: [
        for (final r in (j['rows'] as List? ?? const []))
          if (r is Map) LeaderboardRow.fromJson(r),
      ],
      myRank: (me['rank'] as num?)?.toInt(),
      myPoints: (me['points'] as num?)?.toInt() ?? 0,
      abovePoints: (me['above_points'] as num?)?.toInt(),
      aboveName: me['above_name'] as String?,
      weekDaysLeft: (j['week_days_left'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Live rewards state for the signed-in account. Null until loaded
/// (or when the server side is not applied yet — screens then show
/// an honest unavailable state, never invented numbers).
final ValueNotifier<RewardsState?> rewardsState = ValueNotifier<RewardsState?>(
  null,
);

/// Local companion selection, account-scoped in SharedPreferences
/// (loaded on rewards load, cleared in memory on sign-out):
/// null = no local selection (server-equipped decides),
/// '' = back to Mia, anything else = a companion item id.
/// Listeners that show the companion should watch this alongside
/// [rewardsState]; [RewardsState.effectiveCompanionId] reads it.
final ValueNotifier<String?> companionOverride = ValueNotifier<String?>(null);

const String _companionOverrideKey = 'companion_override_v1';

/// Last load failure, plain Arabic for the screens.
final ValueNotifier<String?> rewardsError = ValueNotifier<String?>(null);

/// Toast lines the shell shows (earn / unlock / rank-up), preview copy.
final ValueNotifier<String?> rewardsToast = ValueNotifier<String?>(null);

void _toast(String line) {
  rewardsToast.value = null;
  rewardsToast.value = line;
}

class RewardsRepository {
  RewardsRepository._();
  static final RewardsRepository instance = RewardsRepository._();

  bool get available => supabase.configured && supabase.signedIn;
  String? _loadedFor;
  Future<void>? _loading;
  final Map<String, RewardCosmetics> _cosmeticsCache = {};

  Future<void> load({bool force = false}) {
    if (!available) return Future.value();
    final me = supabase.session?.userId;
    if (!force && _loadedFor == me && rewardsState.value != null) {
      return Future.value();
    }
    return _loading ??= _load(me).whenComplete(() => _loading = null);
  }

  Future<void> _load(String? me) async {
    await _loadCompanionOverride(me);
    try {
      // In-app only: imported history never feeds reward stats.
      final raw = await supabase.rpc('rewards_state');
      if (supabase.session?.userId != me) return;
      rewardsState.value = RewardsState.fromJson(raw as Map<dynamic, dynamic>);
      rewardsError.value = null;
      _loadedFor = me;
    } catch (_) {
      if (supabase.session?.userId != me) return;
      rewardsState.value = null;
      rewardsError.value = 'المتجر مش متاح توا — حاول مرة ثانية.';
      _loadedFor = null;
    }
  }

  Future<void> _loadCompanionOverride(String? me) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (supabase.session?.userId != me) return;
      companionOverride.value = prefs.getString(
        AccountScope.key(_companionOverrideKey),
      );
    } catch (_) {
      // No local selection readable: server-equipped decides.
    }
  }

  Future<void> _persistCompanionOverride(String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AccountScope.key(_companionOverrideKey), value);
    } catch (_) {
      // The in-memory selection still stands for this session.
    }
  }

  /// Same state with a different equipped companion (local only).
  RewardsState _withEquippedCompanion(RewardsState s, String? companion) =>
      RewardsState(
        balance: s.balance,
        lifetimePoints: s.lifetimePoints,
        streakDays: s.streakDays,
        capUsed: s.capUsed,
        questEpisode: s.questEpisode,
        questChapter: s.questChapter,
        questComment: s.questComment,
        questBonus: s.questBonus,
        inventory: s.inventory,
        equipped: RewardCosmetics(
          frame: s.equipped.frame,
          nameColor: s.equipped.nameColor,
          background: s.equipped.background,
          companion: companion,
          miaMotion: s.equipped.miaMotion,
          miaOutfit: s.equipped.miaOutfit,
          titleId: s.equipped.titleId,
        ),
        titlesUnlocked: s.titlesUnlocked,
        stats: s.stats,
        weeklyPoints: s.weeklyPoints,
        weekDaysLeft: s.weekDaysLeft,
        lastActiveDay: s.lastActiveDay,
      );

  // Titles/companions count ONLY in-app watching/reading: stats
  // increment server-side in rewards_earn (deduped per unit).
  // Imported history is never synced into reward stats.

  /// Daily login +15 and streak. Called once per app open; the
  /// server dedupes by day.
  Future<void> dailyLogin() async {
    if (!available) return;
    try {
      final raw = await supabase.rpc('rewards_earn', {
        'p_kind': 'login',
        'p_ref': '',
      }) as Map<dynamic, dynamic>;
      final earned = (raw['earned'] as num?)?.toInt() ?? 0;
      if (earned > 0) {
        final streak = (raw['streak_days'] as num?)?.toInt() ?? 0;
        _toast(' يوم جديد! سلسلتك $streak أيام ومكافأة دخول +15 بتلة');
      }
      _announceTitles(raw);
    } catch (_) {}
    await load(force: true);
  }

  /// Earn for one completed unit. [kind]: episode/chapter/comment/
  /// complete. [ref] dedupes the unit on the server. Silent in the
  /// player/reader: the toast shows after exit (shell overlay is
  /// hidden over those screens).
  Future<void> earn(String kind, String ref) async {
    if (!available) return;
    try {
      var raw = await supabase.rpc('rewards_earn', {
        'p_kind': kind,
        'p_ref': ref,
      }) as Map<dynamic, dynamic>;
      // The server pays only for verified work (a real comment, a
      // synced progress row at/past the unit, a completed library
      // row). Progress sync can land a moment after the claim, so
      // an unverified answer retries twice before giving up — the
      // server wrote nothing for it, so retrying cannot double-pay.
      for (final wait in const [2, 5]) {
        if (raw['unverified'] != true) break;
        await Future<void>.delayed(Duration(seconds: wait));
        raw = await supabase.rpc('rewards_earn', {
          'p_kind': kind,
          'p_ref': ref,
        }) as Map<dynamic, dynamic>;
      }
      final earned = (raw['earned'] as num?)?.toInt() ?? 0;
      final bonus = (raw['quest_bonus'] as num?)?.toInt() ?? 0;
      if (raw['capped'] == true) {
        _toast('وصلت سقف اليوم من الحلقات والفصول ارجع بكرة، السلسلة أهم');
      } else if (earned > 0) {
        _toast(switch (kind) {
          'episode' => 'كملت حلقة +$earned بتلات',
          'chapter' => 'قريت فصل +$earned بتلات',
          'comment' => 'نشرت تعليق +$earned بتلات',
          'complete' => ' كملت عمل كامل! +$earned بتلة',
          _ => '+$earned بتلات ',
        });
      }
      if (bonus > 0) {
        _toast(' كملت مهام اليوم الثلاثة! مكافأة +$bonus بتلة');
      }
      _announceTitles(raw);
    } catch (_) {}
    await load(force: true);
  }

  void _announceTitles(Map<dynamic, dynamic> raw) {
    final fresh = raw['new_titles'];
    if (fresh is List) {
      for (final id in fresh) {
        final t = rewardTitleById('$id');
        if (t != null && t.id != 'title_beginning') {
          _toast(' لقب جديد انفتح: «${t.name}» — اختره من شاشة الألقاب');
        }
      }
    }
  }

  /// Buy + equip in one tap (preview). Returns missing petals when
  /// the balance is short, 0 on success, -1 on failure. Companions
  /// are never sold: refused here before any server call (and the
  /// server catalog no longer lists them either, migration 0021).
  Future<int> buy(RewardItem item) async {
    if (item.category == RewardCategory.companion) {
      _toast('الرفقاء ينكسبوا بالإنجازات، ما ينشروش');
      return -1;
    }
    try {
      final raw = await supabase.rpc('rewards_buy', {
        'p_item': item.id,
      }) as Map<dynamic, dynamic>;
      await load(force: true);
      if (raw['ok'] == true) {
        _toast('اشريت «${item.name}» تجهّز توا');
        return 0;
      }
      return (raw['missing'] as num?)?.toInt() ?? -1;
    } catch (_) {
      return -1;
    }
  }

  Future<bool> equip(RewardItem item) async {
    try {
      await supabase.rpc('rewards_equip', {'p_item': item.id});
      await load(force: true);
      _toast('جهّزت «${item.name}»');
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Choose the shown companion. [item] must already be earned
  /// ([RewardsState.isCompanionEarned]); null = back to Mia.
  ///
  /// The local selection ([companionOverride], account-scoped) is
  /// the source of truth on this device and stands even when the
  /// server equip fails — e.g. until migration 0021 is applied the
  /// RPC rejects companions, and the server has no unequip at all,
  /// so «back to Mia» is the '' override sentinel plus clearing the
  /// equipped companion locally. Returns false only when [item] is
  /// not an earned companion.
  Future<bool> selectCompanion(RewardItem? item) async {
    if (item == null) {
      companionOverride.value = '';
      await _persistCompanionOverride('');
      final s = rewardsState.value;
      if (s != null && s.equipped.companion != null) {
        rewardsState.value = _withEquippedCompanion(s, null);
      }
      _toast('رجعت $assistantNameInline');
      return true;
    }
    final s = rewardsState.value;
    if (s == null || !s.isCompanionEarned(item)) {
      _toast('الرفيق هذا ما انفتحش بعد — كمّل إنجازه الأول');
      return false;
    }
    companionOverride.value = item.id;
    await _persistCompanionOverride(item.id);
    if (available) {
      try {
        await supabase.rpc('rewards_equip', {'p_item': item.id});
      } catch (_) {
        // Local selection stands; the server catches up once 0021
        // is applied (equip unlocks first, then equips).
      }
    }
    _toast('رفيقك توا «${item.name}»');
    return true;
  }

  Future<bool> selectTitle(RewardTitle title) async {
    try {
      await supabase.rpc('rewards_select_title', {'p_title': title.id});
      await load(force: true);
      _toast('لقبك توا «${title.name}» يظهر جنب اسمك وين ما كنت');
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Leaderboard> leaderboard(String board) async {
    final raw = await supabase.rpc('rewards_leaderboard', {'p_board': board});
    return Leaderboard.fromJson(raw as Map<dynamic, dynamic>);
  }

  /// Equipped looks for comment/post authors, cached per account.
  Future<Map<String, RewardCosmetics>> cosmeticsFor(
    Iterable<String> userIds,
  ) async {
    final wanted = userIds.where((id) => id.isNotEmpty).toSet();
    final missing = wanted.where((id) => !_cosmeticsCache.containsKey(id));
    if (missing.isNotEmpty && available) {
      try {
        final raw = await supabase.rpc('rewards_cosmetics', {
          'p_user_ids': missing.toList(),
        });
        if (raw is List) {
          for (final r in raw) {
            if (r is Map) {
              _cosmeticsCache['${r['user_id']}'] = RewardCosmetics.fromJson(r);
            }
          }
        }
      } catch (_) {}
      for (final id in missing) {
        _cosmeticsCache.putIfAbsent(id, () => const RewardCosmetics());
      }
    }
    return {
      for (final id in wanted)
        id: _cosmeticsCache[id] ?? const RewardCosmetics(),
    };
  }

  void clearForSignOut() {
    // In-memory only: the persisted selection is account-scoped and
    // returns when the same account signs back in.
    companionOverride.value = null;
    rewardsState.value = null;
    rewardsError.value = null;
    _loadedFor = null;
    _cosmeticsCache.clear();
  }
}
