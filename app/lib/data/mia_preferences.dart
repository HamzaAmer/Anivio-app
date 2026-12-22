// Mia's on-device settings + taste-recommendation grounding.
//
// Settings persist in SharedPreferences and take real effect in the
// request the app sends (see MiaRepository.chat and the Mia screen):
//   * response style — an instruction appended to model-bound
//     messages plus a `response_style` field;
//   * use library/progress — off means no progress snapshot is sent
//     and no library-based personalization (taste, context card,
//     library title matching) is used;
//   * per-answer spoiler reveal — off means reveal is never offered
//     and never sent (stricter than the default).
// Spoiler protection itself is NOT a setting: it stays always-on
// server-side for signed-in users (settled decision); reveal stays
// per-answer with warning + confirmation when allowed.
import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';
import 'my_list.dart' show ListEntry;

enum MiaResponseStyle {
  short('short', 'مختصر'),
  balanced('balanced', 'متوازن'),
  detailed('detailed', 'مفصّل');

  const MiaResponseStyle(this.wire, this.labelAr);

  /// Value sent as `response_style` and stored on device.
  final String wire;
  final String labelAr;

  static MiaResponseStyle fromWire(String? wire) => switch (wire) {
    'short' => MiaResponseStyle.short,
    'detailed' => MiaResponseStyle.detailed,
    _ => MiaResponseStyle.balanced,
  };

  /// Instruction appended to model-bound messages so the style takes
  /// effect today, before any backend field support. Wording avoids
  /// every backend trigger word (genre/length/format/status/reveal)
  /// so it can never hijack discovery or the spoiler guard, and it
  /// names الأنمي so a bare greeting stays in scope.
  String get instructionAr => switch (this) {
    MiaResponseStyle.short =>
      '[تعليمة أسلوب: ردّك عن الأنمي يكون مختصراً جداً، جمل قليلة وبلا إطالة.]',
    MiaResponseStyle.balanced => '[تعليمة أسلوب: ردّك عن الأنمي يكون متوازناً، لا مختصر هلبا ولا مفصّل هلبا.]',
    MiaResponseStyle.detailed =>
      '[تعليمة أسلوب: ردّك عن الأنمي يكون مفصّلاً، بنقاط مرتبة وتفاصيل أكثر.]',
  };
}

class MiaSettings {
  const MiaSettings({
    this.style = MiaResponseStyle.balanced,
    this.useLibrary = true,
    this.allowReveal = true,
  });

  final MiaResponseStyle style;

  /// Read the library/progress to personalize (snapshot + taste).
  final bool useLibrary;

  /// Offer the per-answer spoiler reveal. Off is stricter: never
  /// offered, never sent. Protection itself is unaffected.
  final bool allowReveal;

  // Per-account: Mia's style/library/reveal choices belong to the
  // account that made them, not to whoever signs in next.
  static String get styleKey => AccountScope.key('mia_response_style_v1');
  static String get useLibraryKey => AccountScope.key('mia_use_library_v1');
  static String get allowRevealKey => AccountScope.key('mia_allow_reveal_v1');

  MiaSettings copyWith({
    MiaResponseStyle? style,
    bool? useLibrary,
    bool? allowReveal,
  }) => MiaSettings(
    style: style ?? this.style,
    useLibrary: useLibrary ?? this.useLibrary,
    allowReveal: allowReveal ?? this.allowReveal,
  );

  static Future<MiaSettings> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      return MiaSettings(
        style: MiaResponseStyle.fromWire(p.getString(styleKey)),
        useLibrary: p.getBool(useLibraryKey) ?? true,
        allowReveal: p.getBool(allowRevealKey) ?? true,
      );
    } catch (_) {
      return const MiaSettings();
    }
  }

  Future<void> save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(styleKey, style.wire);
      await p.setBool(useLibraryKey, useLibrary);
      await p.setBool(allowRevealKey, allowReveal);
    } catch (_) {}
  }
}

/// AniList genre name → the Arabic genre word the backend discovery
/// parser recognizes. Genres the parser does not know (Ecchi, Mahou
/// Shoujo) are deliberately absent: sending them would produce a
/// request with no genre constraint, which is the original bug.
const Map<String, String> miaGenreWordsAr = {
  'action': 'أكشن',
  'adventure': 'مغامرة',
  'comedy': 'كوميديا',
  'drama': 'دراما',
  'fantasy': 'فانتازيا',
  'horror': 'رعب',
  'mystery': 'غموض',
  'psychological': 'نفسي',
  'romance': 'رومانسي',
  'sci-fi': 'خيال علمي',
  'slice of life': 'شريحة من الحياة',
  'sports': 'رياضة',
  'supernatural': 'خارق للطبيعة',
  'thriller': 'إثارة',
  'mecha': 'ميكا',
  'music': 'موسيقى',
};

/// True for «رشّح لي حسب ذوقي» and close typed variants.
bool miaIsTasteRequest(String message) {
  final m = message.replaceAll('ّ', '').replaceAll('ـ', '');
  if (!m.contains('ذوقي')) return false;
  return m.contains('رشح') ||
      m.contains('اقترح') ||
      m.contains('ترشيح') ||
      m.contains('يناسب') ||
      m.contains('حسب ذوقي');
}

/// A discoverable recommendation request grounded in the real
/// library: the top genres actually present in [entries], as Arabic
/// genre words the backend parser turns into filters.
class MiaTastePlan {
  const MiaTastePlan({
    required this.genresAr,
    required this.manga,
    required this.sentMessage,
  });

  /// Top genre words (1–2), most frequent first.
  final List<String> genresAr;

  /// Dominant medium among the entries the genres came from.
  final bool manga;

  /// The message actually sent, e.g. «رشح لي أنمي أكشن ومغامرة».
  /// The user bubble keeps their original wording.
  final String sentMessage;

  /// Broader retries if the paired-genre request yields nothing new
  /// (the backend requires every named genre to match, and returns
  /// only its top cards, which may all already be in the library):
  /// top genre alone, then the second genre alone.
  List<String> get fallbackMessages {
    if (genresAr.length < 2) return const [];
    final mediumAr = manga ? 'مانغا' : 'أنمي';
    return [
      'رشح لي $mediumAr ${genresAr[0]}',
      'رشح لي $mediumAr ${genresAr[1]}',
    ];
  }
}

/// Computes the taste plan, or null when the library carries no
/// recognizable genre (empty library, or entries without genres) —
/// the caller then asks honestly instead of inventing a taste.
/// Dropped works do not count toward taste. At most two genres are
/// sent because the backend requires every named genre to match;
/// Fantasy + Sci-Fi are never paired (the parser drops Fantasy when
/// «خيال علمي» is present, which would silently change the request).
MiaTastePlan? miaTastePlan(List<ListEntry> entries) {
  final counts = <String, int>{};
  final firstSeen = <String, int>{};
  var order = 0;
  var animeEntries = 0;
  var mangaEntries = 0;
  for (final e in entries) {
    if (e.status == 'dropped') continue;
    var counted = false;
    for (final g in e.genres) {
      final word = miaGenreWordsAr[g.trim().toLowerCase()];
      if (word == null) continue;
      counts[word] = (counts[word] ?? 0) + 1;
      firstSeen.putIfAbsent(word, () => order++);
      counted = true;
    }
    if (counted) {
      if (e.manga) {
        mangaEntries++;
      } else {
        animeEntries++;
      }
    }
  }
  if (counts.isEmpty) return null;
  final ranked = counts.keys.toList()
    ..sort((a, b) {
      final byCount = counts[b]!.compareTo(counts[a]!);
      return byCount != 0 ? byCount : firstSeen[a]!.compareTo(firstSeen[b]!);
    });
  final picked = <String>[];
  for (final word in ranked) {
    if (picked.length == 2) break;
    final clashes =
        (word == 'فانتازيا' && picked.contains('خيال علمي')) ||
        (word == 'خيال علمي' && picked.contains('فانتازيا'));
    if (!clashes) picked.add(word);
  }
  final manga = mangaEntries > animeEntries;
  final mediumAr = manga ? 'مانغا' : 'أنمي';
  final genresText = picked.length == 1
      ? picked.single
      : '${picked[0]} و${picked[1]}';
  return MiaTastePlan(
    genresAr: picked,
    manga: manga,
    sentMessage: 'رشح لي $mediumAr $genresText',
  );
}

/// Taste plan from the first-run genre picks (Arabic labels saved
/// on the device), used when the library carries no genre signal
/// yet. Only labels the backend discovery parser recognizes are
/// sent; anything else yields null and the caller asks honestly.
MiaTastePlan? miaFavoriteGenrePlan(List<String> arabicLabels) {
  final known = miaGenreWordsAr.values.toSet();
  final picked = <String>[];
  for (final label in arabicLabels) {
    final g = label.trim();
    if (!known.contains(g) || picked.contains(g)) continue;
    if (picked.isNotEmpty &&
        ((picked.first == 'فانتازيا' && g == 'خيال علمي') ||
            (picked.first == 'خيال علمي' && g == 'فانتازيا'))) {
      continue;
    }
    picked.add(g);
    if (picked.length == 2) break;
  }
  if (picked.isEmpty) return null;
  return MiaTastePlan(
    genresAr: picked,
    manga: false,
    sentMessage: 'رشح لي أنمي ${picked.join(' و')}',
  );
}
