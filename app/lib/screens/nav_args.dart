// Navigation arguments for the pushed work screens.
//
// Phase 2 plumbing: every screen that opens a work passes one of these, so
// Phase 3 (real data) has exactly one shape to consume per destination
// instead of each caller inventing its own. [id] is the AniList media id
// when the caller has one (season grid, real catalog); sample-data callers
// pass title only and the id stays null until their data is real.
import '../data/models.dart';

/// Opens the details screen for one work.
class DetailsArgs {
  const DetailsArgs({
    this.id,
    required this.title,
    this.manga = false,
    this.cover,
    this.altTitles = const [],
  });

  factory DetailsArgs.fromMedia(Media m) => DetailsArgs(
    id: m.id,
    title: m.name,
    manga: m.manga,
    cover: m.cover,
    altTitles: m.altTitles,
  );

  /// AniList media id. Null for a backend-only work (found in the
  /// Arabic manga catalog, not on AniList): details then resolves
  /// chapters/synopsis by title and invents no id.
  final int? id;

  /// Other names the work is listed under, when the caller knows
  /// them (backend search alt titles).
  final List<String> altTitles;

  /// English title (titles stay English in the Arabic UI).
  final String title;

  /// True for manga/manhwa: details opens its chapter list, and its unit
  /// rows open the reader instead of the player.
  final bool manga;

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
    this.altTitles = const [],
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

  /// Every other name AniList gives the work (romaji, native,
  /// synonyms), when the caller knows them (details screen). Arabic
  /// resolution searches and matches by all of them.
  final List<String> altTitles;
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
}

/// Opens the bug-report form. [screenContext] names where the report
/// was opened from; it is attached only with the user's consent.
class BugReportArgs {
  const BugReportArgs({this.screenContext});
  final String? screenContext;
}

typedef OpenDetails = void Function(DetailsArgs args);
typedef OpenPlayer = void Function(PlayerArgs args);
typedef OpenReader = void Function(ReaderArgs args);
