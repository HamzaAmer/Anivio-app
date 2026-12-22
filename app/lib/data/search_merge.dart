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
/// A backend-only work has NO AniList id and none is invented for
/// it: [Media.id] stays null, details/chapters resolve by title
/// (the backend chapter source is title-based), and library/rating
/// actions that key on an AniList id stay disabled for it.

/// One backend `/manga/search` hit as a [Media], or null when the
/// hit carries no usable title. Provider names are never kept.
Media? backendMangaMedia(dynamic hit) {
  if (hit is! Map) return null;
  // A chapter-post row ("X - Chapter 62") is the work "X": display
  // and chapter-match by the clean title, never the chapter row.
  var title = '${hit['title'] ?? ''}'.trim();
  while (_formatTag.hasMatch(title)) {
    title = title.replaceAll(_formatTag, '').trim();
  }
  title = title.replaceAll(_chapterSuffix, '').trim();
  if (title.isEmpty) return null;
  final cover = '${hit['cover'] ?? ''}'.trim();
  final seenAlt = <String>{normTitle(title)};
  return Media(
    title,
    cover,
    manga: true,
    altTitles: [
      for (final t in (hit['alt_titles'] as List? ?? const []))
        if ('$t'.trim().isNotEmpty && seenAlt.add(normTitle('$t'.trim())))
          '$t'.trim(),
    ],
  );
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
        _keysOf(m).map((k) => twinByKey[k]).whereType<Media>().firstOrNull ?? m,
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
