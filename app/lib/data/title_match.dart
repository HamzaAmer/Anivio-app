/// Strict title matching between AniList titles and the Arabic backend's
/// provider titles.
///
/// Exact normalized equality is the rule — a fuzzy hit could play a
/// different show. The one equivalence added on top is the season suffix,
/// because the two sides spell the same season differently and that alone
/// made real Arabic sources read as "no Arabic" (verified live
/// 2026-12-14 against the backend):
///
/// - AniList "Black Clover Season 2" vs backend "Black Clover 2nd Season"
/// - AniList "One-Punch Man Season 3" vs backend "One Punch Man 3"
/// - AniList "One-Punch Man Season 2" vs backend "one punch man 2nd season"
///
/// A title is canonicalized to (base, season): an explicit marker
/// ("season 2", "2nd season", "season ii") or a bare trailing number
/// ("One Punch Man 3") sets the season; no marker means season 1, so
/// "X Season 1" matches plain "X" but plain "X" never matches
/// "X 2nd Season". The base must still match exactly — "Black Clover"
/// does not match "Mugyutto! Black Clover", and a specials/movie suffix
/// stays part of the base, so it never matches the series.
library;

/// Lowercase, punctuation/space stripped (Arabic kept).
String normTitle(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0600-\u06ff]+'), '');

const _roman = {'ii': 2, 'iii': 3, 'iv': 4, 'v': 5, 'vi': 6};

/// (normalized base, season) for [title]. Season 1 when unmarked.
(String, int) canonicalTitle(String title) {
  var s = title.toLowerCase().trim();
  // A trailing "(TV)" is a format tag, not part of the work's name:
  // providers list "Jujutsu Kaisen (TV)" for AniList "Jujutsu Kaisen"
  // (verified live 2026-12-14; that spelling was the only animeify/
  // anime4up/legacy listing, so the title hung on one provider).
  // "(Movie)" is NOT stripped: a movie is a different work.
  s = s.replaceAll(RegExp(r'\s*\(tv\)\s*$'), '');
  int? season;
  // "season 2" / "season ii" at the end, or before an arc subtitle
  // ("Solo Leveling Season 2: Arise from the Shadow" is season 2 of
  // Solo Leveling; the subtitle names the same season, not a new work).
  var m = RegExp(r'[\s:.-]*season\s+(\d+|ii|iii|iv|v|vi)(?:\s*$|\s*[:.-].*$)')
      .firstMatch(s);
  if (m != null) {
    season = int.tryParse(m.group(1)!) ?? _roman[m.group(1)!];
    s = s.substring(0, m.start);
  } else {
    // "2nd season" / "3rd season" at the end.
    m = RegExp(r'[\s:.-]*(\d+)(?:st|nd|rd|th)\s+season\s*$').firstMatch(s);
    if (m != null) {
      season = int.tryParse(m.group(1)!);
      s = s.substring(0, m.start);
    } else {
      // Bare trailing number: "One Punch Man 3". Only a small number
      // (2..9, a plausible season) and only when a real base remains, so
      // titles that end in a big number ("Mob Psycho 100", "86") keep
      // the number in their base and still match only themselves.
      m = RegExp(r'[\s:.-]+([2-9])\s*$').firstMatch(s);
      if (m != null && normTitle(s.substring(0, m.start)).length >= 3) {
        season = int.parse(m.group(1)!);
        s = s.substring(0, m.start);
      } else {
        // Bare trailing roman numeral: "Overlord II" = season 2.
        m = RegExp(r'[\s:.-]+(ii|iii|iv|v|vi)\s*$').firstMatch(s);
        if (m != null && normTitle(s.substring(0, m.start)).length >= 3) {
          season = _roman[m.group(1)!];
          s = s.substring(0, m.start);
        }
      }
    }
  }
  return (normTitle(s), season ?? 1);
}

/// Whether [a] and [b] name the same work: exact normalized equality, or
/// the same base with the same season under different suffix spellings.
bool sameTitle(String a, String b) {
  if (normTitle(a) == normTitle(b)) return true;
  final ca = canonicalTitle(a);
  final cb = canonicalTitle(b);
  return ca.$1.isNotEmpty && ca.$1 == cb.$1 && ca.$2 == cb.$2;
}

/// Candidate titles for one work, best first: display title, romaji
/// alt, then every other name AniList gives it ([altTitles]: english,
/// romaji, native, synonyms — availability must come from the Arabic
/// catalogs themselves, so resolution matches by every name, never a
/// single-title guess). Duplicates (by normalized form) and spellings
/// with no Latin/Arabic letters at all (a Japanese native title
/// normalizes to empty and could only match noise) are dropped;
/// [altTitles] is capped so a work with a long alias list does not
/// fan out into dozens of backend searches. The display + romaji
/// prefix is the phase-1 set; the rest is searched only on a phase-1
/// miss (see BackendArabicSource._resolveAnime).
List<String> titleCandidates(
  String title, {
  String? altTitle,
  List<String> altTitles = const [],
}) {
  final out = <String>[];
  final seen = <String>{};
  for (final c in [title, altTitle ?? '', ...altTitles.take(12)]) {
    final t = c.trim();
    final n = normTitle(t);
    if (n.length < 2 || !seen.add(n)) continue;
    out.add(t);
  }
  return out;
}

/// One backend search hit that matches one of the candidate titles.
class TitleHit {
  const TitleHit(
    this.provider,
    this.id,
    this.title, {
    required this.exact,
    this.arabic = false,
    this.raw = false,
  });
  final String provider;
  final String id;

  /// Backend classification: Arabic-subtitled source, or raw video
  /// (no burned subtitles) eligible for addon Arabic subtitles.
  /// Unknown providers are neither and are never served as raw.
  final bool arabic;
  final bool raw;

  /// The backend's own spelling — searching it again exact-matches.
  final String title;

  /// True for exact normalized equality, false for a season-suffix
  /// equivalence. Exact hits sort before variant hits.
  final bool exact;
}

/// Every hit in [results] (backend search rows) matching any of
/// [candidates], exact matches first, backend order kept inside each
/// group, duplicates (same provider+id) removed.
List<TitleHit> matchTitleHits(List<dynamic> results, List<String> candidates) {
  final exact = <TitleHit>[];
  final variant = <TitleHit>[];
  final seen = <String>{};
  for (final r in results) {
    if (r is! Map) continue;
    final title = '${r['title'] ?? ''}';
    if (title.isEmpty) continue;
    final provider = '${r['provider'] ?? ''}';
    final id = '${r['id'] ?? ''}';
    if (!seen.add('$provider|$id')) continue;
    var isExact = false;
    var isVariant = false;
    for (final c in candidates) {
      if (normTitle(c).isEmpty) continue;
      if (normTitle(title) == normTitle(c)) {
        isExact = true;
        break;
      }
      if (sameTitle(title, c)) isVariant = true;
    }
    const rawProviders = {
      'consumet_zoro',
      'animesdk_animeparadise',
      'animesdk_anikoto',
      'animesdk_megaplay',
      'animesdk_allmanga',
    };
    final arabic = r['arabic'] == true || provider == 'arabic_backend';
    final raw =
        !arabic &&
        (r['raw'] == true ||
            (r['raw'] == null && rawProviders.contains(provider)));
    if (isExact) {
      exact.add(
        TitleHit(provider, id, title, exact: true, arabic: arabic, raw: raw),
      );
    } else if (isVariant) {
      variant.add(
        TitleHit(provider, id, title, exact: false, arabic: arabic, raw: raw),
      );
    }
  }
  return [...exact, ...variant];
}

/// Backend search queries for [candidates]: each candidate itself, plus
/// its pre-subtitle head when it has one ("Frieren: Beyond Journey's
/// End" also searches "Frieren"). Queries may be broader than the match
/// rule — pooling more hits is safe because [matchTitleHits] still
/// requires an exact/season-equivalent match against a full candidate —
/// and the head query is what reliably surfaces every Arabic listing:
/// verified live 2026-12-14, searching the full English Frieren title
/// consistently omitted one Arabic source that both "Frieren" and the
/// romaji title returned, and the head also sidesteps apostrophe
/// spelling (Journey's vs Journey’s) in the backend's search.
List<String> searchQueriesFor(List<String> candidates) {
  final out = <String>[];
  void add(String q) {
    final t = q.trim();
    if (t.isEmpty) return;
    if (!out.any((x) => normTitle(x) == normTitle(t))) out.add(t);
  }

  for (var i = 0; i < candidates.length; i++) {
    final c = candidates[i];
    add(c);
    // Heads only for the first two candidates (English + romaji):
    // every variant is searched, but a head query per synonym would
    // fan out backend searches for no matching gain.
    if (i >= 2) continue;
    final colon = c.indexOf(':');
    if (colon > 0) {
      final head = c.substring(0, colon).trim();
      if (normTitle(head).length >= 3) add(head);
    }
    // Some catalogs miss the full apostrophe title but answer its
    // distinctive tail ("I'm Dating a Dark Summoner" -> "Dark
    // Summoner", verified live 2026-12-16). Query-only broadening:
    // matchTitleHits still requires the full candidate title.
    final tail = c.replaceFirst(
      RegExp(r"^i(?:'m| am)\s+.*?\s+(?:a|an|the)\s+", caseSensitive: false),
      '',
    );
    if (tail != c && normTitle(tail).length >= 3) add(tail);
    if (c.contains("'") || c.contains('’')) {
      add(c.replaceAll(RegExp(r"['’]"), ''));
    }
  }
  return out;
}
