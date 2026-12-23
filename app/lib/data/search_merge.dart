import 'models.dart';
import 'title_match.dart';

/// Merging AniList search with the own backend's manga catalog.
///
/// AniList does not index Arabic titles, so «البداية بعد النهاية»
/// found nothing on device (2026-12-16) even though the Arabic
/// sources serve 260 chapters of TBATE. The backend expands the
/// Arabic name to the English title its sources list, so search now
/// asks both and merges: AniList keeps its relevance order, backend
/// works AniList does not have (or does not find under that name)
/// join the grid instead of being invisible.
///
/// A backend-only work has no AniList id, so it carries a stable
/// synthetic negative id instead (see [syntheticWorkId]). Details and
/// chapters still resolve by title, while the int-keyed library,
/// rating, seen and comment stores work exactly as they do for a
/// catalog work. The synthetic range is far below the negative MAL
/// ids Jikan fallback uses, and every AniList-only path must treat
/// only a positive id as an AniList id.

/// Inclusive bounds of the synthetic-id range. Both fit the signed
/// 32-bit `integer` columns Supabase uses for `media_id`.
const int syntheticWorkIdMax = -1000000001;
const int syntheticWorkIdMin = -2147483647;

/// Whether [id] is one of this app's synthetic backend-only ids,
/// rather than an AniList id (positive) or a Jikan MAL id (negative,
/// but greater than [syntheticWorkIdMax]).
bool isSyntheticWorkId(int? id) => id != null && id <= syntheticWorkIdMax;

/// Whether [id] may be sent to AniList / AniList-keyed services.
bool isAniListWorkId(int? id) => id != null && id > 0;

String _cleanWorkTitle(String title) {
  var t = title.trim();
  while (_formatTag.hasMatch(t)) {
    t = t.replaceAll(_formatTag, '').trim();
  }
  return t.replaceAll(_chapterSuffix, '').trim();
}

/// Stable synthetic id for a backend-only work, derived with FNV-1a
/// from the normalized title in its medium scope. Case, punctuation,
/// chapter-post suffixes and season spellings normalize away (the
/// same identity rules search dedupe uses), season 2 stays distinct
/// from season 1, and a movie stays distinct from its series. The
/// same title as anime and as manga gets different ids.
///
/// When the display title is Arabic and a Latin alternate is known,
/// the Latin form keys the id, so finding the work by its Arabic
/// name and later by its English name lands on the same library /
/// rating / comment thread.
int syntheticWorkId(
  String title, {
  required bool manga,
  List<String> altTitles = const [],
}) {
  final candidates = [
    _cleanWorkTitle(title),
    for (final alt in altTitles) _cleanWorkTitle(alt),
  ].where((t) => t.isNotEmpty).toList();
  final keyTitle = candidates.firstWhere(
    (t) => RegExp(r'[A-Za-z]').hasMatch(t),
    orElse: () => candidates.isEmpty ? title.trim() : candidates.first,
  );
  final movie =
      !manga &&
      RegExp(r'\(movie\)\s*$', caseSensitive: false).hasMatch(title.trim());
  final scope = manga ? 'manga' : (movie ? 'movie' : 'anime');
  var key = _titleKey(keyTitle);
  if (key.isEmpty) key = normTitle(keyTitle);
  if (key.isEmpty) key = keyTitle.toLowerCase();
  final identity = '$scope|$key';
  var hash = 0x811c9dc5;
  for (final unit in identity.codeUnits) {
    hash ^= unit & 0xff;
    hash = (hash * 0x01000193) & 0xffffffff;
    hash ^= (unit >> 8) & 0xff;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  const span = syntheticWorkIdMax - syntheticWorkIdMin + 1;
  return syntheticWorkIdMax - (hash % span);
}

/// [syntheticWorkId] in the manga scope backend search results use.
int backendMangaSyntheticId(
  String title, {
  List<String> altTitles = const [],
}) => syntheticWorkId(title, manga: true, altTitles: altTitles);

/// One backend `/manga/search` hit as a [Media], or null when the
/// hit carries no usable title. Provider names and provider ids are
/// never kept; identity is the synthetic title id above.
Media? backendMangaMedia(dynamic hit) {
  if (hit is! Map) return null;
  // A chapter-post row ("X - Chapter 62") is the work "X": display
  // and chapter-match by the clean title, never the chapter row.
  final title = _cleanWorkTitle('${hit['title'] ?? ''}');
  if (title.isEmpty) return null;
  final cover = '${hit['cover'] ?? ''}'.trim();
  final seenAlt = <String>{normTitle(title)};
  final altTitles = [
    for (final t in (hit['alt_titles'] as List? ?? const []))
      if ('$t'.trim().isNotEmpty && seenAlt.add(normTitle('$t'.trim())))
        '$t'.trim(),
  ];
  return Media(
    title,
    cover,
    id: backendMangaSyntheticId(title, altTitles: altTitles),
    manga: true,
    altTitles: altTitles,
    country: _backendCountry(hit),
    kind: _backendKind(hit),
  );
}

/// Comic kind the backend stated for a hit, normalized. Sources
/// state it as kind/type/format, a country, an original language, or
/// tags ('Long Strip' / 'Web Comic' = the manhwa/webtoon form TBATE
/// is, though its country is not KR). Unknown stays null — the UI
/// then falls back to the old manga default, never a guess.
String? _backendKind(Map hit) {
  String norm(Object? v) => '${v ?? ''}'.trim().toLowerCase();
  final stated = [hit['kind'], hit['type'], hit['format']].map(norm);
  for (final v in stated) {
    if (v.contains('manhwa') || v.contains('webtoon') || v.contains('long')) {
      return 'manhwa';
    }
    if (v.contains('manhua')) return 'manhua';
    if (v == 'manga') return 'manga';
  }
  final country = norm(hit['country'] ?? hit['country_of_origin']);
  final lang = norm(hit['original_language'] ?? hit['language']);
  if (country == 'kr' || lang == 'ko') return 'manhwa';
  if (country == 'cn' || country == 'tw' || lang == 'zh') return 'manhua';
  final tags = [for (final t in (hit['tags'] as List? ?? const [])) norm(t)];
  if (tags.any((t) => t.contains('long strip') || t.contains('web comic'))) {
    return 'manhwa';
  }
  if (country == 'jp' || lang == 'ja') return 'manga';
  return null;
}

String? _backendCountry(Map hit) {
  final c = '${hit['country'] ?? hit['country_of_origin'] ?? ''}'.trim();
  return c.isEmpty ? null : c.toUpperCase();
}

bool _hasArabic(String s) => RegExp(r'[\u0600-\u06ff]').hasMatch(s);

/// Type scope for dedupe: manga/manhwa, movie, or anime. The TBATE
/// anime seasons and the TBATE manhwa share the exact title and must
/// BOTH appear — an unscoped title key would dedupe one medium away
/// (the device bug: English search showed only the 2 anime seasons).
/// A movie is likewise a different work from the series of the same
/// name, whether AniList's format or a "(Movie)" title tag says so.
String _typeOf(Media m) {
  if (m.manga) return 'manga';
  if (m.format == 'MOVIE' ||
      RegExp(r'\(movie\)\s*$', caseSensitive: false).hasMatch(m.name)) {
    return 'movie';
  }
  return 'anime';
}

final _chapterSuffix = RegExp(
  r'[\s:.\-–—]*(chapter|chap|ch|episode|ep|الفصل|الحلقة)\s*\.?\s*\d+(\.\d+)?\s*$',
  caseSensitive: false,
);
final _formatTag = RegExp(
  r'[\s:.\-]*\((tv|movie|manga|manhwa|manhua|ova|ona|special)\)\s*$',
  caseSensitive: false,
);

/// Normalized title identity for dedupe: chapter/episode-post
/// suffixes and format tags are listing artefacts, not part of the
/// name ("I'm Dating a Dark Summoner - Chapter 62" is the manhwa,
/// not a 62nd work — the 62-results device bug, 2026-12-16), and
/// season spellings canonicalize ("X" == "X Season 1",
/// "X 2nd Season" == "X Season 2", season 2 stays distinct).
String _titleKey(String title) {
  var t = title.trim();
  while (_formatTag.hasMatch(t)) {
    t = t.replaceAll(_formatTag, '').trim();
  }
  t = t.replaceAll(_chapterSuffix, '').trim();
  final (base, season) = canonicalTitle(t);
  return base.isEmpty ? '' : '$base:s$season';
}

/// Identity keys for dedupe: AniList id when present, plus every
/// normalized title/alt-title (backend TBATE must collapse into
/// AniList's TBATE manhwa when both answer, whichever name each
/// used), scoped by type (see [_typeOf]).
Set<String> _keysOf(Media m) => {
  if (m.id != null) 'id:${m.id}',
  for (final t in [m.name, ...m.altTitles])
    if (_titleKey(t).isNotEmpty) 't:${_typeOf(m)}:${_titleKey(t)}',
};

List<Media> _fresh(Set<String> seen, List<Media> items) {
  final out = <Media>[];
  for (final m in items) {
    final keys = _keysOf(m);
    if (keys.any(seen.contains)) continue;
    seen.addAll(keys);
    out.add(m);
  }
  return out;
}

/// [items] with duplicate works removed by AniList id and by
/// normalized title + type, first (best-ranked / best-source) entry
/// kept. For search surfaces that show one source's list directly
/// (AniList search, genre browse) instead of the merged grid.
List<Media> dedupeSearchResults(List<Media> items) => _fresh(<String>{}, items);

/// [anilist] + backend-only [backend] works, deduped by id and
/// normalized title/alt-title.
///
/// Order: an Arabic query puts the backend first — AniList cannot
/// match an Arabic name, so its hits for one are noise, while the
/// backend's first hit is the expanded exact title (TBATE). A
/// backend hit whose title exactly equals a Latin query is also
/// promoted. Otherwise AniList order stands and backend-only works
/// append in backend rank order.
List<Media> mergeSearchResults(
  List<Media> anilist,
  List<Media> backend, {
  required String query,
}) {
  final seen = <String>{};
  List<Media> fresh(List<Media> items) => _fresh(seen, items);

  if (_hasArabic(query)) {
    // Backend order first, but a backend work AniList also carries
    // shows as its AniList entry (id/genres/score), in that slot.
    final twinByKey = <String, Media>{
      for (final m in anilist)
        for (final k in _keysOf(m)) k: m,
    };
    final promoted = [
      for (final m in backend)
        () {
          final twin = _keysOf(m)
              .map((k) => twinByKey[k])
              .whereType<Media>()
              .firstOrNull;
          // The backend's stated kind survives the twin swap: AniList
          // calls TBATE format MANGA / country US, the Arabic
          // catalogs (and Hamza) call the long-strip work manhwa.
          return twin == null ? m : twin.withKind(m.kind ?? twin.kind);
        }(),
    ];
    return [...fresh(promoted), ...fresh(anilist)];
  }
  final q = normTitle(query);
  // Promote only backend works AniList does not already carry: when
  // AniList has the manhwa, its entry (id, genres, score) is the one
  // kept and the backend twin dedupes into it, not vice versa.
  final anilistKeys = <String>{for (final m in anilist) ..._keysOf(m)};
  final exactBackend = [
    for (final m in backend)
      if ((normTitle(m.name) == q ||
              m.altTitles.any((t) => normTitle(t) == q)) &&
          !_keysOf(m).any(anilistKeys.contains))
        m,
  ];
  return [...fresh(exactBackend), ...fresh(anilist), ...fresh(backend)];
}

/// Append a later AniList page to already-shown results without
/// re-adding a work the backend already surfaced under the same
/// (normalized) title but a real AniList id.
List<Media> appendSearchPage(List<Media> shown, List<Media> page) {
  final seen = <String>{for (final m in shown) ..._keysOf(m)};
  return [...shown, ..._fresh(seen, page)];
}

/// Incremental dedupe for endless search paging: the identity-key
/// set is built once from the first page and only the new page is
/// keyed after that, instead of re-keying and re-copying every
/// shown result on each append (quadratic in the accumulated grid).
class SearchDedupe {
  final Set<String> _seen = {};

  /// Starts over from [shown] (first page / new query).
  void reset(Iterable<Media> shown) {
    _seen
      ..clear()
      ..addAll([for (final m in shown) ..._keysOf(m)]);
  }

  /// The works in [page] not already shown; records their keys.
  List<Media> fresh(List<Media> page) => _fresh(_seen, page);
}
