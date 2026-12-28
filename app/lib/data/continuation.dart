import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';
import 'models.dart';

/// Anime ⇄ manga/manhwa continuation, exactly as Hamza approved the
/// preview (2026-12-28): «أكمل من المانغا» and «شاهد من هنا», real
/// mapping only, and the button is HIDDEN when the mapping is not
/// certain — no estimate, no chapter picker, nothing invented.
///
/// The lookup runs app-side:
/// 1. AniList relations give the SOURCE manga / novel an anime adapts,
///    and the ADAPTATION anime a manga was adapted into.
/// 2. Mangainfo (free, no key) gives the checked chapter range each
///    season adapts and the chapter + volume to read on from, matched
///    by AniList id.
/// 3. Anime → manga is offered only for a season Mangainfo checked,
///    at its verified continue chapter. Manga → anime is offered only
///    at a verified breakpoint: the reader's last chapter is exactly
///    the season's last adapted chapter or its continue chapter, so
///    the season's last episode is an exact pair, never interpolated.
enum SourceKind { manga, manhwa, lightNovel }

/// Which way the offer crosses between anime and manga/manhwa.
enum ContinuationDirection { animeToManga, mangaToAnime }

/// The anime a manga/manhwa was adapted into (AniList ADAPTATION).
class AdaptationMedia {
  const AdaptationMedia({
    required this.id,
    required this.title,
    this.episodes,
    this.cover,
  });
  final int id;
  final String title;
  final int? episodes;
  final String? cover;
}

/// How sure the offered start chapter is.
enum ContinuationConfidence { verified, estimate, unknown }

/// The manga / novel an anime adapts (AniList SOURCE relation).
class SourceMedia {
  const SourceMedia({
    required this.id,
    required this.title,
    required this.kind,
    this.chapters,
  });
  final int id;
  final String title;
  final SourceKind kind;

  /// Total chapters AniList knows, when it knows them. Null means unknown.
  final int? chapters;
}

/// Where an anime season ends in the manga, per Mangainfo's checked ranges.
class MangainfoSeason {
  const MangainfoSeason({
    required this.label,
    required this.kind,
    required this.anilistIds,
    this.episodes,
    this.chapterFrom,
    this.chapterTo,
    this.continueChapter,
    this.continueVolume,
  });
  final String label;
  final String kind; // 'tv' or 'film'
  final List<int> anilistIds;
  final int? episodes;
  final int? chapterFrom;
  final int? chapterTo;

  /// Chapter to read on from, as the API reports it.
  final String? continueChapter;
  final int? continueVolume;

  int? get continueChapterNum => continueChapter == null
      ? null
      : double.tryParse(continueChapter!)?.toInt();

  static int? _asInt(dynamic v) => (v as num?)?.toInt();

  static String? _asChapter(dynamic v) {
    if (v == null) return null;
    final n = v as num;
    return n == n.truncateToDouble() ? '${n.toInt()}' : '$n';
  }

  factory MangainfoSeason.fromJson(Map<String, dynamic> j) {
    final chapters = j['chapters'] as Map? ?? {};
    final cont = j['continue_from'] as Map? ?? {};
    final volume = cont['volume'] as Map?;
    return MangainfoSeason(
      label: '${j['label'] ?? ''}',
      kind: '${j['kind'] ?? ''}',
      anilistIds: [
        for (final id in (j['anilist_ids'] as List? ?? [])) (id as num).toInt(),
      ],
      episodes: _asInt(j['episodes']),
      chapterFrom: _asInt(chapters['from']),
      chapterTo: _asInt(chapters['to']),
      continueChapter: _asChapter(cont['chapter']),
      continueVolume: _asInt(volume?['number']),
    );
  }
}

/// Mangainfo's /anime answer for one series: the checked seasons and where
/// to read on from. `pageUrl` is the Mangainfo page to credit.
class MangainfoAnime {
  const MangainfoAnime({
    required this.slug,
    required this.seasons,
    this.pageUrl,
  });
  final String slug;
  final List<MangainfoSeason> seasons;
  final String? pageUrl;

  /// The season whose AniList ids contain [anilistId], if Mangainfo checked it.
  MangainfoSeason? seasonFor(int anilistId) {
    for (final s in seasons) {
      if (s.anilistIds.contains(anilistId)) return s;
    }
    return null;
  }

  factory MangainfoAnime.fromJson(String slug, Map<String, dynamic> j) {
    final data = j['data'] as Map? ?? {};
    return MangainfoAnime(
      slug: slug,
      seasons: [
        for (final s in (data['seasons'] as List? ?? []))
          MangainfoSeason.fromJson(s as Map<String, dynamic>),
      ],
      pageUrl: (j['links'] as Map?)?['page'] as String?,
    );
  }
}

/// What the continuation card offers for one finished anime.
class ContinuationOffer {
  const ContinuationOffer({
    required this.source,
    required this.confidence,
    this.direction = ContinuationDirection.animeToManga,
    this.startChapter,
    this.volume,
    this.overtook = false,
    this.rememberedChapter,
    this.mangainfoUrl,
    this.fromEpisode,
    this.fromChapter,
    this.toEpisode,
    this.adaptation,
    this.seasonLabel,
    this.chapterFrom,
    this.chapterTo,
    this.seasonEpisodes,
  });
  final SourceMedia source;
  final ContinuationConfidence confidence;

  /// Chapter to start from. Null when unknown: the user picks from the
  /// chapters that exist instead.
  final String? startChapter;
  final int? volume;

  /// The anime adapted past the published manga.
  final bool overtook;

  /// Chapter the user previously confirmed for this anime, if any.
  final String? rememberedChapter;
  final String? mangainfoUrl;
  final ContinuationDirection direction;

  /// Verified mapping pair shown in the confirmation sheet:
  /// episode [fromEpisode] ends at chapter [chapterTo], reading
  /// continues at [startChapter]; reverse, chapter [fromChapter]
  /// pairs with episode [toEpisode] of [adaptation].
  final int? fromEpisode;
  final num? fromChapter;
  final int? toEpisode;
  final AdaptationMedia? adaptation;
  final String? seasonLabel;
  final int? chapterFrom;
  final int? chapterTo;
  final int? seasonEpisodes;
}

/// Finds the SOURCE manga / novel of an anime (AniList relations).
abstract class SourceMediaLookup {
  Future<SourceMedia?> sourceMedia(int animeId);
}

/// Finds the ADAPTATION anime of a manga/manhwa (AniList relations).
abstract class AdaptationLookup {
  Future<List<AdaptationMedia>> adaptations(int mangaId);
}

/// Finds Mangainfo's checked anime→manga breakpoints for a series title.
abstract class AnimeBreakpointLookup {
  Future<MangainfoAnime?> animeForTitle(String title);
}

/// Index of the chapter the reader should open for [requested] (a chapter
/// number string): the exact match, else the greatest chapter at or below
/// it, else the first chapter. It only picks from the chapters the source
/// actually lists; it never invents a chapter.
int resolveStartChapter(List<Chapter> chapters, String requested) {
  if (chapters.isEmpty) return 0;
  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].number == requested) return i;
  }
  final want = double.tryParse(requested);
  if (want == null) return 0;
  var best = -1;
  for (var i = 0; i < chapters.length; i++) {
    final n = double.tryParse(chapters[i].number);
    if (n != null && n <= want) best = i;
  }
  return best < 0 ? 0 : best;
}

/// The chapter the user confirmed for continuing an anime, stored on this
/// device (same pattern as [ReadingProgressStore]).
class ContinuationStore {
  ContinuationStore([SharedPreferences? prefs]) : _prefs = prefs;
  SharedPreferences? _prefs;
  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  String _k(int animeId) => AccountScope.key('continue_choice_$animeId');

  Future<void> save(int animeId, String chapter) async =>
      (await _p).setString(_k(animeId), chapter);

  Future<String?> load(int animeId) async => (await _p).getString(_k(animeId));

  Future<void> clear(int animeId) async => (await _p).remove(_k(animeId));
}

final continuationChoices = ContinuationStore();

/// Builds the continuation offer for a finished anime. Returns null when
/// there is no source to continue from (original anime, or AniList knows
/// no SOURCE relation): the offer is hidden, nothing is faked.
/// Mangainfo failures (offline, unknown series) degrade to `unknown`, never
/// to a hidden card or an invented chapter.
class ContinuationService {
  ContinuationService(
    this._sources,
    this._breakpoints, [
    ContinuationStore? store,
    this._adaptations,
  ]) : _store = store ?? continuationChoices;
  final SourceMediaLookup _sources;
  final AnimeBreakpointLookup _breakpoints;
  final ContinuationStore _store;
  final AdaptationLookup? _adaptations;

  /// Anime → manga/manhwa. Null (button hidden) unless Mangainfo
  /// checked THIS season by AniList id and gives a continue chapter
  /// that exists in the published source. Estimates and unknown
  /// mappings are never offered (approved preview rule).
  Future<ContinuationOffer?> offerFor(Media anime) async {
    final id = anime.id;
    if (id == null || id <= 0 || anime.manga) return null;
    final source = await _sources.sourceMedia(id);
    if (source == null) return null;
    MangainfoAnime? info;
    try {
      info = await _breakpoints.animeForTitle(source.title);
    } catch (_) {
      return null;
    }
    final season = info?.seasonFor(id);
    if (season == null || season.continueChapter == null) return null;
    final cont = season.continueChapterNum;
    if (cont == null || cont <= 0) return null;
    if (source.chapters != null && cont > source.chapters!) {
      // Anime adapted past the published manga: nothing to continue
      // into yet, so no button — never a fabricated chapter.
      return null;
    }
    return ContinuationOffer(
      source: source,
      confidence: ContinuationConfidence.verified,
      startChapter: season.continueChapter,
      volume: season.continueVolume,
      rememberedChapter: await _store.load(id),
      mangainfoUrl: info!.pageUrl,
      fromEpisode: season.episodes,
      seasonLabel: season.label,
      chapterFrom: season.chapterFrom,
      chapterTo: season.chapterTo,
      seasonEpisodes: season.episodes,
    );
  }

  /// Manga/manhwa → anime («شاهد من هنا»). Null (button hidden)
  /// unless [lastReadChapter] sits exactly on a verified breakpoint
  /// of a checked season whose AniList id is a real ADAPTATION of
  /// this manga: the season's last adapted chapter, or its continue
  /// chapter. The paired episode is that season's last episode —
  /// an exact pair, never interpolated inside a season.
  Future<ContinuationOffer?> offerForManga(
    Media manga, {
    required num lastReadChapter,
  }) async {
    final id = manga.id;
    final adaptations = _adaptations;
    if (id == null || id <= 0 || !manga.manga || adaptations == null) {
      return null;
    }
    final kind = manga.medium == 'manhwa'
        ? SourceKind.manhwa
        : SourceKind.manga;
    MangainfoAnime? info;
    List<AdaptationMedia> anime;
    try {
      info = await _breakpoints.animeForTitle(manga.name);
      if (info == null) return null;
      anime = await adaptations.adaptations(id);
    } catch (_) {
      return null;
    }
    for (final season in info.seasons) {
      final eps = season.episodes;
      if (eps == null || eps <= 0) continue;
      final atEnd =
          season.chapterTo != null && lastReadChapter == season.chapterTo;
      final atContinue =
          season.continueChapterNum != null &&
          lastReadChapter == season.continueChapterNum;
      if (!atEnd && !atContinue) continue;
      AdaptationMedia? match;
      for (final a in anime) {
        if (season.anilistIds.contains(a.id)) match = a;
      }
      if (match == null) continue;
      return ContinuationOffer(
        source: SourceMedia(
          id: id,
          title: manga.name,
          kind: kind,
          chapters: manga.chapters,
        ),
        confidence: ContinuationConfidence.verified,
        direction: ContinuationDirection.mangaToAnime,
        startChapter: season.continueChapter,
        volume: season.continueVolume,
        mangainfoUrl: info.pageUrl,
        fromChapter: lastReadChapter,
        toEpisode: eps,
        adaptation: match,
        seasonLabel: season.label,
        chapterFrom: season.chapterFrom,
        chapterTo: season.chapterTo,
        seasonEpisodes: eps,
      );
    }
    return null;
  }

  /// Remembers the chapter the user confirmed, so the card offers it next time.
  Future<void> rememberChoice(int animeId, String chapter) =>
      _store.save(animeId, chapter);
}
