import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';
import 'models.dart';

/// Anime → manga/manhwa continuation ("continue the story in the manga").
///
/// The lookup runs app-side, in this order:
/// 1. AniList relations give the SOURCE manga / novel the anime adapts.
///    Original anime (no SOURCE relation) has no offer: nothing is faked.
/// 2. Mangainfo (free, no key) gives the checked chapter each season adapts
///    and the chapter + volume to read on from, matched by AniList id.
/// 3. When Mangainfo knows the series but not this season, a proportional
///    estimate is projected from a checked season of the same series.
///    It is always labelled an estimate, the user confirms or adjusts it in
///    a chapter picker, and the choice is remembered.
///
/// A chapter number is NEVER invented: it is shown only from a verified
/// source, as a clearly-labelled estimate the user confirms, or picked by
/// the user from the chapters that actually exist. Unknown means the manga
/// page + chapter picker, with no chapter claimed.
enum SourceKind { manga, manhwa, lightNovel }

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
    this.startChapter,
    this.volume,
    this.overtook = false,
    this.rememberedChapter,
    this.mangainfoUrl,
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
}

/// Finds the SOURCE manga / novel of an anime (AniList relations).
abstract class SourceMediaLookup {
  Future<SourceMedia?> sourceMedia(int animeId);
}

/// Finds Mangainfo's checked anime→manga breakpoints for a series title.
abstract class AnimeBreakpointLookup {
  Future<MangainfoAnime?> animeForTitle(String title);
}

/// Proportional estimate from a checked season of the same series: the
/// checked season's chapters-per-episode, projected over the finished
/// title's episode count and added after the checked season's last chapter.
/// Null when no season of the series has a checked range to project from,
/// or when the finished title's episode count is unknown.
int? estimateFromCheckedSeason(
  MangainfoAnime info, {
  required int finishedEpisodes,
}) {
  if (finishedEpisodes <= 0) return null;
  MangainfoSeason? checked;
  for (final s in info.seasons) {
    if (s.episodes != null &&
        s.episodes! > 0 &&
        s.chapterFrom != null &&
        s.chapterTo != null &&
        s.chapterTo! >= s.chapterFrom!) {
      checked = s;
    }
  }
  if (checked == null) return null;
  final adapted = checked.chapterTo! - checked.chapterFrom! + 1;
  final est =
      checked.chapterTo! +
      (adapted / checked.episodes! * finishedEpisodes).round();
  return est > checked.chapterTo! ? est : null;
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
  ]) : _store = store ?? continuationChoices;
  final SourceMediaLookup _sources;
  final AnimeBreakpointLookup _breakpoints;
  final ContinuationStore _store;

  Future<ContinuationOffer?> offerFor(Media anime) async {
    final id = anime.id;
    // AniList relations key on a positive AniList id only; a
    // synthetic/Jikan negative id has no continuation offer.
    if (id == null || id <= 0 || anime.manga) return null;
    final source = await _sources.sourceMedia(id);
    if (source == null) return null;

    MangainfoAnime? info;
    try {
      info = await _breakpoints.animeForTitle(source.title);
    } catch (_) {
      info = null;
    }
    final remembered = await _store.load(id);

    var confidence = ContinuationConfidence.unknown;
    String? start;
    int? volume;
    var overtook = false;
    String? url;

    final season = info?.seasonFor(id);
    if (season != null) {
      start = season.continueChapter;
      volume = season.continueVolume;
      confidence = ContinuationConfidence.verified;
      url = info!.pageUrl;
      if (source.chapters != null &&
          season.continueChapterNum != null &&
          season.continueChapterNum! > source.chapters!) {
        // The anime adapted past the published manga: offer from chapter 1.
        overtook = true;
        start = '1';
        volume = null;
      }
    } else if (info != null) {
      url = info.pageUrl;
      final est = estimateFromCheckedSeason(
        info,
        finishedEpisodes: anime.episodes ?? 0,
      );
      if (est != null) {
        if (source.chapters != null && est > source.chapters!) {
          overtook = true;
          start = '1';
        } else {
          start = '$est';
          confidence = ContinuationConfidence.estimate;
        }
      }
    }

    return ContinuationOffer(
      source: source,
      confidence: confidence,
      startChapter: start,
      volume: volume,
      overtook: overtook,
      rememberedChapter: remembered,
      mangainfoUrl: url,
    );
  }

  /// Remembers the chapter the user confirmed, so the card offers it next time.
  Future<void> rememberChoice(int animeId, String chapter) =>
      _store.save(animeId, chapter);
}
