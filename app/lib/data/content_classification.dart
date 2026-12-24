// Content classification rows for the details screen, derived only
// from real AniList genres/tags.
//
// Verified 2026-12-24 against a 46-work sample (popular, old, new,
// manga, manhwa, obscure, ecchi, horror, family, sports) using live
// AniList tag ranks. Two facts drive this logic:
//
// 1. AniList's tag taxonomy (~425 tags) has NO tags named Violence,
//    Death, Profanity, Alcohol, Smoking, Sexual Content, Ecchi,
//    Harem, Horror or Psychological — those are genres, categories,
//    or nothing. The previous sets listed them anyway, so they never
//    matched, while proxy tags (Crime, Gangs, Gambling, Tragedy)
//    produced confident wrong verdicts: Spy x Family showed
//    «مخدرات: واضح» from Crime, Kakegurui from Gambling, Clannad
//    After Story «ألفاظ: واضح» from Gangs, and every tearjerker
//    «مخيفة: واضح» from Tragedy. Grand Blue — a drinking comedy —
//    showed «مخدرات وكحول: لا يظهر» because Alcohol is not a tag.
//
// 2. Profanity and alcohol/smoking therefore cannot be proven
//    absent from tag data. Those rows use capped proxy evidence
//    (delinquents/gangs/mafia, a Bar setting, the real Drugs tag)
//    and otherwise stay honestly «غير معروف» instead of a false
//    green «لا يظهر» or a false red «واضح».
//
// Proxy tags are capped at «خفيف»: they suggest, they do not prove.
// Genres are real evidence too: Ecchi genre means indecent scenes
// even when the Nudity tag rank is low (Tawawa), Horror genre means
// scary scenes, Action genre means at least mild violence.
import 'models.dart' show ContentTag;

class ContentClassRow {
  const ContentClassRow(this.label, this.rank, {required this.absenceKnown});

  final String label;

  /// 0 = no evidence, 1-59 = «خفيف», 60+ = «واضح».
  final int rank;

  /// Whether a rich tag set with no evidence may read «لا يظهر».
  /// False for rows AniList tags cannot prove absent (profanity,
  /// alcohol/smoking): those read «غير معروف» instead.
  final bool absenceKnown;

  String verdict({required bool richTags}) {
    if (rank > 0) return rank < 60 ? 'خفيف' : 'واضح';
    return (richTags && absenceKnown) ? 'لا يظهر' : 'غير معروف';
  }
}

List<ContentClassRow> contentClassification({
  required List<String> genres,
  required List<ContentTag> tags,
  bool isAdult = false,
}) {
  final byName = <String, int>{};
  for (final t in tags) {
    if (t.rank > (byName[t.name] ?? 0)) byName[t.name] = t.rank;
  }

  int evidence({
    List<String> direct = const [],
    List<String> proxy = const [],
    int proxyCap = 50,
    int floor = 0,
  }) {
    var rank = floor;
    for (final name in direct) {
      final r = byName[name] ?? 0;
      if (r > rank) rank = r;
    }
    for (final name in proxy) {
      final r = byName[name] ?? 0;
      final capped = r > proxyCap ? proxyCap : r;
      if (capped > rank) rank = capped;
    }
    return rank;
  }

  final indecent = isAdult
      ? 100
      : evidence(
          direct: const [
            'Nudity',
            'Psychosexual',
            'Rape',
            'Incest',
            'Bondage',
            'Futanari',
            'Sex Toys',
            'Anal Sex',
            'Group Sex',
            'Public Sex',
            'Masturbation',
            'Exhibitionism',
            'Prostitution',
            'Hypersexuality',
            'Sadism',
            'Masochism',
            'Tentacles',
            'Vore',
            'Zoophilia',
            'Netorare',
            'Cheating',
          ],
          // Harem/body tags suggest fanservice; they do not prove
          // indecent scenes on their own. Romance tags (Yuri,
          // Boys' Love) are not indecent and are excluded.
          proxy: const [
            'Female Harem',
            'Male Harem',
            'Mixed Gender Harem',
            'Large Breasts',
            'Flat Chest',
          ],
          floor: genres.contains('Ecchi') ? 70 : 0,
        );

  var violence = evidence(
    direct: const [
      'Gore',
      'War',
      'Torture',
      'Battle Royale',
      'Death Game',
      'Cannibalism',
      'Terrorism',
      'Guns',
      'Swordplay',
      'Spearplay',
      'Martial Arts',
      'Kaiju',
      'Zombie',
      'Ero Guro',
    ],
    proxy: const [
      'Military',
      'Crime',
      'Mafia',
      'Yakuza',
      'Gangs',
      'Criminal Organization',
      'Assassins',
      'Demons',
      'Vampire',
      'Survival',
      'Boxing',
      'Wrestling',
      'Revenge',
      'Slavery',
      'Prison',
    ],
    proxyCap: 55,
    floor: genres.contains('Action') ? 45 : 0,
  );
  // Sport fighting is not gore: a boxing/kendo work with no direct
  // bloodshed evidence stays «خفيف» (Hajime no Ippo read «واضح»
  // from Martial Arts alone).
  if (genres.contains('Sports') &&
      evidence(
            direct: const [
              'Gore',
              'War',
              'Torture',
              'Battle Royale',
              'Death Game',
              'Cannibalism',
              'Terrorism',
              'Ero Guro',
            ],
          ) ==
          0 &&
      violence > 55) {
    violence = 55;
  }

  // No profanity tag exists: capped proxies only, absence unknown.
  final profanity = evidence(
    proxy: const [
      'Delinquents',
      'Gangs',
      'Yakuza',
      'Mafia',
      'Criminal Organization',
    ],
  );

  // Only Drugs is a real tag; alcohol/smoking have none. A Bar
  // setting or organised-crime cast suggests alcohol at most
  // «خفيف». Gambling and Crime are not substances and are excluded
  // (Kakegurui and Spy x Family read «مخدرات: واضح» from them).
  final substances = evidence(
    direct: const ['Drugs'],
    proxy: const ['Bar', 'Mafia', 'Yakuza'],
  );

  final scary = evidence(
    direct: const [
      'Body Horror',
      'Cosmic Horror',
      'Suicide',
      'Human Experimentation',
      'Cannibalism',
      'Death Game',
      'Ero Guro',
    ],
    // Tragedy is excluded: tearjerkers (Your Lie in April, Clannad,
    // Violet Evergarden) are sad, not scary.
    proxy: const [
      'Ghost',
      'Youkai',
      'Cult',
      'Bullying',
      'Denpa',
      'Curses',
      'Necromancy',
      'Eco-Horror',
      'Demons',
      'Vampire',
    ],
    proxyCap: 55,
    floor: genres.contains('Horror')
        ? 70
        : (genres.contains('Psychological') || genres.contains('Thriller'))
        ? 45
        : 0,
  );

  return [
    ContentClassRow('مشاهد غير لائقة', indecent, absenceKnown: true),
    ContentClassRow('عنف ودموية', violence, absenceKnown: true),
    ContentClassRow('ألفاظ نابية', profanity, absenceKnown: false),
    ContentClassRow('مخدرات وكحول وتدخين', substances, absenceKnown: false),
    ContentClassRow('مشاهد مخيفة أو صادمة', scary, absenceKnown: true),
  ];
}
