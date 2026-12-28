/// بتلات ساكورا — store, titles, leaderboards.
///
/// Approved preview `anivio-store-titles-preview`, implemented
/// literally: petals are earned only (episode +10, chapter +8,
/// comment +5, daily login +15, three daily quests +20, completed
/// work +50, daily cap 60 from episodes+chapters), spent on looks
/// only, and titles unlock from real achievements. The server
/// (migration 0019) owns the ledger, prices and unlocks; this file
/// mirrors the catalog for display and talks to its RPCs.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;

import 'app_state.dart' show supabase;
import 'history_store.dart' show historyStore;
import 'my_list.dart' show myList;

enum RewardCategory { frame, nameColor, background, companion, miaMotion }

extension RewardCategoryLabel on RewardCategory {
  String get label => switch (this) {
    RewardCategory.frame => 'إطارات الصورة',
    RewardCategory.nameColor => 'ألوان الاسم',
    RewardCategory.background => 'خلفيات الملف',
    RewardCategory.companion => 'الرفقاء',
    RewardCategory.miaMotion => 'حركات ميا',
  };
  String get serverKey => switch (this) {
    RewardCategory.frame => 'frame',
    RewardCategory.nameColor => 'name_color',
    RewardCategory.background => 'background',
    RewardCategory.companion => 'companion',
    RewardCategory.miaMotion => 'mia_motion',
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

/// The preview catalog, exact names/descriptions/prices. Companions:
/// the preview store showed four, its build plan names the twelve
/// approved companions — all twelve are here at the preview price.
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
    'إطار موسم الشتاء ❄️',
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
  // الرفقاء — الاثنا عشر المعتمدون
  RewardItem(
    'companion_kai',
    RewardCategory.companion,
    'كاي',
    'رفيقك في الملف والرئيسية',
    800,
    asset: 'assets/companions/kai.webp',
  ),
  RewardItem(
    'companion_yuna',
    RewardCategory.companion,
    'يونا',
    'رفيقتك في الملف والرئيسية',
    800,
    asset: 'assets/companions/yuna.webp',
  ),
  RewardItem(
    'companion_ren',
    RewardCategory.companion,
    'رين',
    'رفيقك في الملف والرئيسية',
    800,
    asset: 'assets/companions/ren.webp',
  ),
  RewardItem(
    'companion_saki',
    RewardCategory.companion,
    'ساكي',
    'رفيقتك في الملف والرئيسية',
    800,
    asset: 'assets/companions/saki.webp',
  ),
  RewardItem(
    'companion_taro',
    RewardCategory.companion,
    'تارو',
    'رفيقك في الملف والرئيسية',
    800,
    asset: 'assets/companions/taro.webp',
  ),
  RewardItem(
    'companion_mika',
    RewardCategory.companion,
    'ميكا',
    'رفيقتك في الملف والرئيسية',
    800,
    asset: 'assets/companions/mika.webp',
  ),
  RewardItem(
    'companion_haru',
    RewardCategory.companion,
    'هارو',
    'رفيقك في الملف والرئيسية',
    800,
    asset: 'assets/companions/haru.webp',
  ),
  RewardItem(
    'companion_noa',
    RewardCategory.companion,
    'نوا',
    'رفيقك في الملف والرئيسية',
    800,
    asset: 'assets/companions/noa.webp',
  ),
  RewardItem(
    'companion_layla',
    RewardCategory.companion,
    'ليلى',
    'رفيقتك في الملف والرئيسية',
    800,
    asset: 'assets/companions/layla.webp',
  ),
  RewardItem(
    'companion_jin',
    RewardCategory.companion,
    'جين',
    'رفيقك في الملف والرئيسية',
    800,
    asset: 'assets/companions/jin.webp',
  ),
  RewardItem(
    'companion_aya',
    RewardCategory.companion,
    'آيا',
    'رفيقتك في الملف والرئيسية',
    800,
    asset: 'assets/companions/aya.webp',
  ),
  RewardItem(
    'companion_kuro',
    RewardCategory.companion,
    'كورو',
    'رفيقك في الملف والرئيسية',
    800,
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
];

RewardItem? rewardItemById(String? id) {
  if (id == null) return null;
  for (final item in rewardCatalog) {
    if (item.id == id) return item;
  }
  return null;
}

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

/// The eight preview titles, exact, plus «فاتح الأبواب» from the
/// Mia Daily Door preview (14 door days, migration 0020).
const List<RewardTitle> rewardTitles = [
  RewardTitle(
    'title_beginning',
    'بداية الحكاية',
    TitleTier.rose,
    'لقب كل من يبدأ معانا',
    1,
    'beginning',
  ),
  RewardTitle(
    'title_first_complete',
    'أول عمل كامل',
    TitleTier.silver,
    'أكمل عمل واحد من أوله لآخره',
    1,
    'completed',
  ),
  RewardTitle(
    'title_seven_days',
    'سبعة أيام متتالية',
    TitleTier.silver,
    'ادخل سبعة أيام ورا بعض',
    7,
    'streak',
  ),
  RewardTitle(
    'title_hundred_episodes',
    'مئة حلقة',
    TitleTier.gold,
    'شاهد 100 حلقة كاملة',
    100,
    'episodes',
  ),
  RewardTitle(
    'title_five_hundred_chapters',
    'خمسمئة فصل',
    TitleTier.gold,
    'اقرأ 500 فصل',
    500,
    'chapters',
  ),
  RewardTitle(
    'title_ten_complete',
    'عشرة أعمال كاملة',
    TitleTier.gold,
    'أكمل 10 أعمال',
    10,
    'completed',
  ),
  RewardTitle(
    'title_community_voice',
    'صوت المجتمع',
    TitleTier.silver,
    'انشر 50 تعليق',
    50,
    'comments',
  ),
  RewardTitle(
    'title_door_opener',
    'فاتح الأبواب',
    TitleTier.gold,
    'افتح باب ميا 14 يوم',
    14,
    'door_days',
  ),
  RewardTitle(
    'title_season_legend',
    'أسطورة الموسم',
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
    this.titleId = 'title_beginning',
  });
  final String? frame;
  final String? nameColor;
  final String? background;
  final String? companion;
  final String miaMotion;
  final String titleId;

  factory RewardCosmetics.fromJson(Map<dynamic, dynamic> j) => RewardCosmetics(
    frame: j['frame'] as String?,
    nameColor: j['name_color'] as String?,
    background: j['background'] as String?,
    companion: j['companion'] as String?,
    miaMotion: (j['mia_motion'] as String?) ?? 'mia_calm',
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

  int get questsDone =>
      (questEpisode ? 1 : 0) + (questChapter ? 1 : 0) + (questComment ? 1 : 0);
  int get questsLeft => 3 - questsDone;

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
    name: '${j['name'] ?? 'مستخدم Anivio'}',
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
    try {
      // Local totals the server cannot see (per-episode history):
      // sync first so titles unlock from real progress.
      await _syncStats();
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

  Future<void> _syncStats() async {
    try {
      final episodes = historyStore.totalWatchedEpisodes;
      final chapters = historyStore.totalReadChapters;
      final completed = myList.entries
          .where((e) => e.status == 'completed')
          .length;
      await supabase.rpc('rewards_sync_stats', {
        'p_episodes': episodes,
        'p_chapters': chapters,
        'p_completed': completed,
      });
    } catch (_) {
      // State load below surfaces the real failure.
    }
  }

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
        _toast('🌅 يوم جديد! سلسلتك $streak أيام ومكافأة دخول +15 بتلة');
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
      final raw = await supabase.rpc('rewards_earn', {
        'p_kind': kind,
        'p_ref': ref,
      }) as Map<dynamic, dynamic>;
      final earned = (raw['earned'] as num?)?.toInt() ?? 0;
      final bonus = (raw['quest_bonus'] as num?)?.toInt() ?? 0;
      if (raw['capped'] == true) {
        _toast('وصلت سقف اليوم من الحلقات والفصول 🌸 ارجع بكرة، السلسلة أهم');
      } else if (earned > 0) {
        _toast(switch (kind) {
          'episode' => 'كملت حلقة 🌸 +$earned بتلات',
          'chapter' => 'قريت فصل 🌸 +$earned بتلات',
          'comment' => 'نشرت تعليق 🌸 +$earned بتلات',
          'complete' => '🎉 كملت عمل كامل! +$earned بتلة',
          _ => '+$earned بتلات 🌸',
        });
      }
      if (bonus > 0) {
        _toast('🎉 كملت مهام اليوم الثلاثة! مكافأة +$bonus بتلة');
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
          _toast('🏅 لقب جديد انفتح: «${t.name}» — اختره من شاشة الألقاب');
        }
      }
    }
  }

  /// Buy + equip in one tap (preview). Returns missing petals when
  /// the balance is short, 0 on success, -1 on failure.
  Future<int> buy(RewardItem item) async {
    try {
      final raw = await supabase.rpc('rewards_buy', {
        'p_item': item.id,
      }) as Map<dynamic, dynamic>;
      await load(force: true);
      if (raw['ok'] == true) {
        _toast('اشريت «${item.name}» 🎉 تجهّز توا');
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
      _toast('جهّزت «${item.name}» 🌸');
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> selectTitle(RewardTitle title) async {
    try {
      await supabase.rpc('rewards_select_title', {'p_title': title.id});
      await load(force: true);
      _toast('لقبك توا «${title.name}» 🏅 يظهر جنب اسمك وين ما كنت');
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
    rewardsState.value = null;
    rewardsError.value = null;
    _loadedFor = null;
    _cosmeticsCache.clear();
  }
}
