import 'dart:async';
import 'dart:convert';

import '../api/api_client.dart';
import '../continuation.dart';
import '../models.dart';
import '../search_merge.dart';

/// What the season tab needs from a catalog source. Injected into the
/// season screen so tests drive it with a fake and never touch the network.
abstract interface class SeasonSource {
  /// One season's anime, most popular (or highest scored) first.
  /// [genre] is an AniList genre name ('Action', 'Comedy', …) or null
  /// for every genre. [sort] is an AniList MediaSort value.
  Future<List<Media>> season({
    required SeasonKind season,
    required int year,
    String sort,
    String? genre,
    int per,
    int page = 1,
  });

  /// Not-yet-released works of one [type] ('ANIME' or 'MANGA'), soonest
  /// first. Manhwa is type MANGA with [country] 'KR'.
  Future<List<Media>> upcoming({
    required String type,
    String? country,
    int per,
    int page = 1,
  });
}

/// What the catalog screens (home, discover, search, details) need from
/// AniList. Injected so widget tests drive the screens with a fake and
/// never touch the network.
abstract interface class BrowseSource {
  /// One page of works: [sort] is an AniList MediaSort, [genre] an
  /// AniList genre name, [format] an AniList MediaFormat (e.g. MOVIE).
  Future<List<Media>> browse({
    String sort,
    String type,
    String? country,
    String? genre,
    String? format,
    int page,
    int per,
  });

  /// Title search across anime and manga.
  Future<List<Media>> search(String q, {int page = 1, int per = 24});

  /// The full detail record for one work.
  Future<RichDetail> richDetail(int id);

  /// Episodes that already aired, newest first.
  Future<List<AiredEpisode>> aired({int page, int per});
}

/// AniList public GraphQL API (open metadata).
class AniListSource
    implements SourceMediaLookup, AdaptationLookup, SeasonSource, BrowseSource {
  AniListSource(this._api);
  final ApiClient _api;
  static const _endpoint = 'https://graphql.anilist.co';

  /// Identical in-flight queries share one request: home, season and
  /// discover firing the same AniList query at once was part of the
  /// rate-limit (429) bursts that errored whole sections.
  final Map<String, Future<dynamic>> _inFlight = {};

  /// Season/upcoming answers, kept so a failed refresh can serve the
  /// last good list instead of an error card (fresh for [_cacheTtl],
  /// then refetched, stale only on failure).
  final Map<String, (DateTime, List<Media>)> _listCache = {};
  static const _cacheTtl = Duration(minutes: 10);

  /// One AniList POST with retry: 429 (rate limit), 5xx and transport
  /// failures (no status: timeout/DNS) retry up to 3 attempts with
  /// backoff — longer after a 429. A 200 carrying GraphQL errors and
  /// no data is a failure too, not an empty list. Other 4xx answers
  /// are final. Per-attempt timeout 20s (the shared client's 12s cut
  /// slow-but-alive AniList answers).
  Future<dynamic> _post(Map<String, dynamic> body) {
    final key = jsonEncode(body);
    final existing = _inFlight[key];
    if (existing != null) return existing;
    final future = _postWithRetry(body);
    _inFlight[key] = future;
    // Block bodies: remove() returns the stored future itself, so an
    // arrow returning it would make this cleanup branch adopt (and
    // re-report, unhandled) the request's own error even when the
    // caller handles it — e.g. the catalog's Jikan fallback.
    unawaited(
      future.then(
        (_) {
          _inFlight.remove(key);
        },
        onError: (_) {
          _inFlight.remove(key);
        },
      ),
    );
    return future;
  }

  Future<dynamic> _postWithRetry(Map<String, dynamic> body) async {
    Object? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final j = await _api.postJson(
          _endpoint,
          body,
          timeout: const Duration(seconds: 20),
        );
        if (j is Map && j['data'] == null && j['errors'] != null) {
          throw ApiException('تعذّر جلب البيانات. حاول مرة ثانية.');
        }
        return j;
      } on ApiException catch (e) {
        lastError = e;
        final retryable =
            e.status == null || e.status == 429 || (e.status ?? 0) >= 500;
        if (!retryable || attempt == 2) rethrow;
        await Future<void>.delayed(
          e.status == 429
              ? Duration(seconds: attempt == 0 ? 2 : 5)
              : Duration(milliseconds: attempt == 0 ? 800 : 2000),
        );
      }
    }
    throw lastError ?? ApiException('تعذّر جلب البيانات. حاول مرة ثانية.');
  }

  /// [fetch] with the season/upcoming cache: fresh answer inside the
  /// TTL, refetch after it, last good list when the refetch fails.
  Future<List<Media>> _cachedList(
    String key,
    Future<List<Media>> Function() fetch,
  ) async {
    final hit = _listCache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < _cacheTtl) {
      return hit.$2;
    }
    try {
      final works = await fetch();
      _listCache[key] = (DateTime.now(), works);
      return works;
    } catch (_) {
      if (hit != null) return hit.$2;
      rethrow;
    }
  }

  static const _listQuery = r'''
query ($sort: [MediaSort], $type: MediaType, $per: Int, $page: Int, $country: CountryCode) {
  Page(page: $page, perPage: $per) {
    media(sort: $sort, type: $type, countryOfOrigin: $country, isAdult: false) {
      id title { romaji english } averageScore seasonYear startDate { year } episodes chapters genres format countryOfOrigin bannerImage coverImage { extraLarge large medium }
    }
  }
}''';

  // synonyms + idMal ride along: import matching compares source-app
  // romaji titles against every name AniList knows, and resolves MAL
  // ids directly. Without them only the English title survived into
  // Media.name and romaji-titled works could never match.
  static const _searchQuery = r'''
query ($q: String, $page: Int, $per: Int, $type: MediaType) {
  Page(page: $page, perPage: $per) {
    media(search: $q, type: $type, sort: [SEARCH_MATCH], isAdult: false) {
      id idMal type synonyms title { romaji english } averageScore seasonYear startDate { year } episodes chapters genres format countryOfOrigin bannerImage coverImage { extraLarge large medium }
    }
  }
}''';

  /// Fields every import-matching candidate needs (all title variants,
  /// year, format, episode count, MAL id).
  static const _importFields =
      'id idMal type synonyms title { romaji english } averageScore '
      'seasonYear startDate { year } episodes genres format '
      'countryOfOrigin bannerImage '
      'coverImage { extraLarge large medium }';

  /// Anime-only title searches for import matching, batched into ONE
  /// GraphQL request with an aliased Page per query. Matching a
  /// 346-title Cloud history one search per title (3 at a time) blew
  /// through AniList's rate limit; most lookups then failed and were
  /// reported as "not found". Eight aliases per request keeps the
  /// whole history to ~44 paced requests. Results align by index
  /// with [queries]; a failed request throws (the matcher retries
  /// with backoff, then marks those titles lookup-failed — never
  /// silently not-found).
  Future<List<List<Media>>> searchAnimeBatch(List<String> queries) async {
    if (queries.isEmpty) return const [];
    final vars = StringBuffer();
    final body = StringBuffer();
    final variables = <String, dynamic>{};
    for (var i = 0; i < queries.length; i++) {
      vars.write('\$q$i: String${i == queries.length - 1 ? '' : ', '}');
      body.writeln(
        '  a$i: Page(page: 1, perPage: 12) { media(search: \$q$i, '
        'type: ANIME, sort: [SEARCH_MATCH], isAdult: false) '
        '{ $_importFields } }',
      );
      variables['q$i'] = queries[i];
    }
    final j = await _post({
      'query': 'query ($vars) {\n$body}',
      'variables': variables,
    });
    final data = j is Map ? j['data'] : null;
    if (data is! Map) throw ApiException('ما وصلت بيانات. حاول مرة ثانية.');
    return [
      for (var i = 0; i < queries.length; i++)
        [
          for (final m in ((data['a$i'] as Map?)?['media'] as List? ?? []))
            _media(m, manga: false),
        ],
    ];
  }

  /// Anime by MyAnimeList ids, one request for up to 50 ids
  /// (AniList `idMal_in`). Slayer/Witcher histories carry MAL ids;
  /// resolving them directly is exact and needs no title search.
  /// Throws on failure like [searchAnimeBatch].
  Future<List<Media>> byMalIds(List<int> malIds) async {
    if (malIds.isEmpty) return const [];
    final j = await _post({
      'query':
          'query (\$ids: [Int]) { Page(page: 1, perPage: 50) '
          '{ media(idMal_in: \$ids, type: ANIME, isAdult: false) '
          '{ $_importFields } } }',
      'variables': {'ids': malIds},
    });
    return [for (final m in _mediaList(j)) _media(m, manga: false)];
  }

  /// Cover URLs by AniList id, batched (50 per request, anime and
  /// manga alike). For library rows stored without a poster: the id
  /// is already known, so this is exact — no title matching. Ids
  /// AniList has no cover for are simply absent from the result.
  Future<Map<int, String>> coversByIds(List<int> ids) async {
    final out = <int, String>{};
    for (var i = 0; i < ids.length; i += 50) {
      final chunk = ids.sublist(i, i + 50 > ids.length ? ids.length : i + 50);
      final j = await _post({
        'query':
            'query (\$ids: [Int]) { Page(page: 1, perPage: 50) '
            '{ media(id_in: \$ids, isAdult: false) '
            '{ id coverImage { extraLarge large medium } } } }',
        'variables': {'ids': chunk},
      });
      for (final m in _mediaList(j)) {
        final cover = m['coverImage'] as Map?;
        final url = (cover?['large'] ?? cover?['medium']) as String?;
        final id = m['id'] as int?;
        if (id != null && url != null && url.isNotEmpty) out[id] = url;
      }
    }
    return out;
  }

  @override
  Future<List<Media>> search(String q, {int page = 1, int per = 24}) async {
    // ANIME and MANGA (manhwa included: type MANGA, country KR) are
    // searched separately and merged: one untyped AniList search
    // ranks a partial phrase's anime first and can return only a
    // couple of hits, hiding the manhwa of the same work entirely
    // (TBATE, device bug 25). Interleaved by rank, deduped by id.
    Future<List<Media>> typed(String type) async {
      final j = await _post({
        'query': _searchQuery,
        'variables': {'q': q, 'page': page, 'per': per, 'type': type},
      });
      return [
        for (final m in _mediaList(j)) _media(m, manga: m['type'] == 'MANGA'),
      ];
    }

    final both = await Future.wait([typed('ANIME'), typed('MANGA')]);
    final interleaved = <Media>[];
    for (var i = 0; i < per; i++) {
      for (final list in both) {
        if (i < list.length) interleaved.add(list[i]);
      }
    }
    // Dedupe by id AND normalized title + type: AniList lists some
    // works under several ids/spellings, and id-only dedupe let the
    // same work fill the grid (Dark Summoner, 62 results). Anime
    // and manga of the same title both survive (type-scoped keys).
    return dedupeSearchResults(interleaved);
  }

  /// AniList's own genre collection (GenreCollection), so genre
  /// chips/queries are driven by fetched data, not a hard-coded
  /// list (user 2026-12-15: «اربطهم بكود يجلب التصنيفات»).
  Future<List<String>> genreCollection() async {
    final j = await _post({
      'query': 'query { GenreCollection }',
      'variables': <String, dynamic>{},
    });
    final list = j['data']?['GenreCollection'] as List? ?? const [];
    return [
      for (final g in list)
        if (g is String && g.isNotEmpty) g,
    ];
  }

  /// One media node as a [Media]. Null-tolerant: a node missing a title
  /// or cover still yields a row (empty strings) instead of killing the
  /// whole list; the screens render a placeholder cover for ''.
  Media _media(dynamic m, {required bool manga}) {
    final title = m['title'] as Map?;
    final cover = m['coverImage'] as Map?;
    final score = m['averageScore'] as int?;
    final name = (title?['english'] ?? title?['romaji'] ?? '') as String;
    return Media(
      name,
      (cover?['large'] ?? cover?['medium'] ?? '') as String,
      meta: score == null ? '' : (score / 10).toStringAsFixed(1),
      id: m['id'] as int?,
      manga: manga,
      banner: m['bannerImage'] as String?,
      coverMedium: cover?['medium'] as String?,
      coverExtraLarge: cover?['extraLarge'] as String?,
      year:
          m['seasonYear'] as int? ?? (m['startDate'] as Map?)?['year'] as int?,
      episodes: m['episodes'] as int?,
      chapters: m['chapters'] as int?,
      country: m['countryOfOrigin'] as String?,
      format: m['format'] as String?,
      kind: m['countryOfOrigin'] == 'KR' ? 'manhwa' : null,
      genres: [for (final g in (m['genres'] as List? ?? [])) '$g'],
      // Every other name AniList knows (the title variant that is not
      // the display name, plus synonyms), for import matching.
      altTitles: [
        for (final t in [
          title?['romaji'],
          title?['english'],
          ...(m['synonyms'] as List? ?? []),
        ])
          if (t is String && t.isNotEmpty && t != name) t,
      ],
      idMal: m['idMal'] as int?,
    );
  }

  static const _airedQuery = r'''
query ($now: Int, $page: Int, $per: Int) {
  Page(page: $page, perPage: $per) {
    airingSchedules(airingAt_lesser: $now, sort: TIME_DESC) {
      airingAt episode
      media { id idMal isAdult countryOfOrigin title { romaji english native } synonyms averageScore seasonYear startDate { year } episodes genres format bannerImage coverImage { extraLarge large medium } }
    }
  }
}''';

  /// Next airing (episode + exact time) for the given AniList ids,
  /// for scheduling phone alerts. Works with no scheduled next
  /// episode are simply absent — never guessed.
  Future<Map<int, ({int episode, DateTime at})>> upcomingFor(
    List<int> ids,
  ) async {
    if (ids.isEmpty) return const {};
    // Every followed work, in pages of 50: taking only the first
    // 50 silently dropped episode alerts for larger libraries.
    final list = <dynamic>[];
    for (var i = 0; i < ids.length; i += 50) {
      final j = await _post({
        'query': r'query ($ids: [Int]) { Page(page: 1, perPage: 50) { media(id_in: $ids, type: ANIME) { id nextAiringEpisode { episode airingAt } } } }',
        'variables': {'ids': ids.skip(i).take(50).toList()},
      });
      list.addAll(j['data']['Page']['media'] as List);
    }
    return {
      for (final m in list)
        if (m['nextAiringEpisode'] != null)
          m['id'] as int: (
            episode: m['nextAiringEpisode']['episode'] as int,
            at: DateTime.fromMillisecondsSinceEpoch(
              (m['nextAiringEpisode']['airingAt'] as int) * 1000,
            ),
          ),
    };
  }

  /// Episodes that already aired, newest first (AniList airing schedule).
  @override
  Future<List<AiredEpisode>> aired({int page = 1, int per = 20}) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final j = await _post({
      'query': _airedQuery,
      'variables': {'now': now, 'page': page, 'per': per},
    });
    final list = j['data']['Page']['airingSchedules'] as List;
    return [
      for (final e in list)
        if (e['media'] != null && e['media']['isAdult'] != true)
          AiredEpisode(
            _media(e['media'], manga: false),
            e['episode'] as int,
            DateTime.fromMillisecondsSinceEpoch((e['airingAt'] as int) * 1000),
          ),
    ];
  }

  static const _detailQuery = r'''
query ($id: Int) {
  Media(id: $id) { title { romaji english native } synonyms description(asHtml: false) genres episodes chapters }
}''';

  /// AniList synonyms plus the native title: alternate spellings an
  /// Arabic provider may list the work under when neither the English
  /// nor the romaji title matches. Filtering (duplicates, native
  /// titles with no Latin/Arabic letters) happens in titleCandidates.
  static List<String> _synonymsOf(Map m) {
    final title = m['title'] as Map?;
    return [
      for (final s in (m['synonyms'] as List? ?? []))
        if (s is String && s.isNotEmpty) s,
      if (title?['native'] is String && (title!['native'] as String).isNotEmpty)
        title['native'] as String,
    ];
  }

  Future<List<Media>> list(
    String sort, {
    String type = 'ANIME',
    int per = 18,
    int page = 1,
    String? country,
  }) async {
    final j = await _post({
      'query': _listQuery,
      'variables': {
        'sort': [sort],
        'type': type,
        'per': per,
        'page': page,
        // A null countryOfOrigin makes AniList return an empty list, so only send it when set.
        'country': ?country,
      },
    });
    return [for (final m in _mediaList(j)) _media(m, manga: type == 'MANGA')];
  }

  static const _browseQuery = r'''
query ($sort: [MediaSort], $type: MediaType, $per: Int, $page: Int, $country: CountryCode, $genre: String, $format: MediaFormat) {
  Page(page: $page, perPage: $per) {
    media(sort: $sort, type: $type, countryOfOrigin: $country, genre: $genre, format: $format, isAdult: false) {
      id title { romaji english } averageScore seasonYear startDate { year } episodes chapters genres format countryOfOrigin bannerImage coverImage { extraLarge large medium }
    }
  }
}''';

  /// Browsing for discover/home: genre and format filters the plain
  /// [list] does not carry. Null filters are omitted from the variables
  /// (a null genre/country makes AniList return nothing).
  @override
  Future<List<Media>> browse({
    String sort = 'POPULARITY_DESC',
    String type = 'ANIME',
    String? country,
    String? genre,
    String? format,
    int page = 1,
    int per = 24,
  }) async {
    final j = await _post({
      'query': _browseQuery,
      'variables': {
        'sort': [sort],
        'type': type,
        'per': per,
        'page': page,
        'country': ?country,
        'genre': ?genre,
        'format': ?format,
      },
    });
    return [for (final m in _mediaList(j)) _media(m, manga: type == 'MANGA')];
  }

  static const _sourceQuery = r'''
query ($id: Int) {
  Media(id: $id) {
    relations {
      edges {
        relationType
        node { id type format countryOfOrigin chapters episodes coverImage { extraLarge large } title { romaji english } }
      }
    }
  }
}''';

  /// The manga / novel the anime adapts, if any (SOURCE relation).
  /// Null for original anime and when AniList has no source relation.
  @override
  Future<SourceMedia?> sourceMedia(int animeId) async {
    // Synthetic/Jikan negative ids are never AniList ids.
    if (animeId <= 0) return null;
    final j = await _post({
      'query': _sourceQuery,
      'variables': {'id': animeId},
    });
    final edges = j['data']['Media']['relations']['edges'] as List? ?? [];
    for (final e in edges) {
      final edge = e as Map<String, dynamic>;
      if (edge['relationType'] != 'SOURCE') continue;
      final n = edge['node'] as Map<String, dynamic>;
      if (n['type'] != 'MANGA') continue;
      final format = '${n['format'] ?? 'MANGA'}';
      if (format != 'MANGA' && format != 'NOVEL') continue;
      final title = n['title'] as Map?;
      final name = (title?['english'] ?? title?['romaji'] ?? '') as String;
      if (name.isEmpty) continue;
      final kind = format == 'NOVEL'
          ? SourceKind.lightNovel
          : (n['countryOfOrigin'] == 'KR'
                ? SourceKind.manhwa
                : SourceKind.manga);
      return SourceMedia(
        id: n['id'] as int,
        title: name,
        kind: kind,
        chapters: n['chapters'] as int?,
      );
    }
    return null;
  }

  /// The anime this manga/manhwa was adapted into (ADAPTATION
  /// relations only). Empty when AniList knows none — the reverse
  /// continuation button then stays hidden, never guessed.
  @override
  Future<List<AdaptationMedia>> adaptations(int mangaId) async {
    if (mangaId <= 0) return const [];
    final j = await _post({
      'query': _sourceQuery,
      'variables': {'id': mangaId},
    });
    final edges = j['data']['Media']['relations']['edges'] as List? ?? [];
    final out = <AdaptationMedia>[];
    for (final e in edges) {
      final edge = e as Map<String, dynamic>;
      if (edge['relationType'] != 'ADAPTATION') continue;
      final n = edge['node'] as Map<String, dynamic>;
      if (n['type'] != 'ANIME') continue;
      final title = n['title'] as Map?;
      final name = (title?['english'] ?? title?['romaji'] ?? '') as String;
      if (name.isEmpty) continue;
      out.add(
        AdaptationMedia(
          id: n['id'] as int,
          title: name,
          episodes: n['episodes'] as int?,
          cover: (n['coverImage'] as Map?)?['large'] as String?,
        ),
      );
    }
    return out;
  }

  /// AniList descriptions carry source/streaming notes
  /// ('(Source: Tapas, edited)', 'Note: ... streaming ...') that are
  /// not part of the story: strip them before the text is shown or
  /// sent for Arabic translation, so they never reach the Arabic UI
  /// in either language.
  static String stripSynopsisNotes(String raw) {
    var out = raw
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]*>'), ' ');
    out = out
        .replaceAll(RegExp(r'\(\s*Source:[^)]*\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(\s*Note:[^)]*\)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(edited\)', caseSensitive: false), '');
    final noteStart = RegExp(r'^\s*(Note|Source)\s*:', caseSensitive: false);
    final streaming = RegExp(
      r'\b(streaming|simulcast|simuldub)\b',
      caseSensitive: false,
    );
    final paras = <String>[];
    for (final para in out.split(RegExp(r'\n\s*\n'))) {
      // A note paragraph goes whole, wrapped lines included.
      if (noteStart.hasMatch(para)) continue;
      final lines = [
        for (final ln in para.split('\n'))
          if (!noteStart.hasMatch(ln) && !streaming.hasMatch(ln)) ln,
      ];
      final joined = lines.join('\n').trim();
      if (joined.isNotEmpty) paras.add(joined);
    }
    return paras.join('\n\n').replaceAll(RegExp(r'[ \t]+'), ' ').trim();
  }

  Future<Detail> detail(int id, {bool manga = false}) async {
    if (id <= 0) throw ApiException('ما وصلت بيانات. حاول مرة ثانية.');
    final j = await _post({
      'query': _detailQuery,
      'variables': {'id': id},
    });
    final m = j['data']['Media'];
    final raw = (m['description'] ?? '') as String;
    final text = stripSynopsisNotes(raw).replaceAll(RegExp(r'\s+'), ' ');
    // Romaji title: the alternate backend search title for the player.
    // It is the title the Arabic backend usually lists the show under;
    // the detail screen passes it on only when it differs from the
    // display title.
    final title = m['title'] as Map?;
    final romaji = (title?['romaji'] ?? '') as String;
    return Detail(
      text,
      [for (final g in (m['genres'] as List? ?? [])) g as String],
      (m['episodes'] ?? m['chapters'] ?? 0) as int,
      altTitle: romaji.isEmpty ? null : romaji,
      synonyms: _synonymsOf(m),
    );
  }

  static const _seasonQuery = r'''
query ($season: MediaSeason, $year: Int, $sort: [MediaSort], $per: Int, $genre: String, $page: Int) {
  Page(page: $page, perPage: $per) {
    media(season: $season, seasonYear: $year, type: ANIME, sort: $sort, genre: $genre, isAdult: false) {
      id title { romaji english } averageScore genres episodes seasonYear
      bannerImage coverImage { extraLarge large medium } startDate { year month day }
    }
  }
}''';

  static const _upcomingQuery = r'''
query ($type: MediaType, $per: Int, $country: CountryCode, $after: FuzzyDateInt, $page: Int) {
  Page(page: $page, perPage: $per) {
    media(type: $type, status: NOT_YET_RELEASED, sort: [START_DATE],
          countryOfOrigin: $country, startDate_greater: $after, isAdult: false) {
      id title { romaji english } averageScore genres episodes seasonYear
      bannerImage coverImage { extraLarge large medium } startDate { year month day }
    }
  }
}''';

  /// One season's anime. Throws [ApiException] on any network, HTTP or
  /// GraphQL failure — the season screen turns that into its error state
  /// with retry; nothing is invented here.
  @override
  Future<List<Media>> season({
    required SeasonKind season,
    required int year,
    String sort = 'POPULARITY_DESC',
    String? genre,
    int per = 30,
    int page = 1,
  }) => _cachedList(
    'season:${season.api}:$year:$sort:${genre ?? ''}:$per:$page',
    () async {
      final j = await _post({
        'query': _seasonQuery,
        'variables': {
          'season': season.api,
          'year': year,
          'sort': [sort],
          'per': per,
          'page': page,
          // Like countryOfOrigin in [list]: a null genre returns
          // nothing, so it is only sent when a filter is actually chosen.
          'genre': ?genre,
        },
      });
      return [for (final m in _mediaList(j)) _seasonMedia(m, manga: false)];
    },
  );

  /// Announced works that have not started yet, soonest first. Only
  /// works dated after today are asked for, so stale unreleased entries
  /// with past dates do not pose as upcoming.
  @override
  Future<List<Media>> upcoming({
    required String type,
    String? country,
    int per = 20,
    int page = 1,
  }) {
    final now = DateTime.now();
    final today = now.year * 10000 + now.month * 100 + now.day;
    return _cachedList(
      'upcoming:$type:${country ?? ''}:$per:$page:$today',
      () async {
        final j = await _post({
          'query': _upcomingQuery,
          'variables': {
            'type': type,
            'per': per,
            'page': page,
            'after': today,
            'country': ?country,
          },
        });
        return [
          for (final m in _mediaList(j))
            _seasonMedia(m, manga: type == 'MANGA'),
        ];
      },
    );
  }

  static const _richQuery = r"""
query ($id: Int) {
  Media(id: $id) {
    id type format countryOfOrigin status source season seasonYear isAdult
    title { romaji english native }
    synonyms
    description(asHtml: false)
    genres episodes nextAiringEpisode { episode } chapters volumes duration
    averageScore meanScore popularity favourites
    bannerImage coverImage { extraLarge large }
    startDate { year month day } endDate { year month day }
    studios(isMain: true) { nodes { name } }
    characters(sort: [ROLE, RELEVANCE], perPage: 24) {
      edges {
        role
        node { name { full } image { large } }
        voiceActors(language: JAPANESE) { name { full } image { large } }
      }
    }
    staff(sort: [RELEVANCE], perPage: 18) {
      edges { role node { name { full } image { large } } }
    }
    tags { name rank isMediaSpoiler }
    trailer { id site thumbnail }
    relations {
      edges {
        relationType
        node {
          id type title { romaji english } averageScore seasonYear
          startDate { year } episodes chapters genres format
          countryOfOrigin bannerImage coverImage { extraLarge large medium }
        }
      }
    }
    recommendations(sort: [RATING_DESC], perPage: 8) {
      nodes { mediaRecommendation {
        id type title { romaji english } averageScore seasonYear startDate { year } episodes chapters genres format countryOfOrigin bannerImage coverImage { extraLarge large medium }
      } }
    }
    stats {
      scoreDistribution { score amount }
      statusDistribution { status amount }
    }
  }
}""";

  /// The full detail record. Throws [ApiException] on any network, HTTP
  /// or GraphQL failure; parsing itself is null-tolerant so one missing
  /// sub-object never kills the page.
  @override
  Future<RichDetail> richDetail(int id) async {
    if (id <= 0) throw ApiException('ما وصلت بيانات. حاول مرة ثانية.');
    final j = await _post({
      'query': _richQuery,
      'variables': {'id': id},
    });
    final m = (j is Map ? j['data'] : null) is Map ? j['data']['Media'] : null;
    if (m is! Map) throw ApiException('ما وصلت بيانات. حاول مرة ثانية.');
    // Exact-title rule: stats (and everything else) are only shown
    // when AniList answered for the very id that was asked for.
    if (m['id'] != id) {
      throw ApiException('وصل عمل مختلف. حاول مرة ثانية.');
    }
    final title = m['title'] as Map?;
    final english = title?['english'] as String?;
    final romaji = title?['romaji'] as String?;
    final native = title?['native'] as String?;
    final display = english ?? romaji ?? '';
    // Every name AniList gives the work, for Arabic-source
    // resolution. Synonyms are capped (full titles first in AniList
    // order, abbreviations dropped) so resolution does not fan out
    // into a dozen backend searches per work.
    final synonyms = [
      for (final syn in (m['synonyms'] as List? ?? const []))
        if (syn is String && syn.trim().length >= 4) syn.trim(),
    ].take(5);
    final titleVariants = <String>[];
    for (final v in [english, romaji, native, ...synonyms]) {
      final t = (v ?? '').trim();
      if (t.isNotEmpty && !titleVariants.contains(t)) titleVariants.add(t);
    }
    final raw = (m['description'] ?? '') as String;
    final synopsis = stripSynopsisNotes(raw);
    DateTime? dateOf(dynamic d) {
      if (d is! Map) return null;
      final y = d['year'] as int?,
          mo = d['month'] as int?,
          da = d['day'] as int?;
      return (y != null && mo != null && da != null)
          ? DateTime(y, mo, da)
          : null;
    }

    final chars = <CharacterInfo>[];
    final charEdges = (m['characters'] as Map?)?['edges'] as List? ?? [];
    for (final e in charEdges) {
      if (e is! Map) continue;
      final node = e['node'] as Map?;
      final name = (node?['name'] as Map?)?['full'] as String?;
      if (name == null || name.isEmpty) continue;
      final vas = e['voiceActors'] as List? ?? [];
      final va = vas.isEmpty ? null : vas.first as Map?;
      chars.add(
        CharacterInfo(
          name: name,
          image: (node?['image'] as Map?)?['large'] as String?,
          role: '${e['role'] ?? ''}',
          voiceActor: (va?['name'] as Map?)?['full'] as String?,
          voiceActorImage: (va?['image'] as Map?)?['large'] as String?,
        ),
      );
    }
    final staff = <StaffInfo>[];
    final staffEdges = (m['staff'] as Map?)?['edges'] as List? ?? [];
    for (final e in staffEdges) {
      if (e is! Map) continue;
      final node = e['node'] as Map?;
      final name = (node?['name'] as Map?)?['full'] as String?;
      if (name == null || name.isEmpty) continue;
      staff.add(
        StaffInfo(
          name: name,
          role: '${e['role'] ?? ''}',
          image: (node?['image'] as Map?)?['large'] as String?,
        ),
      );
    }
    final similar = <Media>[];
    final recNodes = (m['recommendations'] as Map?)?['nodes'] as List? ?? [];
    for (final n in recNodes) {
      final rec = (n as Map?)?['mediaRecommendation'];
      if (rec is! Map || rec['id'] == id) continue;
      similar.add(_media(rec, manga: rec['type'] == 'MANGA'));
      if (similar.length >= 4) break;
    }
    final tags = <ContentTag>[
      for (final t in (m['tags'] as List? ?? const []))
        if (t is Map && t['name'] is String && t['rank'] is num)
          ContentTag(t['name'] as String, (t['rank'] as num).toInt()),
    ];
    const partRelations = {
      'PREQUEL',
      'SEQUEL',
      'PARENT',
      'SIDE_STORY',
      'SPIN_OFF',
      'ALTERNATIVE',
    };
    final related = <RelatedWork>[];
    final relEdges = (m['relations'] as Map?)?['edges'] as List? ?? [];
    for (final e in relEdges) {
      if (e is! Map) continue;
      final type = '${e['relationType'] ?? ''}';
      final node = e['node'];
      if (!partRelations.contains(type) || node is! Map || node['id'] == id) {
        continue;
      }
      related.add(
        RelatedWork(_media(node, manga: node['type'] == 'MANGA'), type),
      );
    }
    final trailer = m['trailer'] as Map?;
    final stats = m['stats'] as Map?;
    // AniList score buckets are 10..100 in tens (labelled 1..10 in
    // the UI); anything outside that, or a non-positive amount, is
    // dropped instead of drawn. Duplicate rows sum, never overwrite.
    final scores = <int, int>{};
    for (final s in (stats?['scoreDistribution'] as List? ?? [])) {
      if (s is Map && s['score'] is num && s['amount'] is num) {
        final score = (s['score'] as num).toInt();
        final amount = (s['amount'] as num).toInt();
        if (score >= 10 && score <= 100 && score % 10 == 0 && amount > 0) {
          scores[score] = (scores[score] ?? 0) + amount;
        }
      }
    }
    const knownStatuses = {
      'CURRENT',
      'PLANNING',
      'COMPLETED',
      'DROPPED',
      'PAUSED',
      'REPEATING',
    };
    final statuses = <String, int>{};
    for (final s in (stats?['statusDistribution'] as List? ?? [])) {
      if (s is Map && s['status'] is String && s['amount'] is num) {
        final status = s['status'] as String;
        final amount = (s['amount'] as num).toInt();
        if (knownStatuses.contains(status) && amount > 0) {
          statuses[status] = (statuses[status] ?? 0) + amount;
        }
      }
    }
    final cover = m['coverImage'] as Map?;
    return RichDetail(
      id: id,
      title: display,
      altTitle: (romaji != null && romaji != display) ? romaji : null,
      synonyms: _synonymsOf(m),
      englishTitle: english,
      titleVariants: titleVariants,
      synopsis: synopsis,
      genres: [for (final g in (m['genres'] as List? ?? [])) '$g'],
      episodes: m['episodes'] as int?,
      nextAiringEpisode: ((m['nextAiringEpisode'] as Map?)?['episode'] as num?)
          ?.toInt(),
      chapters: m['chapters'] as int?,
      volumes: m['volumes'] as int?,
      duration: m['duration'] as int?,
      format: m['format'] as String?,
      country: m['countryOfOrigin'] as String?,
      kind: m['countryOfOrigin'] == 'KR' ? 'manhwa' : null,
      status: m['status'] as String?,
      source: m['source'] as String?,
      season: m['season'] as String?,
      seasonYear: m['seasonYear'] as int?,
      startDate: dateOf(m['startDate']),
      endDate: dateOf(m['endDate']),
      averageScore: m['averageScore'] as int?,
      meanScore: m['meanScore'] as int?,
      popularity: m['popularity'] as int?,
      favourites: m['favourites'] as int?,
      isAdult: m['isAdult'] == true,
      cover: (cover?['extraLarge'] ?? cover?['large']) as String?,
      banner: m['bannerImage'] as String?,
      studios: [
        for (final n in ((m['studios'] as Map?)?['nodes'] as List? ?? []))
          if (n is Map && n['name'] is String) n['name'] as String,
      ],
      characters: chars,
      staff: staff,
      similar: similar,
      tags: tags,
      related: related,
      trailerId: trailer?['id'] as String?,
      trailerSite: trailer?['site'] as String?,
      trailerThumbnail: trailer?['thumbnail'] as String?,
      scoreDistribution: scores,
      statusDistribution: statuses,
    );
  }

  /// The media list out of a Page response, or an [ApiException] when
  /// AniList answered with GraphQL errors instead of data.
  List<dynamic> _mediaList(dynamic j) {
    final data = j is Map ? j['data'] : null;
    final page = data is Map ? data['Page'] : null;
    final list = page is Map ? page['media'] : null;
    if (list is! List) {
      throw ApiException('ما وصلت بيانات. حاول مرة ثانية.');
    }
    return list;
  }

  Media _seasonMedia(dynamic m, {required bool manga}) {
    final sd = m['startDate'] as Map?;
    final y = sd?['year'] as int?;
    final mo = sd?['month'] as int?;
    final d = sd?['day'] as int?;
    return Media(
      (m['title']['english'] ?? m['title']['romaji'] ?? '') as String,
      (m['coverImage']['large'] ?? '') as String,
      meta: m['averageScore'] == null
          ? ''
          : ((m['averageScore'] as int) / 10).toStringAsFixed(1),
      id: m['id'] as int?,
      manga: manga,
      banner: m['bannerImage'] as String?,
      coverMedium: (m['coverImage'] as Map?)?['medium'] as String?,
      coverExtraLarge: (m['coverImage'] as Map?)?['extraLarge'] as String?,
      year: m['seasonYear'] as int? ?? y,
      episodes: m['episodes'] as int?,
      genres: [for (final g in (m['genres'] as List? ?? [])) g as String],
      // A partly-known date (year only, say) is not a release date: the
      // countdown needs a real day, so it stays null rather than guessed.
      startDate: (y != null && mo != null && d != null)
          ? DateTime(y, mo, d)
          : null,
    );
  }
}
