// Navigation arguments for the pushed work screens.
//
// Phase 2 plumbing: every screen that opens a work passes one of these, so
// Phase 3 (real data) has exactly one shape to consume per destination
// instead of each caller inventing its own. [id] is the AniList media id
// when the caller has one (season grid, real catalog); sample-data callers
// pass title only and the id stays null until their data is real.
import '../data/models.dart';
import '../data/title_match.dart' show TitleHit;

/// Opens the details screen for one work.
class DetailsArgs {
  const DetailsArgs({
    this.id,
    required this.title,
    this.manga = false,
    this.cover,
    this.altTitles = const [],
    this.country,
    this.kind,
  });

  factory DetailsArgs.fromMedia(Media m) => DetailsArgs(
    id: m.id,
    title: m.name,
    manga: m.manga,
    cover: m.cover,
    altTitles: m.altTitles,
    country: m.country,
    kind: m.kind,
  );

  /// Positive AniList id, a negative Jikan MAL id, or a synthetic
  /// negative backend-only id (see search_merge.dart). Null means
  /// title-only: details opens immediately by title under a
  /// synthetic id and resolves AniList in the background.
  final int? id;

  /// Other names the work is listed under, when the caller knows
  /// them (backend search alt titles).
  final List<String> altTitles;

  /// English title (titles stay English in the Arabic UI).
  final String title;

  /// True for manga/manhwa: details opens its chapter list, and its unit
  /// rows open the reader instead of the player.
  final bool manga;

  /// Country of origin when known ('KR' = manhwa).
  final String? country;

  /// Source-stated comic kind ('manga' | 'manhwa' | 'manhua').
  final String? kind;

  /// Cover URL or asset path, when the caller already has one.
  final String? cover;
}

/// Opens the player on one episode of one anime.
class PlayerArgs {
  const PlayerArgs({
    this.mediaId,
    required this.title,
    this.episode = 1,
    this.cover,
    this.localFile,
    this.localQuality,
    this.localSubtitlePath,
    this.localAudioPath,
    this.localHardsub = false,
    this.altTitles = const [],
    this.roomCode,
    this.resolvedHits = const [],
    this.resolvedEpisodes = const [],
  });

  /// AniList media id, null for sample-data callers.
  final int? mediaId;
  final String title;
  final int episode;

  /// Cover URL or asset path, when the caller has one (download poster).
  final String? cover;

  /// Downloaded episode file on this device. When set, the player plays
  /// it from disk instead of resolving a stream (offline playback); the
  /// episode list and comments still resolve when the network allows.
  final String? localFile;

  /// Quality tier the downloaded file actually is ('720p', …).
  final String? localQuality;

  /// Saved Arabic SRT beside a downloaded softsub episode.
  final String? localSubtitlePath;

  /// Separate audio file of a downloaded HLS episode.
  final String? localAudioPath;

  /// Arabic subtitles are burned into the downloaded file. False
  /// with no [localSubtitlePath] means the download has no Arabic
  /// track to show — never claim otherwise.
  final bool localHardsub;

  /// Every other name AniList gives the work (romaji, native,
  /// synonyms), when the caller knows them (details screen). Arabic
  /// resolution searches and matches by all of them.
  final List<String> altTitles;

  /// Watch-room code to join on open: the player joins the room,
  /// starts the host's episode and syncs to the host position.
  final String? roomCode;

  /// Exact backend matches the details screen already resolved for
  /// this work (Arabic first, then raw), when it has them. The
  /// player skips its own title search with these; empty means
  /// resolve from scratch (home/library/room entry points).
  final List<TitleHit> resolvedHits;

  /// Episode numbers from the details listing those hits served,
  /// when the tapped episode is among them. The player builds its
  /// episode list from these instead of re-fetching the listing;
  /// empty means fetch it.
  final List<int> resolvedEpisodes;
}

/// Opens the reader on one chapter of one manga/manhwa.
class ReaderArgs {
  const ReaderArgs({
    this.mediaId,
    required this.title,
    this.chapter = 1,
    this.chapterId,
    this.cover,
    this.localDir,
    this.resolvedChapters = const [],
    this.altTitles = const [],
    this.country,
    this.format,
  });

  /// AniList media id, null for sample-data callers.
  final int? mediaId;
  final String title;

  /// Chapter number as shown to the user (may be fractional, e.g. 10.5).
  final num chapter;

  /// Backend chapter id when the caller resolved one; the reader fetches
  /// pages by it. Null means "resolve by title + chapter".
  final String? chapterId;

  /// Cover URL or asset path, when the caller has one (download poster).
  final String? cover;

  /// Downloaded chapter directory on this device (page images inside).
  /// When set, the reader reads pages from disk instead of the backend.
  final String? localDir;

  /// The chapter list the caller (details) already resolved for this
  /// work. When it contains the tapped chapter, the reader opens its
  /// pages directly — no title search, no list re-fetch. Empty means
  /// "resolve by title" (home/library/downloads entry points).
  final List<Chapter> resolvedChapters;

  /// Other names the work is listed under (AniList variants), so
  /// chapter resolution can try them when the display title misses.
  final List<String> altTitles;

  /// Country of origin when known ('KR' manhwa = long strip,
  /// 'JP' manga = paged RTL): drives the reader's per-title auto
  /// mode. Null when the caller does not know; page shape decides.
  final String? country;

  /// AniList format when known ('MANGA', 'NOVEL', …).
  final String? format;
}

/// Opens the bug-report form. [screenContext] names where the report
/// was opened from; it is attached only with the user's consent.
class BugReportArgs {
  const BugReportArgs({this.screenContext});
  final String? screenContext;
}

/// Opens the full, endless category page for one home section (the
/// section's «المزيد»). Carries exactly the catalog query the home
/// row itself uses — [sort]/[type]/[country]/[format]/[genre] are
/// AniList values passed to `BrowseSource.browse` page after page —
/// so the category is the same list, continued, never a search.
/// [aired] is the أحدث الحلقات section instead: released episodes,
/// newest first, through `BrowseSource.aired`.
class HomeCategoryArgs {
  const HomeCategoryArgs({
    required this.title,
    required this.icon,
    this.subtitle,
    this.sort = 'POPULARITY_DESC',
    this.type = 'ANIME',
    this.country,
    this.format,
    this.genre,
    this.aired = false,
  });

  /// The section's own heading, exactly as home shows it
  /// ('رائج الآن', 'الأعلى تقييمًا', …).
  final String title;

  /// The section head's icon name (see anivio_icons.dart).
  final String icon;

  /// Which home chip the section came from ('مانغا', 'مانهوا',
  /// 'أفلام', 'أنمي'), so two sections sharing a title stay distinct.
  final String? subtitle;

  /// AniList MediaSort ('TRENDING_DESC', 'SCORE_DESC', …).
  final String sort;

  /// AniList MediaType ('ANIME' or 'MANGA'; manhwa is MANGA + KR).
  final String type;

  /// Country of origin filter ('KR' for manhwa), or null.
  final String? country;

  /// AniList MediaFormat filter ('MOVIE' for the movies chip), or null.
  final String? format;

  /// AniList genre name filter, or null.
  final String? genre;

  /// True for أحدث الحلقات: episode cards that open the player,
  /// paged through the airing schedule instead of the catalog.
  final bool aired;
}

typedef OpenDetails = void Function(DetailsArgs args);
typedef OpenPlayer = void Function(PlayerArgs args);
typedef OpenReader = void Function(ReaderArgs args);
typedef OpenCategory = void Function(HomeCategoryArgs args);
