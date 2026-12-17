import 'dart:math';

import '../models.dart';
import 'import_models.dart';

/// Matches imported titles to Anivio titles (feature/import-sync).
///
/// Order, strongest first:
/// 1. AniList id — an imported title that already carries one.
/// 2. MAL id — resolved in batches through AniList `idMal_in`
///    (Slayer/Witcher carry MAL ids; the Cloud backup carries only
///    Cloud ids, so Cloud titles go through title matching).
/// 3. Exact normalized title against EVERY name AniList knows for a
///    work (english, romaji, synonyms — source apps list romaji like
///    "Bleach: Sennen Kessen-hen" while the display name is English),
///    with year/format evidence breaking ties between same-title
///    works (remakes, TV vs movie). A unique exact title whose year
///    is far off is a suggestion, never a silent auto-match.
/// 4. Strong fuzzy title — NEVER auto-applied: a suggestion the user
///    confirms in the review screen.
/// 5. Unmatched (looked up, nothing matched) or lookup-failed (the
///    lookup itself failed after retries — rate limit / network).
///    The two are never conflated: on 2026-12-14 a 346-title Cloud
///    history matched only 58 works because 346 individual searches
///    (3 at a time) blew AniList's rate limit, every failure was
///    swallowed, and the review sheet called them all "not found".
///    Title searches are therefore batched (aliased GraphQL, anime
///    only), paced, retried with backoff, and failures surface as
///    [MatchConfidence.lookupFailed] so a later sync can retry them.
///
/// Manga candidates never match: this imports anime history, and the
/// old unfiltered search happily matched "Dororo" to the manga.

/// Normalizes a title for comparison: lowercase, Arabic-Indic digits
/// to ASCII, alef/teh-marbuta/alef-maqsura unified, Arabic and Latin
/// diacritics folded (ō -> o), format/year suffixes stripped
/// ("Jujutsu Kaisen (TV)", "Jujutsu Kaisen 0 Movie"), season
/// spellings canonicalized ("2nd Season" == "Season 2"), punctuation
/// removed, whitespace collapsed. Applied to BOTH sides, so every
/// fold is symmetric.
String normalizeTitle(String input) {
  var s = input.toLowerCase().trim();
  const arabicDigits = '٠١٢٣٤٥٦٧٨٩';
  for (var i = 0; i < arabicDigits.length; i++) {
    s = s.replaceAll(arabicDigits[i], '$i');
  }
  s = s
      .replaceAll(RegExp(r'[أإآٱ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي')
      .replaceAll(RegExp(r'[\u064b-\u0652\u0670\u0640]'), '');
  const latinFold = {
    'à': 'a',
    'á': 'a',
    'â': 'a',
    'ã': 'a',
    'ä': 'a',
    'å': 'a',
    'ā': 'a',
    'è': 'e',
    'é': 'e',
    'ê': 'e',
    'ë': 'e',
    'ē': 'e',
    'ì': 'i',
    'í': 'i',
    'î': 'i',
    'ï': 'i',
    'ī': 'i',
    'ı': 'i',
    'ò': 'o',
    'ó': 'o',
    'ô': 'o',
    'õ': 'o',
    'ö': 'o',
    'ø': 'o',
    'ō': 'o',
    'ù': 'u',
    'ú': 'u',
    'û': 'u',
    'ü': 'u',
    'ū': 'u',
    'ý': 'y',
    'ÿ': 'y',
    'ñ': 'n',
    'ç': 'c',
    'ß': 'ss',
    'æ': 'ae',
    'œ': 'oe',
    'đ': 'd',
    'ł': 'l',
    'š': 's',
    'ž': 'z',
    'č': 'c',
    'ğ': 'g',
    'ş': 's',
  };
  latinFold.forEach((from, to) => s = s.replaceAll(from, to));
  // Trailing "(TV)" / "[Movie]" / "(2020)" style suffixes, repeated.
  final suffix = RegExp(
    r'[\(\[]\s*(tv short|tv|movie|ova|ona|special|music|\d{4})\s*[\)\]]\s*$',
  );
  while (suffix.hasMatch(s)) {
    s = s.replaceAll(suffix, '').trim();
  }
  s = s.replaceAll('&', ' and ');
  s = s.replaceAll(RegExp(r'[^\p{L}\p{N} ]+', unicode: true), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  // Season spellings: "2nd season" / "second season" / "season ii"
  // all become "season 2".
  const ordinals = {
    'first': '1',
    'second': '2',
    'third': '3',
    'fourth': '4',
    'fifth': '5',
    'sixth': '6',
    '1st': '1',
    '2nd': '2',
    '3rd': '3',
    '4th': '4',
    '5th': '5',
    '6th': '6',
    'ii': '2',
    'iii': '3',
    'iv': '4',
    'v': '5',
    'vi': '6',
  };
  ordinals.forEach((word, n) {
    s = s.replaceAll(RegExp('\\b$word season\\b'), 'season $n');
    s = s.replaceAll(RegExp('\\bseason $word\\b'), 'season $n');
  });
  // A trailing "movie" / "the movie" is a format label, not part of
  // the work's name ("Jujutsu Kaisen 0 Movie"). The format itself is
  // still checked separately via [titleFormatHint].
  s = s.replaceAll(RegExp(r'\s+(the\s+)?movie$'), '');
  return s.trim();
}

/// AniList formats a title's own suffix claims, or null when the
/// title makes no format claim. "(TV)" -> TV/TV_SHORT, a trailing
/// "Movie" -> MOVIE, and so on. Used as evidence: an exact-title
/// candidate in a conflicting format is not auto-matched.
Set<String>? titleFormatHint(String input) {
  final s = input.toLowerCase().trim();
  if (RegExp(r'[\(\[]\s*tv( short)?\s*[\)\]]\s*$').hasMatch(s)) {
    return const {'TV', 'TV_SHORT'};
  }
  if (RegExp(r'[\(\[]\s*movie\s*[\)\]]\s*$').hasMatch(s) ||
      RegExp(r'\s+(the\s+)?movie$').hasMatch(s)) {
    return const {'MOVIE'};
  }
  if (RegExp(r'[\(\[]\s*ova\s*[\)\]]\s*$').hasMatch(s)) return const {'OVA'};
  if (RegExp(r'[\(\[]\s*ona\s*[\)\]]\s*$').hasMatch(s)) return const {'ONA'};
  if (RegExp(r'[\(\[]\s*special\s*[\)\]]\s*$').hasMatch(s)) {
    return const {'SPECIAL'};
  }
  return null;
}

/// The title as a search query: format suffixes removed, since
/// AniList search matches "Jujutsu Kaisen" far better than
/// "Jujutsu Kaisen (TV)".
String cleanSearchTitle(String input) {
  var s = input.trim();
  final suffix = RegExp(
    r'[\(\[]\s*(tv short|tv|movie|ova|ona|special|music|\d{4})\s*[\)\]]\s*$',
    caseSensitive: false,
  );
  while (suffix.hasMatch(s)) {
    s = s.replaceAll(suffix, '').trim();
  }
  s = s.replaceAll(RegExp(r'\s+(the\s+)?movie$', caseSensitive: false), '');
  return s.trim();
}

/// Token-set similarity of two normalized titles (0..1).
double titleSimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  if (a == b) return 1;
  final aTokens = a.split(' ').toSet();
  final bTokens = b.split(' ').toSet();
  final shared = aTokens.intersection(bTokens).length;
  final overlap = shared / max(aTokens.length, bTokens.length);
  // Short titles need near-total overlap; long titles tolerate one miss.
  final lengthPenalty = (a.length - b.length).abs() / max(a.length, b.length);
  return (overlap * 0.85 + (1 - lengthPenalty) * 0.15).clamp(0, 1);
}

/// One AniList catalog search (ids included). Used for the manual
/// pick in the review screen and as the matcher's fallback when no
/// batched search is wired.
typedef CatalogSearch = Future<List<Media>> Function(String query);

/// Batched anime-only title searches: one request for many queries,
/// results aligned by index. Throws when the request fails.
typedef CatalogSearchBatch = Future<List<List<Media>>> Function(
  List<String> queries,
);

/// Anime by MAL ids (one request per chunk of up to 50). Throws when
/// the request fails.
typedef MalLookup = Future<List<Media>> Function(List<int> malIds);

/// Injectable delay so tests never really wait out a backoff.
typedef ImportSleeper = Future<void> Function(Duration delay);

/// Resolves titles through AniList when available, else through the
/// titles already loaded on-device (trending/popular snapshot).
/// Takes its searches as constructor arguments so tests can inject
/// fakes; the app passes the shared AniList source.
///
/// NOTE: the Arabic backend's own search (`/anime/search`) is NOT
/// used here. Its hits carry no AniList id and no MAL id — verified
/// live 2026-12-10 — so no backend hit could ever become an
/// applicable [Media]. AniList returns real ids.
class TitleResolver {
  TitleResolver({
    this.snapshotTitles = const [],
    this.searchCatalog,
    this.searchBatch,
    this.lookupMalIds,
  });

  /// Single catalog search (manual pick / matcher fallback).
  final CatalogSearch? searchCatalog;

  /// Batched anime-only search (the matcher's main path).
  final CatalogSearchBatch? searchBatch;

  /// Batched MAL-id lookup.
  final MalLookup? lookupMalIds;

  /// Titles already loaded in the app (AniList ids known). Merged
  /// into every candidate pool: an exact title there is real
  /// evidence even when the network lookup fails.
  final List<Media> snapshotTitles;

  /// Manual-pick search: anime candidates with usable AniList ids.
  /// A failed catalog search falls back to the snapshot (the user is
  /// standing there and can retry); matching proper never treats a
  /// failure as "not found" — see [ImportMatcher].
  Future<List<Media>> search(String query) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    if (searchCatalog != null) {
      try {
        final out = await searchCatalog!(q);
        final anime = out.where((m) => m.id != null && !m.manga).toList();
        if (anime.isNotEmpty) return anime;
      } catch (_) {
        // Fall through to the snapshot.
      }
    }
    final normalized = normalizeTitle(q);
    return snapshotTitles.where((m) {
      if (m.id == null || m.manga) return false;
      return [m.name, ...m.altTitles].any((name) {
        final n = normalizeTitle(name);
        return n.contains(normalized) || normalized.contains(n);
      });
    }).toList();
  }

  /// Resolves an imported title carrying an AniList id directly.
  Future<Media?> resolveByIds(ImportedAnime imported) async {
    if (imported.anilistId != null) {
      return Media(
        _displayTitle(imported),
        imported.cover,
        id: imported.anilistId,
        year: imported.year,
      );
    }
    return null;
  }

  static String _displayTitle(ImportedAnime imported) =>
      imported.titleEn.isNotEmpty ? imported.titleEn : imported.displayTitle;
}

/// Matches a whole imported history. [anivioStatusOf] reports the
/// title's current Anivio list status (from myList) so conflicts can
/// be flagged.
class ImportMatcher {
  ImportMatcher(
    this.resolver, {
    required this.anivioStatusOf,
    ImportSleeper? sleeper,
    this.batchSize = 8,
    this.pace = const Duration(milliseconds: 650),
    this.retryDelays = const [Duration(seconds: 8), Duration(seconds: 20)],
  }) : _sleep = sleeper ?? Future.delayed;

  final TitleResolver resolver;
  final String? Function(int? anilistId) anivioStatusOf;

  /// Queries per batched AniList request.
  final int batchSize;

  /// Minimum pause between requests. AniList allows ~90 req/min
  /// (less when degraded); a 346-title history is ~44 batched
  /// requests, so pacing keeps the whole match well inside the
  /// limit instead of bursting into 429s.
  final Duration pace;

  /// Backoff before each retry of a failed request (on top of the
  /// AniList source's own short retries). Exhausting these marks
  /// the affected titles lookup-failed, not unmatched.
  final List<Duration> retryDelays;

  final ImportSleeper _sleep;

  /// Matches every item, order preserved. [onProgress] reports
  /// (done, total) as items are evaluated.
  Future<List<MatchedImportItem>> matchHistory(
    ImportedHistory history, {
    void Function(int done, int total)? onProgress,
  }) async {
    final items = history.items;
    final out = List<MatchedImportItem?>.filled(items.length, null);
    var done = 0;
    void report() => onProgress?.call(min(done, items.length), items.length);
    report();

    // 1. AniList ids resolve with no lookup at all.
    final pending = <int>[];
    for (var i = 0; i < items.length; i++) {
      final byId = await resolver.resolveByIds(items[i]);
      if (byId != null) {
        out[i] = _withStatus(items[i], MatchConfidence.idMatch, media: byId);
        done++;
      } else {
        pending.add(i);
      }
    }
    report();

    // 2. MAL ids, batched. A failed MAL lookup still falls through
    // to title matching; it only decides lookup-failed vs unmatched
    // when the title path also fails.
    final malFailed = <int>{};
    if (resolver.lookupMalIds != null) {
      final withMal = [
        for (final i in pending)
          if (items[i].malId != null) i,
      ];
      final byMal = <int, Media>{};
      for (var start = 0; start < withMal.length; start += 50) {
        final chunk = withMal.skip(start).take(50).toList();
        try {
          final found = await _withRetry(
            () => resolver.lookupMalIds!([
              for (final i in chunk) items[i].malId!,
            ]),
          );
          for (final m in found) {
            if (m.id != null && m.idMal != null && !m.manga) {
              byMal[m.idMal!] = m;
            }
          }
        } catch (_) {
          malFailed.addAll(chunk);
        }
        if (start + 50 < withMal.length) await _sleep(pace);
      }
      pending.removeWhere((i) {
        final media = items[i].malId == null ? null : byMal[items[i].malId];
        if (media == null) return false;
        out[i] = _withStatus(items[i], MatchConfidence.idMatch, media: media);
        done++;
        return true;
      });
      report();
    }

    // 3. Title matching. Pass 1 searches the cleaned title; pass 2
    // retries still-unresolved titles with a variant query (the part
    // before the subtitle colon, or the other language's title),
    // because AniList's top-12 search match sometimes omits the
    // exact work for very long romaji titles. Auto-matching still
    // requires the full exact title — the variant only widens the
    // candidate pool.
    final candidatesOf = <int, List<Media>>{};
    final lookupFailedOf = <int, bool>{
      for (final i in pending) i: malFailed.contains(i),
    };
    var remaining = List<int>.of(pending);
    for (var pass = 0; pass < 2 && remaining.isNotEmpty; pass++) {
      final queryOf = <int, String>{};
      for (final i in remaining) {
        final q = pass == 0 ? _primaryQuery(items[i]) : _variantQuery(items[i]);
        if (q != null && q.isNotEmpty) queryOf[i] = q;
      }
      // No query at all (no title in either language): nothing to
      // look up, honestly unmatched unless an earlier lookup failed.
      remaining.removeWhere((i) {
        if (queryOf.containsKey(i)) return false;
        out[i] = MatchedImportItem(
          imported: items[i],
          confidence: (lookupFailedOf[i] ?? false)
              ? MatchConfidence.lookupFailed
              : MatchConfidence.unmatched,
        );
        done++;
        return true;
      });
      if (queryOf.isEmpty) break;

      final fetched = await _fetchQueries(
        queryOf.values.toSet().toList(),
        onChunk: (queriesDone, queriesTotal) {
          // Report item progress proportionally within this pass.
          final evaluated =
              done + (remaining.length * queriesDone ~/ max(1, queriesTotal));
          onProgress?.call(min(evaluated, items.length), items.length);
        },
      );
      final stillUnresolved = <int>[];
      for (final i in remaining) {
        final result = fetched[queryOf[i]]!;
        // Only the primary lookup decides lookup-failed vs
        // unmatched: a successful primary search that found nothing
        // stays "unmatched" even if the variant retry then fails,
        // and a failed primary stays "lookup failed" even if the
        // variant search succeeds without the exact work.
        if (pass == 0) lookupFailedOf[i] = result.failed;
        candidatesOf[i] = [...?candidatesOf[i], ...result.candidates];
        final evaluated = _evaluate(
          items[i],
          candidatesOf[i]!,
          lookupFailed: lookupFailedOf[i] ?? false,
        );
        final retryable =
            evaluated.confidence == MatchConfidence.unmatched ||
            evaluated.confidence == MatchConfidence.lookupFailed ||
            evaluated.confidence == MatchConfidence.fuzzySuggested;
        if (pass == 0 && retryable && _variantQuery(items[i]) != null) {
          stillUnresolved.add(i);
          // Keep the pass-1 verdict as the fallback if pass 2's
          // fetch fails: a successful first lookup that found
          // nothing stays "unmatched", not "lookup failed".
          out[i] = evaluated;
        } else {
          out[i] = evaluated;
          done++;
        }
      }
      remaining = stillUnresolved;
      report();
    }
    // Anything left holds its pass-1 verdict already.
    for (final i in remaining) {
      out[i] ??= MatchedImportItem(
        imported: items[i],
        confidence: MatchConfidence.unmatched,
      );
    }
    onProgress?.call(items.length, items.length);
    return [for (final item in out) item!];
  }

  String? _primaryQuery(ImportedAnime imported) {
    final title = imported.titleEn.isNotEmpty
        ? imported.titleEn
        : imported.titleAr;
    if (title.trim().isEmpty) return null;
    final cleaned = cleanSearchTitle(title);
    return cleaned.isEmpty ? null : cleaned;
  }

  /// A second-chance query for an unresolved title, or null when no
  /// useful variant exists: the other language's title when both are
  /// known and differ, else the part before a subtitle colon/dash
  /// when that part is substantial.
  String? _variantQuery(ImportedAnime imported) {
    final primary = _primaryQuery(imported);
    if (primary == null) return null;
    final other = imported.titleEn.isNotEmpty
        ? imported.titleAr
        : imported.titleEn;
    if (other.trim().isNotEmpty &&
        normalizeTitle(other) != normalizeTitle(primary)) {
      final cleaned = cleanSearchTitle(other);
      if (cleaned.isNotEmpty) return cleaned;
    }
    for (final sep in [':', ' - ', ' – ']) {
      final at = primary.indexOf(sep);
      if (at >= 3) {
        final head = primary.substring(0, at).trim();
        if (head.split(' ').length >= 2 || head.length >= 6) return head;
      }
    }
    return null;
  }

  /// Fetches candidates for distinct [queries], batched and paced
  /// when a batch search is wired, else one paced search at a time.
  /// A query whose request fails after retries comes back
  /// `failed: true` with no candidates — the caller marks those
  /// titles lookup-failed instead of pretending they do not exist.
  Future<Map<String, ({List<Media> candidates, bool failed})>> _fetchQueries(
    List<String> queries, {
    void Function(int queriesDone, int queriesTotal)? onChunk,
  }) async {
    final out = <String, ({List<Media> candidates, bool failed})>{};
    if (resolver.searchBatch == null && resolver.searchCatalog == null) {
      // Snapshot-only (tests / no catalog): no lookup happens, so
      // nothing can "fail" — evaluation uses the snapshot pool.
      for (final q in queries) {
        out[q] = (candidates: const [], failed: false);
      }
      onChunk?.call(queries.length, queries.length);
      return out;
    }
    var queriesDone = 0;
    var consecutiveFailures = 0;
    final chunkSize = resolver.searchBatch != null ? batchSize : 1;
    for (var start = 0; start < queries.length; start += chunkSize) {
      final chunk = queries.skip(start).take(chunkSize).toList();
      // Circuit breaker: three chunks failing in a row (each after
      // its own backoff retries) means a sustained rate limit or
      // outage. Mark the rest lookup-failed immediately instead of
      // hammering AniList for the remaining ~40 chunks; a later
      // sync retries them honestly.
      if (consecutiveFailures >= 3) {
        for (final q in chunk) {
          out[q] = (candidates: const [], failed: true);
        }
        queriesDone += chunk.length;
        onChunk?.call(queriesDone, queries.length);
        continue;
      }
      try {
        final results = await _withRetry(() async {
          if (resolver.searchBatch != null) {
            return resolver.searchBatch!(chunk);
          }
          return [await resolver.searchCatalog!(chunk.single)];
        });
        consecutiveFailures = 0;
        for (var i = 0; i < chunk.length; i++) {
          out[chunk[i]] = (
            candidates: i < results.length ? results[i] : const [],
            failed: false,
          );
        }
      } catch (_) {
        consecutiveFailures++;
        for (final q in chunk) {
          out[q] = (candidates: const [], failed: true);
        }
      }
      queriesDone += chunk.length;
      onChunk?.call(queriesDone, queries.length);
      if (start + chunkSize < queries.length) await _sleep(pace);
    }
    return out;
  }

  Future<T> _withRetry<T>(Future<T> Function() run) async {
    Object? lastError;
    for (var attempt = 0; attempt <= retryDelays.length; attempt++) {
      try {
        return await run();
      } catch (e) {
        lastError = e;
        if (attempt < retryDelays.length) await _sleep(retryDelays[attempt]);
      }
    }
    throw lastError ?? StateError('lookup failed');
  }

  /// Judges one title against its candidate pool (search hits plus
  /// the on-device snapshot). Auto-match requires an exact
  /// normalized title (any known name) with no conflicting
  /// year/format evidence; anything weaker is a suggestion or
  /// unmatched/lookup-failed.
  MatchedImportItem _evaluate(
    ImportedAnime imported,
    List<Media> candidates, {
    required bool lookupFailed,
  }) {
    final targets = <String>{
      if (imported.titleEn.trim().isNotEmpty) normalizeTitle(imported.titleEn),
      if (imported.titleAr.trim().isNotEmpty) normalizeTitle(imported.titleAr),
    }..remove('');
    if (targets.isEmpty) {
      return MatchedImportItem(
        imported: imported,
        confidence: lookupFailed
            ? MatchConfidence.lookupFailed
            : MatchConfidence.unmatched,
      );
    }
    // Anime only, usable ids, deduped; snapshot titles join the pool.
    final poolById = <int, Media>{};
    for (final m in [...candidates, ...resolver.snapshotTitles]) {
      if (m.id != null && !m.manga) poolById[m.id!] = m;
    }
    final pool = poolById.values.toList();
    List<String> namesOf(Media m) => [
      for (final name in [m.name, ...m.altTitles])
        if (name.trim().isNotEmpty) normalizeTitle(name),
    ];

    final hint = titleFormatHint(
      imported.titleEn.isNotEmpty ? imported.titleEn : imported.titleAr,
    );
    bool formatOk(Media m) =>
        hint == null || m.format == null || hint.contains(m.format);
    bool yearFar(Media m) =>
        imported.year != null &&
        m.year != null &&
        (imported.year! - m.year!).abs() > 1;

    // Exact-title candidates, best evidence first.
    final exact = [
      for (final m in pool)
        if (namesOf(m).any(targets.contains)) m,
    ];
    if (exact.isNotEmpty) {
      final formatFitting = exact.where(formatOk).toList();
      final contenders = formatFitting.isNotEmpty ? formatFitting : exact;
      final yearExact = [
        for (final m in contenders)
          if (imported.year != null && m.year == imported.year) m,
      ];
      Media? pick;
      var auto = false;
      if (yearExact.isNotEmpty && formatFitting.isNotEmpty) {
        pick = _bestFit(imported, yearExact);
        auto = true;
      } else if (contenders.length == 1 && formatFitting.isNotEmpty) {
        pick = contenders.single;
        // Unique exact title: auto unless the year is far off
        // (remake risk) or it is a movie the user watched many
        // episodes of (TV/movie same-title risk).
        auto =
            !yearFar(pick) &&
            !(pick.format == 'MOVIE' && imported.maxWatchedEpisode > 1);
      } else {
        // Several same-title works and no decisive year: suggest
        // the closest year / best episode fit, never guess.
        pick = _bestFit(imported, contenders);
        auto = false;
      }
      if (auto) {
        return _withStatus(
          imported,
          MatchConfidence.titleYearMatch,
          media: pick,
        );
      }
      return MatchedImportItem(
        imported: imported,
        confidence: MatchConfidence.fuzzySuggested,
        suggestedMedia: pick,
        anivioStatus: anivioStatusOf(pick.id),
      );
    }

    // Same tokens, different order ("Days 91" for "91 Days" — Cloud
    // lists it reversed). Auto only when unique and year/format do
    // not conflict; otherwise it is just a strong suggestion below.
    final tokenExact = [
      for (final m in pool)
        if (formatOk(m) &&
            namesOf(m).any((name) => targets.any((t) => _sameTokens(t, name))))
          m,
    ];
    if (tokenExact.length == 1 && !yearFar(tokenExact.single)) {
      return _withStatus(
        imported,
        MatchConfidence.titleYearMatch,
        media: tokenExact.single,
      );
    }

    // Strong fuzzy only, and only as a suggestion.
    Media? bestFuzzy;
    var bestScore = 0.0;
    for (final candidate in pool) {
      for (final name in namesOf(candidate)) {
        for (final target in targets) {
          final score = titleSimilarity(target, name);
          if (score > bestScore) {
            bestScore = score;
            bestFuzzy = candidate;
          }
        }
      }
    }
    if (bestFuzzy != null && bestScore >= 0.85) {
      return MatchedImportItem(
        imported: imported,
        confidence: MatchConfidence.fuzzySuggested,
        suggestedMedia: bestFuzzy,
        anivioStatus: anivioStatusOf(bestFuzzy.id),
      );
    }
    return MatchedImportItem(
      imported: imported,
      confidence: lookupFailed
          ? MatchConfidence.lookupFailed
          : MatchConfidence.unmatched,
    );
  }

  static bool _sameTokens(String a, String b) {
    final aTokens = a.split(' ')..sort();
    final bTokens = b.split(' ')..sort();
    if (aTokens.length < 2 || aTokens.length != bTokens.length) return false;
    for (var i = 0; i < aTokens.length; i++) {
      if (aTokens[i] != bTokens[i]) return false;
    }
    return true;
  }

  /// Among same-title contenders: closest year first, then the
  /// episode count that can actually hold the watched episodes
  /// (smallest sufficient count), then search order.
  Media _bestFit(ImportedAnime imported, List<Media> contenders) {
    final sorted = List<Media>.of(contenders);
    sorted.sort((a, b) {
      int yearGap(Media m) => (imported.year == null || m.year == null)
          ? 1 << 20
          : (imported.year! - m.year!).abs();
      final byYear = yearGap(a).compareTo(yearGap(b));
      if (byYear != 0) return byYear;
      int episodeRank(Media m) {
        final episodes = m.episodes;
        if (episodes == null) return 1 << 20;
        // Counts that hold the watched episodes rank by closeness;
        // counts too small rank last.
        return episodes >= imported.maxWatchedEpisode
            ? episodes
            : (1 << 19) + episodes;
      }

      return episodeRank(a).compareTo(episodeRank(b));
    });
    return sorted.first;
  }

  MatchedImportItem _withStatus(
    ImportedAnime imported,
    MatchConfidence confidence, {
    required Media media,
  }) {
    final status = anivioStatusOf(media.id);
    // Anivio already says 'completed': nothing to add, Anivio wins.
    if (status == 'completed') {
      return MatchedImportItem(
        imported: imported,
        confidence: confidence,
        media: media,
        anivioStatus: status,
        conflict: true,
      );
    }
    return MatchedImportItem(
      imported: imported,
      confidence: confidence,
      media: media,
      anivioStatus: status,
    );
  }
}
