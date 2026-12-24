import 'dart:async';
import 'dart:convert';

import 'api/api_client.dart';
import 'api/backend_client.dart';
import 'models.dart';
import 'repositories/manga_repository.dart';
import 'title_match.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Arabic-subtitled availability and unit lists, from the own backend.
///
/// The backend serves Arabic-subtitled sources only, so a title match
/// there IS the Arabic availability answer; no provider names are ever
/// exposed to the UI. Matching is strict (exact normalized title, the
/// romaji alt title, and the season-suffix equivalence in
/// [sameTitle] — "Black Clover Season 2" is the backend's
/// "Black Clover 2nd Season"): a fuzzy hit could list another show's
/// episodes, so no match returns null/empty — the honest "no Arabic
/// source yet" state — and never an English fallback.
/// Episode listing with its subtitle mode: Arabic source, or raw
/// video whose Arabic subtitles come from addons/auto-translation.
class EpisodeListing {
  const EpisodeListing(
    this.numbers, {
    required this.arabic,
    this.complete = true,
    this.hits = const [],
  });
  final List<int> numbers;
  final bool arabic;

  /// The exact backend matches this listing was resolved from
  /// (Arabic hits first, then raw). Details hands them to the
  /// player inside PlayerArgs so opening an episode does not
  /// repeat the title search + listing fan-out details already
  /// paid for (measured ~5s of the watch-button wait).
  final List<TitleHit> hits;

  EpisodeListing withHits(List<TitleHit> hits) =>
      EpisodeListing(numbers, arabic: arabic, complete: complete, hits: hits);

  /// False while slower backend sources are still finishing behind
  /// this response (progressive listing): show these episodes now,
  /// then re-ask shortly and merge the rest in.
  final bool complete;
  bool get raw => !arabic;
}

abstract interface class ArabicSource {
  Future<EpisodeListing?> episodeListing(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
    bool forceRefresh = false,
  });

  /// Episode numbers available with Arabic subtitles, ascending.
  /// Null when the backend has no match for the title (no Arabic
  /// source). Throws on transport/backend failure so the screen can
  /// offer retry instead of claiming unavailability.
  Future<List<int>?> episodes(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
  });

  /// Arabic chapters for a manga/manhwa title, ascending. Empty when
  /// no Arabic chapters exist. Throws on failure. [forceRefresh]
  /// (sakura pull-to-refresh) skips the in-app cache and sends
  /// force_refresh=true so the backend re-asks every source past
  /// its own caches — a chapter that just landed shows at once.
  Future<List<Chapter>> chapters(
    String title, {
    bool forceRefresh = false,
    List<String> altTitles = const [],
  });

  /// Whether the last [chapters] list is the full union. False
  /// while a slow backend source is still finishing behind the
  /// response: show the list, then re-ask shortly for the rest.
  bool get lastChaptersComplete;

  /// Whether an Arabic source exists for the title: true/false when
  /// the backend answered, null when it could not be asked (offline,
  /// cold start) — the UI then says nothing rather than guessing.
  Future<bool?> available(
    String title, {
    required bool manga,
    String? altTitle,
    List<String> altTitles = const [],
  });

  /// The mandatory Arabic story for the title (anime/manga/manhwa):
  /// Arabic sources first (matched strictly by title like
  /// [episodes]), then the backend's cached free translation of
  /// [english]. Null only when both fail — the screen then offers
  /// retry; English never shows in the Arabic UI.
  Future<String?> synopsisAr(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
    bool manga = false,
    String english = '',
  });

  /// Fire-and-forget: ask the backend to resolve [episode] for
  /// [hits] now, while the user is still on the details screen, so
  /// the tap that opens the player lands on a warm cache instead of
  /// paying cold resolution behind the watch button (13s on a cold
  /// random title, device 2026-12-23). Errors are silent — the
  /// real tap retries and fails honestly if there is no Arabic.
  void warmEpisode(List<TitleHit> hits, int episode);
}

class BackendArabicSource implements ArabicSource {
  BackendArabicSource(this._backend, this._manga);
  final BackendClient _backend;
  final MangaRepository _manga;

  bool _lastChaptersComplete = true;

  @override
  bool get lastChaptersComplete => _lastChaptersComplete;

  @override
  void warmEpisode(List<TitleHit> hits, int episode) {
    // First Arabic hit only: the backend coalesces/caches per
    // source+episode and itself warms first+latest on listing;
    // this covers the resume episode in between. Racing every hit
    // here would recreate the parallel herd that slowed cold
    // resolution down in the first place.
    for (final h in hits) {
      if (!h.arabic) continue;
      unawaited(
        _backend
            .animeEpisode(h.provider, h.id, episode, animeTitle: h.title)
            .then((_) {}, onError: (_) {}),
      );
      return;
    }
  }

  /// In-app synopsis cache: reopening a work shows its Arabic story
  /// instantly instead of re-racing the backend.
  final Map<String, String> _synopsisCache = {};

  /// Episode lists and title resolution are re-asked by details,
  /// synopsis prefetch and the player for the same work. Cache the
  /// settled answer briefly and coalesce identical in-flight calls:
  /// reopening a work (or opening the player right after details)
  /// must not repeat the whole search + listing fan-out.
  static const _listingTtl = Duration(minutes: 5);
  final Map<String, (DateTime, List<TitleHit>)> _resolveCache = {};
  final Map<String, Future<List<TitleHit>>> _resolveInFlight = {};
  final Map<String, (DateTime, EpisodeListing?)> _listingCache = {};
  final Map<String, Future<EpisodeListing?>> _listingInFlight = {};
  final Map<String, (DateTime, List<Chapter>)> _chaptersCache = {};
  final Map<String, Future<List<Chapter>>> _chaptersInFlight = {};

  /// Candidate titles for one work: display title first, then every
  /// alternate name AniList gives it (romaji, native, synonyms).
  static List<String> _candidates(
    String title,
    String? altTitle,
    List<String> altTitles,
  ) => titleCandidates(title, altTitle: altTitle, altTitles: altTitles);

  /// Every backend hit matching any candidate, exact first.
  ///
  /// Phase 1 searches the display title and the romaji alt (plus
  /// their pre-subtitle heads, [searchQueriesFor]) in parallel and
  /// pools the results, matched against ALL candidates: searching
  /// the English title often returns the romaji listing ("Orb: On
  /// the Movements of the Earth" returns "Chi.: Chikyuu no Undou ni
  /// Tsuite"), searching the romaji can return the English one, and
  /// the head query surfaces listings the full English title misses
  /// (Frieren, verified live 2026-12-14). Only when phase 1 matches
  /// nothing does phase 2 search the remaining AniList variants
  /// ([altTitles]: native/synonyms) — providers sometimes list a
  /// work under an alternate romanization or release title, and
  /// that miss read as a false "no Arabic". Phase 2 costs extra
  /// backend searches, so it never runs when phase 1 already found
  /// the work. Matching stays exact/season-canonical against every
  /// candidate; no fuzzy hit is ever accepted.
  ///
  /// A search that fails (the backend answers 503 when every
  /// provider is momentarily down) does not abort the others — it
  /// only surfaces when every search failed and nothing matched, so
  /// the screen offers retry instead of claiming "no Arabic".
  Future<List<TitleHit>> _resolveAnime(
    String title,
    String? altTitle,
    List<String> altTitles, {
    bool includeRaw = false,
    bool forceRefresh = false,
  }) {
    // One superset resolution per work serves both flavours:
    // details opens with a raw-inclusive listing resolve AND an
    // Arabic-only synopsis resolve at the same moment, and keying
    // by flavour ran the whole backend search fan-out twice in
    // parallel (measured details-open searches 5-8s, 2026-12-20).
    // Arabic-only callers get the superset filtered to Arabic hits.
    final key = _candidates(
      title,
      altTitle,
      altTitles,
    ).map(normTitle).join('|');
    List<TitleHit> view(List<TitleHit> hits) => includeRaw
        ? hits
        : [
            for (final h in hits)
              if (h.arabic) h,
          ];
    if (!forceRefresh) {
      final cached = _resolveCache[key];
      if (cached != null &&
          DateTime.now().difference(cached.$1) < _listingTtl) {
        return Future.value(view(cached.$2));
      }
      final inFlight = _resolveInFlight[key];
      if (inFlight != null) return inFlight.then(view);
    }
    final future =
        _resolveAnimeFresh(title, altTitle, altTitles, includeRaw: true).then((
          hits,
        ) {
          // Empty answers stay uncached: they may be a transient
          // upstream hiccup, and honest-empty must stay fresh.
          if (hits.isNotEmpty) _resolveCache[key] = (DateTime.now(), hits);
          return hits;
        });
    _resolveInFlight[key] = future;
    future.then(
      (_) {
        _resolveInFlight.remove(key);
      },
      onError: (_) {
        _resolveInFlight.remove(key);
      },
    );
    return future.then(view);
  }

  Future<List<TitleHit>> _resolveAnimeFresh(
    String title,
    String? altTitle,
    List<String> altTitles, {
    bool includeRaw = false,
  }) async {
    final primary = titleCandidates(title, altTitle: altTitle);
    final all = _candidates(title, altTitle, altTitles);
    final pooled = <dynamic>[];
    Object? lastError;
    var answered = 0;
    Future<void> searchAll(List<String> queries) async {
      final answers = await Future.wait([
        for (final q in queries)
          () async {
            try {
              final r = await _backend.searchAnime(q, includeRaw: includeRaw);
              answered++;
              return r;
            } catch (e) {
              lastError = e;
              return const <dynamic>[];
            }
          }(),
      ]);
      for (final a in answers) {
        pooled.addAll(a);
      }
    }

    final phase1Queries = searchQueriesFor(primary);
    await searchAll(phase1Queries);
    var hits = matchTitleHits(pooled, all);
    if (hits.isEmpty && all.length > primary.length) {
      await searchAll([
        for (final q in searchQueriesFor(all))
          if (!phase1Queries.any((p) => normTitle(p) == normTitle(q))) q,
      ]);
      hits = matchTitleHits(pooled, all);
    }
    final error = lastError;
    if (hits.isEmpty && answered == 0 && error != null) throw error;
    return hits;
  }

  @override
  Future<List<int>?> episodes(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
  }) async => (await episodeListing(
    title,
    altTitle: altTitle,
    altTitles: altTitles,
  ))?.numbers;

  @override
  Future<EpisodeListing?> episodeListing(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
    bool forceRefresh = false,
  }) {
    final key = _candidates(
      title,
      altTitle,
      altTitles,
    ).map(normTitle).join('|');
    if (!forceRefresh) {
      final cached = _listingCache[key];
      if (cached != null &&
          DateTime.now().difference(cached.$1) < _listingTtl) {
        return Future.value(cached.$2);
      }
      final inFlight = _listingInFlight[key];
      if (inFlight != null) return inFlight;
    }
    final future =
        _episodeListingFresh(
          title,
          altTitle: altTitle,
          altTitles: altTitles,
          forceRefresh: forceRefresh,
        ).then((listing) {
          // A partial (progressive) listing is shown now but never
          // cached as final: the incomplete retry must re-ask and
          // merge the completed union instead of the gaps.
          if (listing != null &&
              listing.numbers.isNotEmpty &&
              listing.complete) {
            _listingCache[key] = (DateTime.now(), listing);
          }
          return listing;
        });
    _listingInFlight[key] = future;
    future.then(
      (_) {
        _listingInFlight.remove(key);
      },
      onError: (_) {
        _listingInFlight.remove(key);
      },
    );
    return future;
  }

  Future<EpisodeListing?> _episodeListingFresh(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
    bool forceRefresh = false,
  }) async {
    final hits = await _resolveAnime(
      title,
      altTitle,
      altTitles,
      includeRaw: true,
      forceRefresh: forceRefresh,
    );
    if (hits.isEmpty) return null;
    // Arabic sources race first; raw-video sources only when no
    // Arabic source lists episodes (subtitle addons then supply
    // Arabic). Racing instead of walking hit-by-hit means one slow
    // or hanging listing no longer delays the whole episode list.
    final arabic = [
      for (final h in hits)
        if (h.arabic) h,
    ];
    final raw = [
      for (final h in hits)
        if (!h.arabic && h.raw) h,
    ];
    final resolved = [...arabic, ...raw];
    final arabicListing = await _firstListing(
      arabic,
      forceRefresh: forceRefresh,
    );
    if (arabicListing != null) return arabicListing.withHits(resolved);
    final rawListing = await _firstListing(raw, forceRefresh: forceRefresh);
    return rawListing?.withHits(resolved);
  }

  /// First non-empty listing among [hits], all fetched in parallel.
  /// Null when every hit answered empty/404; throws only when no hit
  /// answered at all, so the screen offers retry instead of claiming
  /// unavailability.
  Future<EpisodeListing?> _firstListing(
    List<TitleHit> hits, {
    bool forceRefresh = false,
  }) async {
    if (hits.isEmpty) return null;
    final done = Completer<EpisodeListing?>();
    var remaining = hits.length;
    var answered = 0;
    Object? lastError;
    for (final hit in hits) {
      () async {
        try {
          final j = await _backend.animeEpisodes(
            hit.provider,
            hit.id,
            animeTitle: hit.title,
            allowRaw: hit.raw,
            forceRefresh: forceRefresh,
          );
          answered++;
          final list = j['episodes'];
          if (list is List) {
            final numbers = <int>{
              for (final n in list)
                if (n is num) n.toInt(),
            }.toList()..sort();
            if (numbers.isNotEmpty && !done.isCompleted) {
              done.complete(
                EpisodeListing(
                  numbers,
                  arabic: j['arabic'] == true || hit.arabic,
                  // Absent on older backends: whole-or-nothing.
                  complete: j['complete'] != false,
                ),
              );
              return;
            }
          }
        } on ApiException catch (e) {
          if (e.status == 404) {
            answered++;
          } else {
            lastError = e;
          }
        } catch (e) {
          lastError = e;
        }
        if (--remaining == 0 && !done.isCompleted) {
          if (answered == 0 && lastError != null) {
            done.completeError(lastError!);
          } else {
            done.complete(null);
          }
        }
      }();
    }
    return done.future;
  }

  @override
  Future<String?> synopsisAr(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
    bool manga = false,
    String english = '',
  }) async {
    // Arabic story is mandatory. All paths race in parallel with
    // short timeouts — Arabic sources AND the cached free
    // translation start together, first Arabic text wins. The old
    // sequential failover (each source 404 ~8s, then translation
    // ~11s) left «جارٍ تجهيز» up for minutes (IPA #41, verified
    // live 2026-12-15). English never shows.
    final cacheKey = '${manga ? 'm' : 'a'}:${title.toLowerCase()}';
    final cached = _synopsisCache[cacheKey] ?? await _synopsisDisk(cacheKey);
    if (cached != null) {
      _synopsisCache[cacheKey] = cached;
      return cached;
    }
    final paths = <Future<String?>>[
      if (manga)
        for (final q in _candidates(title, altTitle, altTitles).take(3))
          _guard(() async {
            final j = await _backend.mangaSynopsis(q);
            return _arabicText(j);
          }),
      if (!manga)
        for (final q in _candidates(title, altTitle, altTitles).take(2))
          _guard(() async {
            final j = await _backend.animeSynopsisByTitle(q);
            return _arabicText(j);
          }),
      if (!manga) _animeSynopsis(title, altTitle, altTitles),
      if (english.trim().isNotEmpty) _translate(english),
    ];
    final text = await _firstArabic(paths);
    if (text != null) {
      _synopsisCache[cacheKey] = text;
      unawaited(_synopsisDiskPut(cacheKey, text));
    }
    return text;
  }

  /// Disk synopsis cache: reopening after an app restart shows the
  /// Arabic story instantly (was memory-only, lost every restart).
  static const _synopsisDiskKey = 'synopsis_ar_cache_v1';
  Future<String?> _synopsisDisk(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_synopsisDiskKey);
      if (raw == null) return null;
      final map = jsonDecode(raw);
      final v = map is Map ? map[key] : null;
      return v is String && v.isNotEmpty ? v : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _synopsisDiskPut(String key, String text) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_synopsisDiskKey);
      final map = <String, dynamic>{
        if (raw != null && jsonDecode(raw) is Map)
          ...(jsonDecode(raw) as Map).cast<String, dynamic>(),
      };
      map[key] = text;
      while (map.length > 300) {
        map.remove(map.keys.first);
      }
      await prefs.setString(_synopsisDiskKey, jsonEncode(map));
    } catch (_) {}
  }

  String? _arabicText(Map<String, dynamic> j) {
    final text = '${j['description_ar'] ?? ''}'.trim();
    return text.isNotEmpty && RegExp(r'[\u0600-\u06ff]').hasMatch(text)
        ? text
        : null;
  }

  /// One path, bounded: a slow source yields null instead of
  /// holding the race (and the panel) hostage.
  Future<String?> _guard(Future<String?> Function() run) async {
    try {
      return await run().timeout(const Duration(seconds: 15));
    } catch (_) {
      return null;
    }
  }

  /// First non-null Arabic text among [paths]; null only when every
  /// path settled empty.
  Future<String?> _firstArabic(List<Future<String?>> paths) {
    if (paths.isEmpty) return Future.value(null);
    final done = Completer<String?>();
    var remaining = paths.length;
    for (final path in paths) {
      path.then((text) {
        if (done.isCompleted) return;
        if (text != null && text.isNotEmpty) {
          done.complete(text);
        } else if (--remaining == 0) {
          done.complete(null);
        }
      });
    }
    return done.future;
  }

  Future<String?> _animeSynopsis(
    String title,
    String? altTitle,
    List<String> altTitles,
  ) async {
    final List<TitleHit> hits;
    try {
      hits = await _resolveAnime(
        title,
        altTitle,
        altTitles,
      ).timeout(const Duration(seconds: 15));
    } catch (_) {
      return null;
    }
    bool storyFirst(TitleHit h) =>
        h.id.startsWith('animecloud-legacy:') || h.id.startsWith('anime4up:');
    final ordered = [
      for (final h in hits)
        if (storyFirst(h)) h,
      for (final h in hits)
        if (!storyFirst(h)) h,
    ].take(4);
    // Sources race each other too: four 8s 404s in parallel cost
    // one 8s wait, not four.
    return _firstArabic([
      for (final hit in ordered)
        _guard(() async {
          final j = await _backend.animeSynopsis(hit.provider, hit.id);
          return _arabicText(j);
        }),
    ]);
  }

  Future<String?> _translate(String english) async {
    if (english.trim().isEmpty) return null;
    try {
      final j = await _backend.translateSynopsis(english);
      final text = '${j['description_ar'] ?? ''}'.trim();
      if (text.isNotEmpty && RegExp(r'[\u0600-\u06ff]').hasMatch(text)) {
        return text;
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<List<Chapter>> chapters(
    String title, {
    bool forceRefresh = false,
    List<String> altTitles = const [],
  }) {
    // Same cache/coalesce as episode listings: details prefetch and
    // the chapters tab ask together; reopening must be instant.
    // Pull-to-refresh passes forceRefresh to ask again past the cache.
    final key = titleCandidates(
      title,
      altTitles: altTitles,
    ).map(normTitle).join('|');
    if (!forceRefresh) {
      final cached = _chaptersCache[key];
      if (cached != null &&
          DateTime.now().difference(cached.$1) < _listingTtl) {
        _lastChaptersComplete = true; // only complete lists cache
        return Future.value(cached.$2);
      }
    }
    Future<List<Chapter>> fetch() async {
      try {
        final out = await _chaptersFresh(
          title,
          altTitles: altTitles,
          forceRefresh: forceRefresh,
        );
        // A partial union (slow source still finishing server-side)
        // is shown now but never cached as final: reopening — or
        // the details tab's incomplete retry — must re-ask and get
        // the completed list instead of the gaps.
        if (out.isNotEmpty && _lastChaptersComplete) {
          _chaptersCache[key] = (DateTime.now(), out);
        }
        return out;
      } finally {
        if (!forceRefresh) _chaptersInFlight.remove(key);
      }
    }

    if (forceRefresh) return fetch();
    return _chaptersInFlight.putIfAbsent(key, fetch);
  }

  Future<List<Chapter>> _chaptersFresh(
    String title, {
    List<String> altTitles = const [],
    bool forceRefresh = false,
  }) async {
    // Display title first, then AniList's other names: Arabic
    // catalogs list many works under romaji/synonym spellings, and
    // asking only the English display title read as a false
    // "no Arabic chapters". Each candidate still matches strictly
    // inside the repository; an empty answer moves to the next
    // name, and only every candidate failing is a failure.
    final candidates = titleCandidates(
      title,
      altTitles: altTitles,
    ).take(4).toList();
    Object? firstError;
    for (final candidate in candidates) {
      final List<Chapter> all;
      try {
        all = await _manga.chaptersFor(
          candidate,
          forceRefresh: forceRefresh,
          arabicOnly: true,
        );
        _lastChaptersComplete = _manga.lastChaptersComplete;
      } on ApiException catch (e) {
        // The backend's 404 is its "no chapters for this title"
        // answer: try the next name before declaring unavailable.
        if (e.status != 404) firstError ??= e;
        continue;
      } catch (e) {
        firstError ??= e;
        continue;
      }
      // Arabic only: the merged repository list can carry English
      // chapters for gaps; those are not offered here. Chapters
      // whose language the source did not state are dropped too —
      // unknown is not Arabic. Dedupe re-uploads of the same
      // chapter number and sort ascending, so the endless chapter
      // list never shows a number twice or out of order whichever
      // source served it.
      final seen = <String>{};
      final out = [
        for (final c in all)
          if (c.language == 'ar' && seen.add(c.number)) c,
      ];
      if (out.isEmpty) continue;
      out.sort(
        (a, b) => (num.tryParse(a.number) ?? 0).compareTo(
          num.tryParse(b.number) ?? 0,
        ),
      );
      return out;
    }
    if (firstError != null) throw firstError;
    return const [];
  }

  @override
  Future<bool?> available(
    String title, {
    required bool manga,
    String? altTitle,
    List<String> altTitles = const [],
  }) async {
    try {
      if (manga) {
        final results = await _backend.searchManga(title);
        return matchTitleHits(results, [title]).isNotEmpty;
      }
      return (await _resolveAnime(
        title,
        altTitle,
        altTitles,
      )).any((h) => h.arabic);
    } catch (_) {
      return null;
    }
  }
}
