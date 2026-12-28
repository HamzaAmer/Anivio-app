// Details, rebuilt from the design reference and wired to real data
// (Phase 3): AniList rich detail (synopsis, genres, facts, statistics,
// characters/cast, similar works), Arabic episode/chapter lists from
// the own backend (honest unavailable state when there is no Arabic
// source — never an English fallback), rating/status persisted to the
// library (and Supabase when signed in), and episode/chapter comments.
//
// Reference: docs/anivio-full-redesign-preview.html, <section
// data-screen="details">. Layout, tokens and materials are the
// reference's; only the data changed. The rating/status/comments
// sheets use the design system's sheet radius (28).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField, TextInputAction;

import '../data/app_state.dart';
import '../data/arabic_source.dart';
import '../data/chapter_bookmarks.dart';
import '../data/content_classification.dart';
import '../data/chapter_selection.dart';
import '../data/downloads/real_download_engine.dart';
import '../data/history_store.dart';
import '../data/my_list.dart';
import '../data/repositories/admin_repository.dart'
    show moderationErrorAr;
import '../data/repositories/comments_repository.dart';
import '../data/search_merge.dart' show isAniListWorkId, syntheticWorkId;
import '../data/downloads/download_engine.dart' show DownloadKind;
import '../data/sources/arabic_first_stream_source.dart';
import '../data/subtitle_addons/subtitle_file.dart' show containsArabic;
import '../data/typed_models.dart' show Episode;
import 'player_reference.dart' show playerDownloadVariant;
import '../data/sources/anilist_source.dart' show BrowseSource;
import '../data/supabase/sync_repository.dart' show LibraryRow;
import '../data/title_match.dart' show canonicalTitle, sameTitle;
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_material.dart';
import '../design/anivio_tokens.dart';
import '../glass/glass_segmented.dart' show GlassChip, GlassSegmented;
import '../glass/native_glass.dart'
    show
        GlassCircleButton,
        GlassPillButton,
        NativeGlassBackground,
        NativeGlassButton,
        nativeGlassActive,
        nativeViewsHoldBriefly;
import '../design/anivio_text_direction.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../design/sakura_loading.dart';
import '../design/sakura_refresh.dart';
import 'admin_actions.dart' show AdminShieldButton, showAdminSheet;
import 'chapter_multi_select.dart';
import 'continue_manga_card.dart';
import '../player/trailer_player.dart';
import '../data/rewards.dart' show RewardsRepository;
import 'nav_args.dart';
import 'real_data_widgets.dart';
import 'rewards_widgets.dart' show CosmeticsBuilder, TitleBadge;

/// One slice of the user-list donut (AniList status distribution).
class _Slice {
  const _Slice(this.colour, this.label, this.count);
  final Color colour;
  final String label;
  final int count;
}

enum _Sheet { none, rating, status, comments }

enum _Units { loading, ready, unavailable, error }

class ReferenceDetailsScreen extends StatefulWidget {
  const ReferenceDetailsScreen({
    super.key,
    this.args,
    this.onBack,
    this.onOpenPlayer,
    this.onOpenReader,
    this.onOpenDetails,
    this.onOpenLogin,
    this.source,
    this.arabic,
    this.comments,
  });

  /// The work this screen is about. Without an AniList id the title is
  /// resolved by exact search match; no match is an honest error state.
  final DetailsArgs? args;

  /// The hero's back button.
  final VoidCallback? onBack;

  /// Episode row tap (anime) opens the player on that episode.
  final OpenPlayer? onOpenPlayer;

  /// Unit row tap (manga/manhwa) opens the reader on that chapter.
  final OpenReader? onOpenReader;

  /// Similar-work tap opens that work's details.
  final OpenDetails? onOpenDetails;

  /// Comments need an account; the sheet's prompt reports through here.
  final VoidCallback? onOpenLogin;

  /// AniList detail/search. Null uses the shared source; tests fake it.
  final BrowseSource? source;

  /// Arabic episode/chapter lists. Null uses the backend source.
  final ArabicSource? arabic;

  /// Episode/chapter comments. Null uses the Supabase repository.
  final CommentsSource? comments;

  @override
  State<ReferenceDetailsScreen> createState() => _ReferenceDetailsScreenState();
}

class _ReferenceDetailsScreenState extends State<ReferenceDetailsScreen> {
  /// Approved no-cards preview hairline: white .09 on dark,
  /// ink .10 on light — rows sit directly on the background.
  Color get _hairline =>
      anivioLightMode ? const Color(0x1A171216) : const Color(0x17FFFFFF);

  int _tab = 0;
  final Set<int> _visitedTabs = {0};
  bool _synOpen = false;
  bool _newestFirst = false;
  int _epFilter = 0; // 0 all, 1 seen, 2 unseen
  bool _mainExpanded = false;
  bool _supportExpanded = false;
  bool _staffExpanded = false;

  BrowseSource get _source => widget.source ?? anilistSource;
  ArabicSource get _arabic => widget.arabic ?? arabicSource;
  CommentsSource get _comments => widget.comments ?? commentsRepo;

  bool get _manga => widget.args?.manga ?? false;
  String get _title => _detail?.title ?? widget.args?.title ?? '';

  RichDetail? _detail;
  int? _mediaId;

  /// Generation of the current details load; a background AniList
  /// upgrade from an older load must never replace a newer page.
  int _loadGen = 0;

  /// True once the user creates data keyed by a negative
  /// (synthetic/Jikan) id on this page — comment posted, seen
  /// toggled — that local stores cannot all report back. A
  /// background AniList upgrade must not orphan it.
  bool _negativeKeyTouched = false;
  bool _loading = true;
  bool _failed = false;
  bool _offline = false;
  bool _notFound = false;

  _Units _unitsState = _Units.loading;
  Future<List<Chapter>>? _chaptersPrefetch;
  Future<EpisodeListing?>? _listingPrefetch;

  /// Generation of the current units load; an incomplete-list
  /// retry from an older load must not overwrite a newer one.
  int _unitsGen = 0;
  Timer? _incompleteRetry;
  String? _synopsisAr;
  List<int> _episodes = const [];

  /// Null until the listing answers: rows must not claim Arabic
  /// subtitles before that is actually known.
  bool? _episodesArabic;

  /// Last resolved episode listing, with the exact backend
  /// matches behind it. Handed to the player on episode tap so
  /// it does not repeat the search + listing this screen paid.
  EpisodeListing? _listing;
  List<Chapter> _chapters = const [];

  /// Real Arabic episode/chapter titles by unit number (backend,
  /// cached). Missing number = honest «الحلقة N» / «الفصل N».
  Map<String, String> _unitTitles = const {};
  bool _titlesFetched = false;

  void _fetchUnitTitles(RichDetail detail) {
    if (_titlesFetched) return;
    final id = _mediaId;
    if (id == null || id <= 0 || !backendClient.isConfigured) return;
    _titlesFetched = true;
    backendClient
        .unitTitles(chapters: _manga, anilistId: id, title: detail.title)
        .then((titles) {
          if (mounted && titles.isNotEmpty) {
            setState(() => _unitTitles = titles);
          }
        })
        .ignore();
  }

  /// Unit number that appeared on the last sakura pull-to-refresh;
  /// its row wears the «جديد» badge from the approved preview.
  String? _freshUnit;

  _Sheet _sheet = _Sheet.none;

  /// Chapter multi-select (PR3): long-press a chapter row (or the
  /// «تحديد» entry) to pick many chapters for bulk mark/download/
  /// bookmark/delete. Manga only; episodes keep their exact rows.
  final ChapterSelection _chapterSelection = ChapterSelection();
  final BulkChapterDownloader _bulkDownloader = BulkChapterDownloader();

  /// Episode multi-select (anime twin): same bar, same rules.
  final EpisodeSelection _episodeSelection = EpisodeSelection();
  final BulkEpisodeDownloader _bulkEpisodeDownloader = BulkEpisodeDownloader();

  bool get _selectionActive =>
      _manga ? _chapterSelection.active : _episodeSelection.active;

  /// Multi-select sheet: '' | 'range' | 'queue' | 'deleteDownloads'.
  String _selectSheet = '';

  /// Toast above the selection bar; [undo] non-null shows «تراجع».
  ({String message, Future<void> Function()? undo})? _selectToast;
  Timer? _selectToastTimer;

  /// Destructive-action confirmation (heart remove, comment
  /// delete): title/body/label + the action, shown as its own
  /// sheet above everything. Nothing destructive runs on one tap.
  ({String title, String body, String label, Future<void> Function() run})?
  _confirm;
  String _commentUnit = '1';
  List<EpisodeComment>? _commentList;
  bool _commentsFailed = false;

  /// Post/delete failure: shown inline, never hides the list.
  String? _commentActionError;
  int _commentGen = 0;
  int _commentPage = 0;
  bool _commentsMoreBusy = false;
  bool _commentsMoreFailed = false;
  bool _commentsEnded = false;
  static const int _commentsPer = 20;
  final TextEditingController _commentDraft = TextEditingController();
  bool _posting = false;

  List<String> get _tabs => [
    'التفاصيل',
    _manga ? 'الفصول' : 'الحلقات',
    'الإحصائيات',
    'الشخصيات والطاقم',
  ];

  @override
  void initState() {
    super.initState();
    myList.addListener(_rebuild);
    historyStore.addListener(_rebuild);
    lastEpisode.addListener(_rebuild);
    chapterBookmarks.addListener(_rebuild);
    downloadEngine.addListener(_downloadsChanged);
    _load();
  }

  @override
  void dispose() {
    _incompleteRetry?.cancel();
    myList.removeListener(_rebuild);
    historyStore.removeListener(_rebuild);
    lastEpisode.removeListener(_rebuild);
    chapterBookmarks.removeListener(_rebuild);
    downloadEngine.removeListener(_downloadsChanged);
    _selectToastTimer?.cancel();
    _bulkDownloader.dispose();
    _commentDraft.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Object? _dlSignature;

  /// Download state transitions (queued → downloading → done) update
  /// chapter rows/bar counts; progress ticks do not rebuild the page
  /// (the queue sheet listens to the engine itself for percentages).
  void _downloadsChanged() {
    if (!mounted || !_manga) return;
    final signature = (
      downloadEngine.completed.length,
      downloadEngine.active.length,
      downloadEngine.queued.length,
    );
    if (signature == _dlSignature) return;
    _dlSignature = signature;
    setState(() {});
  }

  RichDetail _titleDetail(String title) => RichDetail(
    title: title,
    cover: widget.args?.cover,
    synonyms: widget.args?.altTitles ?? const [],
    titleVariants: [title, ...?widget.args?.altTitles],
    country: widget.args?.country,
    kind: widget.args?.kind,
  );

  /// Whether anything on this device is already keyed by [id]:
  /// a library entry (the library-tap case), a rating, or seen
  /// units. Upgrading such a work to its AniList id would orphan
  /// that data under the negative key, so it stays title-based.
  bool _hasLocalDataFor(int id) =>
      myList.of(id) != null ||
      historyStore.ratingOf(id) != null ||
      historyStore.readOf(id).isNotEmpty ||
      historyStore.watchedOf(id).isNotEmpty;

  void _markNegativeKeyTouched() {
    final id = _mediaId;
    if (id != null && id < 0) _negativeKeyTouched = true;
  }

  /// Exact AniList twin of this title-based work, or null. Exact
  /// normalized / season-equivalent title only — a fuzzy hit could
  /// upgrade this page into a different work. Medium must match, a
  /// movie never upgrades into its series (or the reverse when the
  /// title says movie/season), and a known country mismatch (a JP
  /// manga vs the KR manhwa of the same name) is not a twin.
  int? _exactAniListId(
    List<Media> found,
    String title, {
    bool crossMedium = false,
  }) {
    final candidates = [title, ...?widget.args?.altTitles];
    final titleMovie = RegExp(
      r'\(movie\)\s*$',
      caseSensitive: false,
    ).hasMatch(title.trim());
    final titleSeason = canonicalTitle(title).$2;
    for (final m in found) {
      if (!isAniListWorkId(m.id)) continue;
      // Same-medium twin by default. Cross-medium (the adaptation)
      // is a separate, metadata-only fallback: some works have no
      // same-medium AniList entry at all — TBATE's comic is an
      // English-language original AniList excludes by policy, only
      // its anime exists — so the medium filter alone left its
      // statistics/characters/similar permanently empty on device.
      if (crossMedium ? m.manga == _manga : m.manga != _manga) continue;
      final movie = m.format == 'MOVIE';
      if (titleMovie != movie && (titleMovie || titleSeason > 1)) continue;
      if (crossMedium && movie && !titleMovie) continue;
      final country = widget.args?.country;
      if (!crossMedium &&
          country != null &&
          m.country != null &&
          country != m.country) {
        continue;
      }
      final names = [m.name, ...m.altTitles];
      if (candidates.any((c) => names.any((n) => sameTitle(c, n)))) {
        return m.id;
      }
    }
    return null;
  }

  /// Background AniList resolve for a title-based page that is
  /// already open and usable. An exact twin's rich detail
  /// (similar/related/trailer/stats/characters/classification)
  /// always lands: the page upgrades to the real id only when no
  /// library/rating/seen/comment data was created under the
  /// negative key meanwhile; with local data (TBATE saved + rated
  /// 10 on device) the twin's metadata merges into the synthetic
  /// page instead, so statistics/characters are real while the
  /// library key never moves. Any failure keeps the title-based
  /// page — never an error panel over a work already being read.
  Future<void> _resolveAniListUpgrade(
    int negativeId,
    String title,
    int gen,
  ) async {
    bool current() => mounted && gen == _loadGen && _mediaId == negativeId;
    bool untouched() => !_negativeKeyTouched && !_hasLocalDataFor(negativeId);
    try {
      // AniList cannot match an Arabic name; search the Latin form
      // when the caller knows one.
      final query = [
        title,
        ...?widget.args?.altTitles,
      ].firstWhere((t) => RegExp(r'[A-Za-z]').hasMatch(t), orElse: () => title);
      final found = await _source.search(query);
      if (!current()) return;
      var realId = _exactAniListId(found, title);
      // No same-medium entry: fall back to the exact-title
      // adaptation in the other medium for metadata only. It
      // never upgrades this page's id or medium.
      final crossMedium = realId == null;
      realId ??= _exactAniListId(found, title, crossMedium: true);
      if (realId == null) return;
      final twin = await _source.richDetail(realId);
      if (!current()) return;
      // Cross-medium adaptation: keep only work-level metadata
      // (statistics, characters, similar/related, genres, tags).
      // Its format/episodes/season/studios/staff/trailer describe
      // the adaptation, not this work, and must not land here.
      final twinMeta = crossMedium
          ? RichDetail(
              title: twin.title,
              altTitle: twin.altTitle,
              synonyms: twin.synonyms,
              englishTitle: twin.englishTitle,
              titleVariants: twin.titleVariants,
              synopsis: twin.synopsis,
              genres: twin.genres,
              kind: widget.args?.kind,
              averageScore: twin.averageScore,
              meanScore: twin.meanScore,
              popularity: twin.popularity,
              favourites: twin.favourites,
              isAdult: twin.isAdult,
              characters: twin.characters,
              similar: twin.similar,
              tags: twin.tags,
              related: twin.related,
              scoreDistribution: twin.scoreDistribution,
              statusDistribution: twin.statusDistribution,
            )
          : twin;
      // The caller/backend kind (long-strip manhwa) outranks the
      // twin's format/country classification (TBATE: MANGA/US).
      final detail = twinMeta.kind == null && widget.args?.kind != null
          ? RichDetail(
              id: twinMeta.id,
              title: twinMeta.title,
              altTitle: twinMeta.altTitle,
              synonyms: twinMeta.synonyms,
              englishTitle: twinMeta.englishTitle,
              titleVariants: twinMeta.titleVariants,
              synopsis: twinMeta.synopsis,
              genres: twinMeta.genres,
              episodes: twinMeta.episodes,
              nextAiringEpisode: twinMeta.nextAiringEpisode,
              chapters: twinMeta.chapters,
              volumes: twinMeta.volumes,
              duration: twinMeta.duration,
              format: twinMeta.format,
              country: twinMeta.country,
              kind: widget.args!.kind,
              status: twinMeta.status,
              source: twinMeta.source,
              season: twinMeta.season,
              seasonYear: twinMeta.seasonYear,
              startDate: twinMeta.startDate,
              endDate: twinMeta.endDate,
              averageScore: twinMeta.averageScore,
              meanScore: twinMeta.meanScore,
              popularity: twinMeta.popularity,
              favourites: twinMeta.favourites,
              isAdult: twinMeta.isAdult,
              cover: twinMeta.cover,
              banner: twinMeta.banner,
              studios: twinMeta.studios,
              characters: twinMeta.characters,
              staff: twinMeta.staff,
              similar: twinMeta.similar,
              tags: twinMeta.tags,
              related: twinMeta.related,
              trailerId: twinMeta.trailerId,
              trailerSite: twinMeta.trailerSite,
              trailerThumbnail: twinMeta.trailerThumbnail,
              scoreDistribution: twinMeta.scoreDistribution,
              statusDistribution: twinMeta.statusDistribution,
            )
          : twinMeta;
      if (!crossMedium && untouched()) {
        setState(() {
          _mediaId = realId;
          _detail = detail;
          _loading = false;
          _failed = false;
          _notFound = false;
        });
      } else {
        // Local data under the synthetic key: keep the key (and the
        // opened title/cover), merge the twin's real metadata in.
        setState(() {
          _detail = (_detail ?? _titleDetail(title)).withMetadataFrom(detail);
          _loading = false;
          _failed = false;
          _notFound = false;
        });
      }
      _backfillEntry(_detail!);
      // Units already resolved by title stay; an unavailable/error
      // list retries with AniList's full title variants.
      if (_unitsState != _Units.ready) unawaited(_loadUnits(detail));
      if (_synopsisAr == null) unawaited(_loadSynopsisAr(detail));
    } catch (_) {
      // Title-based page stands; reopening retries the upgrade.
    }
  }

  /// Opens a work by title right now: synthetic/negative id keying
  /// library/rating/comments/seen, chapters/episodes and the Arabic
  /// synopsis loading in parallel, AniList resolving behind it.
  void _openTitleBased(int id, String title, int gen) {
    final detail = _titleDetail(title);
    _mediaId = id;
    _detail = detail;
    _loading = false;
    _failed = false;
    _notFound = false;
    if (mounted) setState(() {});
    unawaited(_loadUnits(detail));
    unawaited(_loadSynopsisAr(detail));
    // Always resolve the exact twin's metadata in the background:
    // a fresh work upgrades to the real id, a saved/rated work
    // keeps its synthetic key and merges stats/characters in.
    unawaited(_resolveAniListUpgrade(id, title, gen));
  }

  Future<void> _load() async {
    final gen = ++_loadGen;
    _negativeKeyTouched = false;
    _chaptersPrefetch = null;
    _listingPrefetch = null;
    setState(() {
      _loading = true;
      _failed = false;
      _notFound = false;
      _unitsState = _Units.loading;
      _synopsisAr = null;
      _synopsisFailed = false;
    });
    final title = widget.args?.title.trim() ?? '';
    final argId = widget.args?.id;
    try {
      if (argId != null && argId < 0) {
        // Synthetic backend-only id (search/library) or a Jikan MAL
        // id: never sent to AniList. Open by title immediately.
        if (title.isEmpty) {
          if (mounted) {
            setState(() {
              _loading = false;
              _notFound = true;
            });
          }
          return;
        }
        _openTitleBased(argId, title, gen);
        return;
      }
      if (argId == null || argId == 0) {
        if (title.isEmpty) {
          if (mounted) {
            setState(() {
              _loading = false;
              _notFound = true;
            });
          }
          return;
        }
        if (_manga) {
          // Backend-catalog manga: open immediately under its
          // synthetic id instead of serially AniList-searching the
          // exact title first (the TBATE long wait + dead buttons).
          _openTitleBased(
            syntheticWorkId(
              title,
              manga: true,
              altTitles: widget.args?.altTitles ?? const [],
            ),
            title,
            gen,
          );
          return;
        }
        // Title-only anime has no proven catalog entry, so AniList
        // exact resolve still decides found vs not-found — but the
        // episode listing and Arabic synopsis prefetch in parallel
        // with that search instead of after it.
        final detail0 = _titleDetail(title);
        unawaited(_loadSynopsisAr(detail0));
        _listingPrefetch = _arabic.episodeListing(
          title,
          altTitles: widget.args?.altTitles ?? const [],
        );
        _listingPrefetch!.ignore();
        final found = await _source.search(title);
        if (!mounted || gen != _loadGen) return;
        final id = _exactAniListId(found, title);
        if (id == null) {
          setState(() {
            _loading = false;
            _notFound = true;
          });
          return;
        }
        await _loadRichDetail(id, title, gen, prefetched: true);
        return;
      }
      await _loadRichDetail(argId, title, gen);
    } catch (e) {
      if (!mounted || gen != _loadGen) return;
      setState(() {
        _loading = false;
        _failed = true;
        _offline = rdIsOffline(e);
      });
    }
  }

  /// AniList rich detail for a positive [id], with the Arabic
  /// synopsis and unit listing prefetched by title in parallel.
  Future<void> _loadRichDetail(
    int id,
    String title,
    int gen, {
    bool prefetched = false,
  }) async {
    assert(isAniListWorkId(id));
    _mediaId = id;
    if (title.isNotEmpty && !prefetched) {
      unawaited(_loadSynopsisAr(_titleDetail(title)));
      // Prefetch chapters/episodes in parallel with the detail
      // load too: waiting for richDetail first made the units tab
      // spin seconds after the page already showed (strong
      // internet, device 2026-12-17).
      if (_manga) {
        _chaptersPrefetch = _arabic.chapters(
          title,
          altTitles: widget.args?.altTitles ?? const [],
        );
        _chaptersPrefetch!.ignore();
      } else {
        _listingPrefetch = _arabic.episodeListing(
          title,
          altTitles: widget.args?.altTitles ?? const [],
        );
        _listingPrefetch!.ignore();
      }
    }
    final detail = await _source.richDetail(id);
    if (!mounted || gen != _loadGen) return;
    setState(() {
      _detail = detail;
      _loading = false;
    });
    _backfillEntry(detail);
    unawaited(_loadUnits(detail));
    if (_synopsisAr == null) unawaited(_loadSynopsisAr(detail));
  }

  /// Fill in genres/total/cover on the library entry now that the real
  /// facts are known (older entries were created without them).
  void _backfillEntry(RichDetail d) {
    final entry = myList.of(_mediaId ?? d.id);
    if (entry == null) return;
    final total = _manga ? d.chapters : d.episodes;
    if ((entry.genres.isEmpty && d.genres.isNotEmpty) ||
        (entry.totalUnits == null && total != null) ||
        (!entry.manhwa && d.isManhwa) ||
        (entry.cover.isEmpty && (d.cover ?? '').isNotEmpty)) {
      myList.set(
        ListEntry(
          id: entry.id,
          manga: entry.manga,
          manhwa: entry.manhwa || d.isManhwa,
          title: entry.title,
          cover: entry.cover.isEmpty ? (d.cover ?? '') : entry.cover,
          status: entry.status,
          genres: entry.genres.isEmpty ? d.genres : entry.genres,
          totalUnits: entry.totalUnits ?? total,
        ),
      );
    }
  }

  Future<void> _loadUnits(RichDetail detail) async {
    final gen = ++_unitsGen;
    _incompleteRetry?.cancel();
    setState(() => _unitsState = _Units.loading);
    try {
      if (_manga) {
        // Consume the prefetch: a retry must fetch fresh, not
        // re-await the same failed future forever.
        final prefetch = _chaptersPrefetch;
        _chaptersPrefetch = null;
        final chapters =
            await (prefetch ??
                _arabic.chapters(
                  detail.title,
                  altTitles: detail.titleVariants,
                ));
        if (!mounted || gen != _unitsGen) return;
        setState(() {
          _chapters = chapters;
          _fetchUnitTitles(detail);
          _unitsState = chapters.isEmpty ? _Units.unavailable : _Units.ready;
        });
        // Progressive: first source shows now, slower sources
        // finish on the backend; re-ask shortly so their chapters
        // merge in without the user reopening the work.
        if (chapters.isNotEmpty && !_arabic.lastChaptersComplete) {
          _scheduleIncompleteRetry(detail, gen, 1);
        }
      } else {
        // Aired episodes show immediately from AniList's count —
        // the old app never made the episodes tab wait for the
        // source listing — and the listing replaces them when it
        // lands. Never invent unaired numbers.
        final aired0 = detail.airedEpisodes ?? 0;
        if (aired0 > 0) {
          setState(() {
            _episodes = [for (var i = 1; i <= aired0; i++) i];
            _unitsState = _Units.ready;
          });
        }
        final prefetch = _listingPrefetch;
        _listingPrefetch = null;
        final listing =
            await (prefetch ??
                _arabic.episodeListing(
                  detail.title,
                  altTitle: detail.altTitle,
                  altTitles: detail.titleVariants,
                ));
        if (!mounted || gen != _unitsGen) return;
        // No source listing at all: aired episodes still show and
        // play through the raw+addon path; only a work with no aired
        // episodes is unavailable. Never invent unaired numbers.
        final aired = detail.airedEpisodes ?? 0;
        final numbers = (listing != null && listing.numbers.isNotEmpty)
            ? listing.numbers
            : [for (var i = 1; i <= aired; i++) i];
        setState(() {
          // Merge, never shrink: a progressive first-source list
          // must not hide aired episodes already on screen.
          _episodes = _mergeEpisodes(_episodes, numbers);
          if (listing != null && listing.hits.isNotEmpty) _listing = listing;
          _episodesArabic = listing?.arabic ?? false;
        });
        _fetchUnitTitles(detail);
        setState(() {
          _unitsState = numbers.isEmpty ? _Units.unavailable : _Units.ready;
        });
        if (listing != null && !listing.complete) {
          _scheduleIncompleteRetry(detail, gen, 1);
        }
        // Warm the episode the user most likely taps next (first
        // unwatched) while they read this page: resolution happens
        // behind the details screen, not behind the watch button.
        if (listing != null && listing.hits.isNotEmpty && numbers.isNotEmpty) {
          final watched = _watchedEpisodeNumbers();
          final next = numbers.firstWhere(
            (n) => !watched.contains(n),
            orElse: () => numbers.last,
          );
          _arabic.warmEpisode(listing.hits, next);
        }
      }
    } catch (_) {
      // A provisional aired list already on screen stays: the
      // player resolves each episode itself, so a listing failure
      // must not blank episodes the old app always showed.
      if (mounted && _episodes.isEmpty) {
        setState(() => _unitsState = _Units.error);
      }
    }
  }

  /// Progressive lists: first source is already on screen; keep
  /// re-asking on a short backoff while the backend finishes the
  /// union, merging each answer in. Merging never shrinks the
  /// list and never downgrades Arabic to raw, so rows the user is
  /// looking at cannot vanish or flicker while the rest arrives.
  void _scheduleIncompleteRetry(RichDetail detail, int gen, int attempt) {
    _incompleteRetry?.cancel();
    const delays = [2, 4, 8, 15, 25, 40];
    if (attempt > delays.length) return;
    _incompleteRetry = Timer(Duration(seconds: delays[attempt - 1]), () async {
      if (!mounted || gen != _unitsGen) return;
      try {
        if (_manga) {
          final chapters = await _arabic.chapters(
            detail.title,
            altTitles: detail.titleVariants,
          );
          if (!mounted || gen != _unitsGen || chapters.isEmpty) return;
          setState(() {
            _chapters = _mergeChapters(_chapters, chapters);
            _unitsState = _Units.ready;
          });
          if (!_arabic.lastChaptersComplete) {
            _scheduleIncompleteRetry(detail, gen, attempt + 1);
          }
        } else {
          final listing = await _arabic.episodeListing(
            detail.title,
            altTitle: detail.altTitle,
            altTitles: detail.titleVariants,
          );
          if (!mounted || gen != _unitsGen || listing == null) return;
          setState(() {
            _episodes = _mergeEpisodes(_episodes, listing.numbers);
            if (listing.hits.isNotEmpty) _listing = listing;
            _episodesArabic = (_episodesArabic ?? false) || listing.arabic;
            _unitsState = _Units.ready;
          });
          if (!listing.complete) {
            _scheduleIncompleteRetry(detail, gen, attempt + 1);
          }
        }
      } catch (_) {
        // The partial list stays; pull-to-refresh remains available.
        _scheduleIncompleteRetry(detail, gen, attempt + 1);
      }
    });
  }

  static List<Chapter> _mergeChapters(
    List<Chapter> shown,
    List<Chapter> fresh,
  ) {
    final byNumber = {for (final c in shown) c.number: c};
    for (final c in fresh) {
      byNumber.putIfAbsent(c.number, () => c);
    }
    return byNumber.values.toList()..sort(
      (a, b) =>
          (num.tryParse(a.number) ?? 0).compareTo(num.tryParse(b.number) ?? 0),
    );
  }

  static List<int> _mergeEpisodes(List<int> shown, List<int> fresh) =>
      {...shown, ...fresh}.toList()..sort();

  /// Sakura pull-to-refresh on the chapters/episodes tab: ask again
  /// past the in-app cache so a chapter/episode that just landed
  /// shows without reopening the work. The old list stays on
  /// failure; returns whether fresh data landed (drives the toast).
  Future<bool> _refreshUnits() async {
    final detail = _detail;
    if (detail == null) return false;
    _unitsGen++;
    _incompleteRetry?.cancel();
    try {
      if (_manga) {
        final before = _chapters.isEmpty
            ? null
            : _chapters
                  .map((c) => num.tryParse(c.number) ?? 0)
                  .reduce((a, b) => a > b ? a : b);
        final chapters = await _arabic.chapters(
          detail.title,
          forceRefresh: true,
          altTitles: detail.titleVariants,
        );
        if (!mounted) return false;
        if (chapters.isEmpty) return _chapters.isEmpty;
        final newest = chapters.reduce(
          (a, b) =>
              (num.tryParse(a.number) ?? 0) >= (num.tryParse(b.number) ?? 0)
              ? a
              : b,
        );
        setState(() {
          _chapters = _mergeChapters(_chapters, chapters);
          _unitsState = _Units.ready;
          _freshUnit =
              (before != null && (num.tryParse(newest.number) ?? 0) > before)
              ? newest.number
              : null;
        });
        if (!_arabic.lastChaptersComplete) {
          _scheduleIncompleteRetry(detail, _unitsGen, 1);
        }
        return true;
      }
      final before = _episodes.isEmpty
          ? null
          : _episodes.reduce((a, b) => a > b ? a : b);
      final listing = await _arabic.episodeListing(
        detail.title,
        altTitle: detail.altTitle,
        altTitles: detail.titleVariants,
        forceRefresh: true,
      );
      if (!mounted) return false;
      if (listing == null || listing.numbers.isEmpty) {
        return _episodes.isEmpty;
      }
      final newest = listing.numbers.reduce((a, b) => a > b ? a : b);
      setState(() {
        _episodes = _mergeEpisodes(_episodes, listing.numbers);
        if (listing.hits.isNotEmpty) _listing = listing;
        _episodesArabic = (_episodesArabic ?? false) || listing.arabic;
        _unitsState = _Units.ready;
        _freshUnit = (before != null && newest > before) ? '$newest' : null;
      });
      if (!listing.complete) {
        _scheduleIncompleteRetry(detail, _unitsGen, 1);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  bool _synopsisFailed = false;
  int _synopsisGen = 0;

  /// The mandatory Arabic story (anime, manga and manhwa alike):
  /// Arabic sources first, then the server's cached free translation
  /// — see [ArabicSource.synopsisAr]. Until it lands the panel shows
  /// a loading line; a failure offers retry. English and
  /// 'unavailable' never stand in for the story in the Arabic UI.
  Future<void> _loadSynopsisAr(RichDetail detail) async {
    final gen = ++_synopsisGen;
    if (mounted) setState(() => _synopsisFailed = false);
    String? text;
    try {
      text = await _arabic
          .synopsisAr(
            detail.title,
            altTitle: detail.altTitle,
            altTitles: detail.titleVariants,
            manga: _manga,
            english: detail.synopsis,
          )
          .timeout(const Duration(seconds: 35), onTimeout: () => null);
    } catch (_) {
      text = null;
    }
    // A newer load (upgrade/retry) owns the panel now; a stale
    // answer must not overwrite it or flip it to failed.
    if (!mounted || gen != _synopsisGen) return;
    // Arabic only in the Arabic UI: a Latin answer is a failure
    // with retry, never a story shown in English.
    if (text == null ||
        text.isEmpty ||
        !RegExp(r'[\u0600-\u06ff]').hasMatch(text)) {
      if (_synopsisAr == null) setState(() => _synopsisFailed = true);
      return;
    }
    setState(() {
      _synopsisAr = text;
      _synopsisFailed = false;
    });
  }

  ListEntry? get _entry => myList.of(_mediaId);
  int? get _rating =>
      _mediaId == null ? null : historyStore.ratingOf(_mediaId!);

  Future<void> _setStatus(String? status) async {
    final id = _mediaId;
    final detail = _detail;
    if (id == null || detail == null) return;
    _markNegativeKeyTouched();
    setState(() => _sheet = _Sheet.none);
    if (status == null) {
      await myList.remove(id);
      if (syncRepo.available) {
        try {
          await syncRepo.removeLibrary(id);
        } catch (_) {}
      }
      return;
    }
    await myList.set(
      ListEntry(
        id: id,
        manga: _manga,
        manhwa: detail.country == 'KR' || widget.args?.country == 'KR',
        title: detail.title,
        cover: detail.cover ?? widget.args?.cover ?? '',
        status: status,
        genres: detail.genres,
        totalUnits: _manga ? detail.chapters : detail.episodes,
      ),
    );
    if (syncRepo.available) {
      try {
        await syncRepo.saveLibrary(
          LibraryRow(
            id,
            _manga ? 'MANGA' : 'ANIME',
            detail.title,
            detail.cover,
            status,
          ),
        );
      } catch (_) {}
    }
    if (status == 'completed') {
      unawaited(RewardsRepository.instance.earn('complete', '$id'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg, // opaque page (light bg in light mode): transparent page double-painted over hybrid native views while scrolling
        child: Stack(
          children: [
            Positioned.fill(
              child: SakuraRefresh(
                // Approved on the chapters/episodes list only; other
                // tabs keep their plain scroll.
                enabled: _tab == 1 && !_loading && _detail != null,
                onRefresh: _refreshUnits,
                // Slivers, not SingleChildScrollView+Column: a work
                // can carry 1200+ chapters/episodes, and the column
                // built every row up front. Hero/card/tabs/panels are
                // the same widgets in the same order; only the units
                // list (tab 1) is a lazy SliverList.builder, so rows
                // build as they near the viewport. The bottom
                // inset (172 + safe-area bottom, clearing the
                // floating Mia and the capsule bar) is the last
                // sliver.
                child: AnivioScrollNativeGate(
                  child: ClipRect(
                    child: CustomScrollView(
                    slivers: [
                      SliverToBoxAdapter(child: _hero()),
                      if (_loading)
                        const SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: 18),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(height: 16),
                                SakuraLoading(
                                  size: 76,
                                  minHeight: 300,
                                  label: 'جارٍ التحميل…',
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (_notFound)
                        const SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: 18),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                SizedBox(height: 16),
                                StatePanel(
                                  icon: 'search-x',
                                  title: 'ما لقينا هذا العمل',
                                ),
                              ],
                            ),
                          ),
                        )
                      else if (_failed)
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const SizedBox(height: 16),
                                StatePanel.error(
                                  onRetry: _load,
                                  offline: _offline,
                                ),
                              ],
                            ),
                          ),
                        )
                      else ...[
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _card(),
                                _ratingCard(),
                                _actions(),
                                // Finished anime: continue the story in the
                                // source manga/manhwa. The card hides itself
                                // when there is no source to continue from,
                                // and never invents a chapter (verified
                                // Mangainfo chapter, labelled estimate, or
                                // the user's pick from real Arabic chapters).
                                if (!_manga &&
                                    _entry?.status == 'completed' &&
                                    isAniListWorkId(_mediaId)) ...[
                                  const SizedBox(height: 14),
                                  ContinueMangaCard(
                                    anime: Media(
                                      _title,
                                      _detail?.cover ??
                                          widget.args?.cover ??
                                          '',
                                      id: _mediaId,
                                      episodes: _detail?.episodes,
                                    ),
                                    onOpenReader: widget.onOpenReader,
                                    onOpenDetails: widget.onOpenDetails,
                                  ),
                                ],
                                // Reverse («شاهد من هنا»): only at a
                                // verified chapter breakpoint; the
                                // card hides itself otherwise.
                                if (_manga &&
                                    isAniListWorkId(_mediaId) &&
                                    historyStore.highestRead(_mediaId!) !=
                                        null) ...[
                                  const SizedBox(height: 14),
                                  ContinueAnimeCard(
                                    manga: Media(
                                      _title,
                                      _detail?.cover ??
                                          widget.args?.cover ??
                                          '',
                                      id: _mediaId,
                                      manga: true,
                                      chapters: _detail?.chapters,
                                      country: widget.args?.country,
                                      kind: widget.args?.kind,
                                    ),
                                    lastReadChapter:
                                        historyStore.highestRead(_mediaId!)!,
                                    onOpenPlayer: widget.onOpenPlayer,
                                  ),
                                ],
                                _tabsBar(),
                              ],
                            ),
                          ),
                        ),
                        // Keep-alive visited tabs: switching never
                        // disposes/remounts a tab's native views
                        // (async disposal painted the previous tab
                        // over the new one). Inactive visited tabs
                        // stay mounted, hidden, state intact.
                        if (_visitedTabs.contains(0))
                          SliverVisibility(
                            key: const ValueKey('details-tab-0'),
                            visible: _tab == 0,
                            maintainState: true,
                            sliver: SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              sliver: SliverToBoxAdapter(child: _infoPanel()),
                            ),
                          ),
                        if (_visitedTabs.contains(1))
                          SliverVisibility(
                            key: const ValueKey('details-tab-1'),
                            visible: _tab == 1,
                            maintainState: true,
                            sliver: SliverMainAxisGroup(slivers: _epsSlivers()),
                          ),
                        if (_visitedTabs.contains(2))
                          SliverVisibility(
                            key: const ValueKey('details-tab-2'),
                            visible: _tab == 2,
                            maintainState: true,
                            sliver: SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              sliver: SliverToBoxAdapter(child: _statsPanel()),
                            ),
                          ),
                        if (_visitedTabs.contains(3))
                          SliverVisibility(
                            key: const ValueKey('details-tab-3'),
                            visible: _tab == 3,
                            maintainState: true,
                            sliver: SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                              ),
                              sliver: SliverToBoxAdapter(child: _charsPanel()),
                            ),
                          ),
                      ],
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: _selectionActive
                              ? 240
                              : 172 + MediaQuery.paddingOf(context).bottom,
                        ),
                      ),
                    ],
                    ),
                  ),
                ),
              ),
            ),
            if (_sheet != _Sheet.none) _sheetView(),
            if (_confirm != null) _confirmView(),
            if (_selectionActive && _tab == 1) _selectionBar(),
            if (_selectToast != null) _selectToastView(),
            if (_selectSheet.isNotEmpty) _selectSheetView(),
          ],
        ),
      ),
    );
  }

  /// .d-hero: height 352, the banner (or cover) from the top, a
  /// five-stop shade, the top row inset 18, the title block 46 from
  /// the bottom, inset 20.
  Widget _hero() {
    final d = _detail;
    final cover = d?.banner ?? d?.cover ?? widget.args?.cover ?? '';
    return SizedBox(
      height: 352,
      child: Stack(
        fit: StackFit.expand,
        children: [
          HeroArtwork(banner: d?.banner, cover: cover, fill: true),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  // Top shade stays dark raw in both modes, so
                  // the white top icons stay legible over any
                  // banner; the bottom stops tone into the page
                  // background (cream in light, #050505 in dark).
                  const Color(0x8C050505),
                  const Color(0x00050505),
                  const Color(0x00050505),
                  anivioLightMode
                      ? const Color(0xB8F6F3EE)
                      : const Color(0xB8050505),
                  AnivioColour.bg,
                ],
                stops: [0.0, 0.26, 0.46, 0.78, 0.99],
              ),
            ),
          ),
          Positioned(
            top: 12,
            left: 18,
            right: 18,
            child: Row(
              children: [
                GlassCircleButton(
                  onTap: widget.onBack,
                  symbol: 'chevron.right',
                  label: 'رجوع',
                  fallback: AnivioPressable(
                    onTap: widget.onBack,
                    child: _heroIcon('chevron-right'),
                  ),
                ),
                const Spacer(),
                AnivioPressable(
                  semanticLabel: 'التعليقات',
                  onTap: _mediaId == null ? null : () => _openComments('1'),
                  // Dimmed until the detail loads: visibly disabled,
                  // not a dead-looking tap target.
                  child: Opacity(
                    opacity: _mediaId == null ? 0.35 : 1,
                    child: _heroIcon('message-circle'),
                  ),
                ),
                const SizedBox(width: 9),
                AnivioPressable(
                  semanticLabel: _entry == null
                      ? 'أضف لمكتبتي'
                      : 'إزالة من مكتبتي',
                  // Library/status key on the work id: AniList id
                  // for catalog works, synthetic negative id for
                  // backend-only works — enabled for both.
                  onTap: _detail == null || _mediaId == null
                      ? null
                      : () {
                          if (_entry == null) {
                            _setStatus('planned');
                          } else {
                            // Removing drops the saved status too:
                            // confirm first, never one-tap delete.
                            setState(
                              () => _confirm = (
                                title: 'إزالة من مكتبتك؟',
                                body:
                                    'بينحذف العمل من مكتبتك بحالته الحالية «${statusAr(_entry!.status, manga: _manga)}». تقدمك يبقى مسجل.',
                                label: 'إزالة',
                                run: () => _setStatus(null),
                              ),
                            );
                          }
                        },
                  child: Opacity(
                    opacity: _detail == null || _mediaId == null ? 0.35 : 1,
                    child: _AnimatedHeart(filled: _entry != null),
                  ),
                ),
                const SizedBox(width: 9),
                AnivioPressable(
                  semanticLabel: 'حالة العمل في مكتبتك',
                  onTap: _detail == null || _mediaId == null
                      ? null
                      : () => setState(() => _sheet = _Sheet.status),
                  child: Opacity(
                    opacity: _detail == null || _mediaId == null ? 0.35 : 1,
                    child: _heroIcon('ellipsis-vertical'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// .d-card: poster 96 wide at 2/3, title split main + smaller arc
  /// line at the first ': ', one genre line, one info line.
  Widget _card() {
    final d = _detail!;
    final splitAt = d.title.indexOf(': ');
    final main = splitAt > 0 ? d.title.substring(0, splitAt) : d.title;
    final arc = splitAt > 0 ? d.title.substring(splitAt + 2) : null;
    return Padding(
      padding: const EdgeInsets.only(top: 16, left: 2, right: 2),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  main,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: AnivioType.s23,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                    color: AnivioColour.ink,
                  ),
                ),
                if (arc != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    arc,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s14_5,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
                if (d.genres.isNotEmpty) ...[
                  const SizedBox(height: 11),
                  Text(
                    [for (final g in d.genres.take(2)) genreAr(g)].join(' · '),
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13_5,
                      fontWeight: FontWeight.w700,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
                const SizedBox(height: 5),
                _metaLine(d),
              ],
            ),
          ),
          const SizedBox(width: 16),
          Container(
            width: 96,
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(16)),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: CoverImage(
                  d.cover ?? widget.args?.cover ?? '',
                  decodeWidth: 200,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .d-meta: year · season · format · units · +18, each only when
  /// AniList states it.
  Widget _metaLine(RichDetail d) {
    Widget fact(String text, {bool latin = false, bool accent = false}) => Text(
      text,
      textDirection: latin ? TextDirection.ltr : null,
      style: TextStyle(
        fontFamily: latin ? AnivioType.latinFace : AnivioType.arabicFace,
        fontSize: AnivioType.s13,
        fontWeight: FontWeight.w800,
        color: accent ? AnivioColour.accent2 : anivioTone(0xFFE3DFE5),
      ),
    );
    Widget dot() => Container(
      width: 4,
      height: 4,
      decoration: BoxDecoration(
        color: AnivioColour.accent2,
        shape: BoxShape.circle,
      ),
    );
    final year = d.seasonYear ?? d.startDate?.year;
    final facts = <Widget>[
      if (year != null) fact('$year', latin: true),
      if (d.season != null) fact(_seasonAr(d.season!)),
      if (d.format != null)
        fact(
          d.isManhwa && d.format == 'MANGA' ? 'مانهوا' : _formatAr(d.format!),
        ),
      if (_manga && d.chapters != null) fact('${d.chapters} فصل'),
      if (!_manga && d.episodes != null) fact('${d.episodes} حلقة'),
      if (d.isAdult) fact('+18', latin: true, accent: true),
    ];
    return Wrap(
      spacing: 7,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < facts.length; i++) ...[if (i > 0) dot(), facts[i]],
      ],
    );
  }

  String _seasonAr(String season) => switch (season) {
    'WINTER' => 'شتاء',
    'SPRING' => 'ربيع',
    'SUMMER' => 'صيف',
    'FALL' => 'خريف',
    _ => season,
  };

  String _formatAr(String format) => switch (format) {
    'TV' => 'مسلسل',
    'TV_SHORT' => 'مسلسل قصير',
    'MOVIE' => 'فيلم',
    'SPECIAL' => 'حلقة خاصة',
    'OVA' => 'أوفا',
    'ONA' => 'أونا',
    'MANGA' => 'مانغا',
    'NOVEL' => 'رواية',
    'ONE_SHOT' => 'ون شوت',
    _ => format,
  };

  /// .d-rating: AniList average score + vote count, mean score at the
  /// other end. (The reference's MAL figure has no real source here;
  /// the mean score is AniList's own second number.)
  Widget _ratingCard() {
    final d = _detail!;
    final avg = d.averageScore;
    return Padding(
      padding: const EdgeInsets.only(top: 13),
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: _hairline),
            bottom: BorderSide(color: _hairline),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 14),
        child: Row(
          children: [
            const AnivioIcon(
              'star',
              size: 24,
              color: AnivioColour.gold,
              filled: true,
            ),
            const SizedBox(width: 9),
            Text(
              avg == null ? '—' : (avg / 10).toStringAsFixed(1),
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: AnivioType.s27,
                fontWeight: FontWeight.w800,
                height: 1,
                color: AnivioColour.ink,
              ),
            ),
            const SizedBox(width: 9),
            Flexible(
              child: Text(
                d.voteCount > 0
                    ? '${thousands(d.voteCount)} صوت'
                    : 'لا أصوات بعد',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s12_5,
                  fontWeight: FontWeight.w700,
                  color: AnivioColour.muted,
                ),
              ),
            ),
            const Spacer(),
            if (d.meanScore != null)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'المتوسط الحسابي',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s11_5,
                      fontWeight: FontWeight.w700,
                      color: AnivioColour.faint,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    (d.meanScore! / 10).toStringAsFixed(2),
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s20,
                      fontWeight: FontWeight.w800,
                      height: 1.15,
                      color: AnivioColour.accent2,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  /// .d-actions: rate (own 1–10, persisted) and list status (persisted
  /// to the library and, signed in, to Supabase).
  Widget _actions() {
    final rating = _rating;
    final status = _entry?.status;
    return Padding(
      padding: const EdgeInsets.only(top: 13),
      child: Row(
        children: [
          Expanded(
            child: GlassPillButton(
              onTap: _mediaId == null
                  ? null
                  : () => setState(() => _sheet = _Sheet.rating),
              title: rating == null ? 'قيّم' : 'قيّمته $rating',
              symbol: 'star.fill',
              prominent: true,
              height: 54,
              fontSize: 15.5,
              fallback: AnivioPressable(
                onTap: _mediaId == null
                    ? null
                    : () => setState(() => _sheet = _Sheet.rating),
                behavior: HitTestBehavior.opaque,
                child: Opacity(
                  opacity: _mediaId == null ? 0.35 : 1,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 54),
                    decoration: BoxDecoration(
                      color: AnivioColour.accent,
                      borderRadius: BorderRadius.circular(17),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnivioIcon(
                          'star',
                          size: 19,
                          color: anivioTone(0xFFFFFFFF),
                          filled: true,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          rating == null ? 'قيّم' : 'قيّمته $rating',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s15_5,
                            fontWeight: FontWeight.w900,
                            color: anivioTone(0xFFFFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GlassPillButton(
              onTap: _mediaId == null
                  ? null
                  : () => setState(() => _sheet = _Sheet.status),
              title: status == null
                  ? 'أضف لمكتبتي'
                  : statusAr(status, manga: _manga),
              symbol: status == null ? 'plus' : 'checkmark',
              height: 54,
              fontSize: 15.5,
              fallback: AnivioPressable(
                onTap: _mediaId == null
                    ? null
                    : () => setState(() => _sheet = _Sheet.status),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(17),
                    border: Border.all(color: _hairline, width: 1.5),
                  ),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 54),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnivioIcon(
                          status == null ? 'plus' : 'check',
                          size: 19,
                          color: AnivioColour.ink,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            status == null
                                ? 'أضف لمكتبتي'
                                : statusAr(status, manga: _manga),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s15_5,
                              fontWeight: FontWeight.w900,
                              color: AnivioColour.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        AnivioIcon(
                          'chevron-down',
                          size: 17,
                          color: AnivioColour.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The details tab: synopsis with its expander, genres, the fact
  /// grid and the similar works.
  Widget _infoPanel() {
    final d = _detail!;
    // Arabic only in the Arabic UI: while the Arabic story loads
    // (source or cached translation) show a loading line, never the
    // English AniList text with its source/streaming notes.
    final synopsis = _synopsisAr ?? '';
    final long = synopsis.length > 300;
    final shown = _synOpen || !long
        ? synopsis
        : '${synopsis.substring(0, 300)}…';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _h('ملخص القصة'),
        if (synopsis.isEmpty && _synopsisFailed)
          StatePanel.error(onRetry: () => _loadSynopsisAr(d))
        else if (synopsis.isEmpty)
          const SakuraLoading.inline(
            size: 26,
            label: 'جارٍ تجهيز قصة العمل بالعربية…',
          )
        else ...[
          Text(
            shown,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s14_5,
              height: 1.95,
              color: anivioTone(0xFFCFCCD2),
            ),
          ),
          if (long) ...[
            const SizedBox(height: 7),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AnivioPressable(
                onTap: () => setState(() => _synOpen = !_synOpen),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: anivioTone(0xFF1D1D23),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: anivioTone(0x3DFFFFFF), width: 1),
                  ),
                  child: Text(
                    _synOpen ? 'عرض أقل' : 'عرض المزيد',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13_5,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.accent2,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
        if (d.genres.isNotEmpty) ...[
          _h('الأنواع'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final g in d.genres)
                GlassPillButton(
                  onTap: () {},
                  title: genreAr(g),
                  height: 38,
                  fontSize: AnivioType.s13_5,
                  fallback: AnivioSurface(
                    spec: AnivioMaterial.panel,
                    radius: const BorderRadius.all(Radius.circular(999)),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      height: 38,
                      child: Center(
                        widthFactor: 1,
                        child: Text(
                          genreAr(g),
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s13_5,
                            fontWeight: FontWeight.w800,
                            color: anivioTone(0xFFD9D4DC),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        _h('معلومات العمل'),
        if (d.source != null) _fact('المصدر', _sourceAr(d.source!)),
        if (!_manga && d.duration != null)
          _fact('مدة الحلقة', '${d.duration} دقيقة'),
        if (_manga && d.volumes != null) _fact('المجلدات', '${d.volumes}'),
        if (d.studios.isNotEmpty)
          _fact('الاستوديو', d.studios.join('، '), latin: true),
        if (d.status != null) _fact('الحالة', _statusAr(d.status!)),
        if (d.popularity != null)
          _fact('في قوائم المستخدمين', thousands(d.popularity!)),
        if (d.favourites != null)
          _fact('المفضلة عند', thousands(d.favourites!)),
        if (d.englishTitle != null && d.englishTitle != d.title)
          _fact('العنوان الإنجليزي', d.englishTitle!, latin: true),
        if (d.startDate != null)
          _fact(
            _manga ? 'فترة النشر' : 'فترة العرض',
            d.endDate == null
                ? 'من ${_date(d.startDate!)}'
                : 'من ${_date(d.startDate!)} إلى ${_date(d.endDate!)}',
          ),
        _classification(d),
        if ((d.trailerId?.isNotEmpty ?? false)) _trailer(d),
        if (d.related.isNotEmpty) _related(d),
        _h('أعمال مشابهة'),
        if (d.similar.isEmpty)
          Text(
            'لا أعمال مشابهة مقترحة لهذا العمل بعد.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s13_5,
              color: AnivioColour.muted,
            ),
          )
        else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < d.similar.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: _simCard(d.similar[i])),
              ],
            ],
          ),
      ],
    );
  }

  // ---- Content classification / trailer / related (approved preview) ----

  Widget _sectionHead(String title, String hint) {
    return Padding(
      padding: const EdgeInsets.only(top: 26, bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(
            title,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s19,
              fontWeight: FontWeight.w900,
              color: AnivioColour.ink,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hint,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s11_5,
                color: AnivioColour.muted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _classification(RichDetail d) {
    // Rows come from contentClassification: real AniList tag names
    // only, capped proxies, genre evidence, and honest «غير معروف»
    // where tag data cannot prove absence (profanity, alcohol).
    final rows = contentClassification(
      genres: d.genres,
      tags: d.tags,
      isAdult: d.isAdult,
    );
    final richTags = d.tags.length >= 8;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHead('تصنيف المحتوى', ''),
        Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: _hairline)),
          ),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++)
                _classRow(rows[i], richTags: richTags),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            _legend(anivioTone(0xFF4ADE80), 'لا يظهر'),
            _legend(anivioTone(0xFF8F8B96), 'غير معروف'),
            _legend(anivioTone(0xFFFBBF24), 'خفيف / أحياناً'),
            _legend(anivioTone(0xFFF87171), 'واضح / متكرر'),
          ],
        ),
      ],
    );
  }

  Widget _legend(Color colour, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s12,
            color: AnivioColour.muted,
          ),
        ),
      ],
    );
  }

  Widget _classRow(ContentClassRow row, {bool richTags = false}) {
    final label = row.label;
    // No evidence among a rich community tag set reads «لا يظهر»
    // only where tags could have flagged it; rows AniList cannot
    // prove absent (profanity, alcohol/smoking) and sparse tag
    // sets stay honestly «غير معروف».
    final verdict = row.verdict(richTags: richTags);
    // Through anivioTone: the bright dark-mode green/amber/red
    // wash out as text on the light background, so light mode
    // takes their deep counterparts (anivio_palette.dart).
    final colour = switch (verdict) {
      'لا يظهر' => anivioTone(0xFF4ADE80),
      'غير معروف' => anivioTone(0xFF8F8B96),
      'خفيف' => anivioTone(0xFFFBBF24),
      _ => anivioTone(0xFFF87171),
    };
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 15),
      child: Row(
        children: [
          Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s14,
                fontWeight: FontWeight.w500,
                color: AnivioColour.ink,
              ),
            ),
          ),
          Text(
            verdict,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s13,
              fontWeight: FontWeight.w700,
              color: colour,
            ),
          ),
        ],
      ),
    );
  }

  Widget _trailer(RichDetail d) {
    final thumb = (d.trailerThumbnail?.isNotEmpty ?? false)
        ? d.trailerThumbnail!
        : (d.banner ?? d.cover ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHead('العرض الدعائي', ''),
        AnivioPressable(
          onTap: () => _openTrailer(d),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(22),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverImage(thumb, decodeWidth: 800),
                  Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x00000000), Color(0xA6000000)],
                        stops: [0.45, 1],
                      ),
                    ),
                  ),
                  Center(
                    child: Container(
                      width: 62,
                      height: 62,
                      decoration: BoxDecoration(
                        color: AnivioColour.accent.withValues(alpha: 0.94),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AnivioColour.accent.withValues(alpha: 0.45),
                            blurRadius: 30,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: const Center(
                        child: Text(
                          '▶',
                          style: TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontSize: 22,
                          ),
                        ),
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    start: 14,
                    bottom: 12,
                    child: Text(
                      'التريلر الرسمي',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s14,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _openTrailer(RichDetail d) async {
    final id = d.trailerId;
    if (id == null || id.isEmpty) return;
    // Anivio's own player only: resolve the direct stream and play it
    // with media_kit. Never a YouTube/Dailymotion page or external app.
    await Navigator.of(context).push(
      AnivioPageRoute<void>(
        // Named so the shell hides its capsule bar + floating Mia
        // over the trailer, exactly like the episode player.
        settings: const RouteSettings(name: 'trailer'),
        builder: (_) => TrailerPlayerScreen(
          title: d.title,
          trailerId: id,
          trailerSite: d.trailerSite,
          // CC search reuses the episode player's addon engine and
          // the backend external-id mapping; subtitles are optional
          // for a trailer and never block it.
          anilistId: isAniListWorkId(d.id) ? d.id : null,
          subtitleEngine: subtitleAddonEngine,
          subtitleIdsLoader: backendClient.isConfigured
              ? backendClient.subtitleIds
              : null,
        ),
      ),
    );
  }

  Widget _related(RichDetail d) {
    final current = Media(
      d.title,
      d.cover ?? '',
      meta: d.averageScore == null
          ? ''
          : (d.averageScore! / 10).toStringAsFixed(1),
      id: d.id,
      manga: _manga,
      banner: d.banner,
      year: d.seasonYear ?? d.startDate?.year,
      episodes: d.episodes,
      chapters: d.chapters,
      genres: d.genres,
    );
    final parts = <(Media, String)>[
      (current, 'أنت هنا'),
      for (final r in d.related)
        (
          r.media,
          switch (r.relationType) {
            'PREQUEL' => 'السابق',
            'SEQUEL' => 'التالي',
            'PARENT' => 'العمل الأصلي',
            'SIDE_STORY' => 'قصة جانبية',
            'SPIN_OFF' => 'عمل فرعي',
            'ADAPTATION' => 'اقتباس',
            'SOURCE' => 'المصدر',
            'ALTERNATIVE' => 'نسخة بديلة',
            'COMPILATION' => 'تجميع',
            'CONTAINS' => 'يضم',
            'CHARACTER' => 'شخصيات مشتركة',
            'OTHER' => 'عمل مرتبط',
            _ => 'عمل مرتبط',
          },
        ),
    ]..sort((a, b) => (a.$1.year ?? 9999).compareTo(b.$1.year ?? 9999));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHead(
          _manga ? 'أعمال ذات صلة' : 'أنمي ذات صلة',
          'الأجزاء والمواسم بالترتيب',
        ),
        // No name chain above the posters (Hamza, 2026-12-20): the
        // long titles crowded the section; badges + one-line poster
        // titles identify each part.
        SizedBox(
          // +6 for the list padding below: the current item's frame
          // sits at the viewport edge, and without padding the
          // scroll clip cuts its top/start sides (Hamza, 2026-12-20).
          height: 250,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(3),
            itemCount: parts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) => _relatedCard(parts[i].$1, parts[i].$2),
          ),
        ),
      ],
    );
  }

  Widget _relatedCard(Media media, String badge) {
    final current = badge == 'أنت هنا';
    return SizedBox(
      width: 128,
      child: AnivioPressable(
        onTap: current || widget.onOpenDetails == null
            ? null
            : () => widget.onOpenDetails!(DetailsArgs.fromMedia(media)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The current frame is an overlay inside the poster's own
            // bounds (same radius), not a Container border: a border
            // insets and shrinks the poster, so the current card came
            // out smaller with uneven corners (Hamza, 2026-12-20).
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: AspectRatio(
                aspectRatio: 2 / 3,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CoverImage(
                      media.cover.isNotEmpty
                          ? media.cover
                          : (media.coverMedium ?? media.banner ?? ''),
                      decodeWidth: 256,
                    ),
                    if (current)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: AnivioColour.accent,
                                width: 2.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    PositionedDirectional(
                      start: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: current
                              ? AnivioColour.accent
                              : const Color(0xA6000000),
                          borderRadius: BorderRadius.circular(999),
                          border: current
                              ? null
                              : Border.all(color: const Color(0xFF3A3A42)),
                        ),
                        child: Text(
                          badge,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s11,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              media.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: AnivioType.s12_5,
                fontWeight: FontWeight.w700,
                height: 1.45,
                color: AnivioColour.ink,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              [
                if (media.year != null) '${media.year}',
                if (media.episodes != null) '${media.episodes} حلقة',
                if (media.chapters != null) '${media.chapters} فصل',
                if (media.meta.isNotEmpty) '★ ${media.meta}',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s11_5,
                color: AnivioColour.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _sourceAr(String source) => switch (source) {
    'ORIGINAL' => 'أصلي',
    'MANGA' => 'مانغا',
    'LIGHT_NOVEL' => 'رواية خفيفة',
    'VISUAL_NOVEL' => 'رواية مرئية',
    'VIDEO_GAME' => 'لعبة فيديو',
    'NOVEL' => 'رواية',
    'DOUJINSHI' => 'دوجينشي',
    'ANIME' => 'أنمي',
    'WEB_NOVEL' => 'رواية ويب',
    'LIVE_ACTION' => 'لايف أكشن',
    'GAME' => 'لعبة',
    'COMIC' => 'كوميك',
    'MULTIMEDIA_PROJECT' => 'مشروع متعدد الوسائط',
    'PICTURE_BOOK' => 'كتاب مصور',
    _ => source,
  };

  String _statusAr(String status) => switch (status) {
    'FINISHED' => 'مكتمل',
    'RELEASING' => 'يُعرض الآن',
    'NOT_YET_RELEASED' => 'لم يصدر بعد',
    'CANCELLED' => 'ملغي',
    'HIATUS' => 'متوقف مؤقتًا',
    _ => status,
  };

  /// .d-sim: a poster at 2/3 radius 13, the English title at 12 w800
  /// over two lines, and the rating under it.
  Widget _simCard(Media sim) {
    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: sim.id == null
            ? null
            : () => showPosterStatusSheet(context, sim),
        child: AnivioPressable(
          onTap: widget.onOpenDetails == null
              ? null
              : () => widget.onOpenDetails!(DetailsArgs.fromMedia(sim)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: CoverImage(
                    sim.cover.isNotEmpty
                        ? sim.cover
                        : (sim.coverMedium ?? sim.banner ?? ''),
                    decodeWidth: 200,
                  ),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                sim.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.right,
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: AnivioType.s12,
                  fontWeight: FontWeight.w800,
                  height: 1.35,
                  color: AnivioColour.ink,
                ),
              ),
              if (sim.meta.isNotEmpty) ...[
                const SizedBox(height: 1),
                Row(
                  children: [
                    const AnivioIcon(
                      'star',
                      size: 11,
                      color: AnivioColour.gold,
                      filled: true,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      sim.meta,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: AnivioType.s11_5,
                        fontWeight: FontWeight.w700,
                        color: AnivioColour.muted,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// Hero top icons: bare, 42 tap box (no-cards preview).
  Widget _heroIcon(String name, {bool filled = false}) {
    // Bare icon over the banner (no-cards preview); raw white in
    // both modes — the hero's top shade stays dark in light mode
    // too, so the icons stay legible over any banner.
    return SizedBox(
      width: 42,
      height: 42,
      child: Center(
        child: AnivioIcon(
          name,
          size: 22,
          color: const Color(0xFFFFFFFF),
          filled: filled,
        ),
      ),
    );
  }

  /// Approved sort-arrow preview v3 (2026-12-25), verbatim: a Liquid
  /// Glass capsule (padding 5, radius 999) with a sliding crimson
  /// lens, 14.5/700 labels and «الشخصيات والطاقم» the wide segment
  /// (flex-grow 1.55). Height 52 is the preview's own: 5 + 10 + the
  /// 14.5 label's 22px line + 10 + 5. On iOS 26 with Liquid Glass on
  /// this is Apple's UISegmentedControl and its system lens; glass
  /// off, Android and older iOS draw the same capsule.
  Widget _tabsBar() {
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: GlassSegmented(
        labels: _tabs,
        selected: _tab,
        onPick: (i) {
          nativeViewsHoldBriefly();
          setState(() {
            _tab = i;
            _visitedTabs.add(i);
          });
        },
        height: 52,
        fontSize: 14.5,
        weights: const [1, 1, 1, 1.55],
        previewCapsule: true,
      ),
    );
  }

  /// .d-h: 19 w900, margin 22 0 11.
  Widget _h(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 11),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: AnivioType.s19,
          fontWeight: FontWeight.w900,
          color: AnivioColour.ink,
        ),
      ),
    );
  }

  /// The details tab: synopsis with its own expander, genres, the fact grid and
  /// the similar works.

  /// Info row on the background: faint label, value at the end,
  /// hairline underneath (no-cards preview).
  Widget _fact(String label, String value, {bool latin = false}) {
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 15),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s13_5,
              fontWeight: FontWeight.w700,
              color: AnivioColour.faint,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              textDirection: latin ? TextDirection.ltr : null,
              textAlign: latin ? TextAlign.left : TextAlign.end,
              style: TextStyle(
                fontFamily: latin
                    ? AnivioType.latinFace
                    : AnivioType.arabicFace,
                fontSize: latin ? AnivioType.s13_5 : AnivioType.s14_5,
                fontWeight: FontWeight.w800,
                height: 1.55,
                color: AnivioColour.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .d-sim: a poster at 2/3 radius 13 with a 0 10 22 shadow, the English title
  /// The episodes tab: sort and filter controls, then the rows the reference's

  /// The episodes/chapters tab as slivers: sort and filter
  /// controls, then the Arabic units the backend actually has.
  /// The ready list is a SliverList.builder — rows build lazily
  /// near the viewport instead of all 1200+ at once.
  /// Approved sort-arrow preview v2: one compact header row —
  /// «الحلقات/الفصول · العدد», a filter chip cycling
  /// الكل/شاهد/غير شاهد (قرأت/لم أقرأ للفصول), and a circular sort
  /// arrow that flips oldest/newest and rotates 180°. No
  /// الأحدث/الأقدم bar taking space above the list.
  Widget _unitsHeader(RichDetail d) {
    final filters = _manga
        ? const ['الكل', 'قرأت', 'لم أقرأ']
        : const ['الكل', 'شاهد', 'غير شاهد'];
    final count = _unitsState == _Units.ready
        ? (_manga ? _chapters.length : _episodes.length)
        : (_manga ? d.chapters : d.episodes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: _manga ? 'الفصول' : 'الحلقات'),
                    if (count != null)
                      TextSpan(
                        text: ' · $count',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: AnivioColour.muted,
                        ),
                      ),
                  ],
                ),
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                  color: AnivioColour.ink,
                ),
              ),
            ),
            _filterChip(filters),
            const SizedBox(width: 8),
            _sortArrow(),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          '${_newestFirst ? 'من الأحدث للأقدم' : 'من الأقدم للأحدث'} · ${filters[_epFilter]}',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 13,
            color: AnivioColour.muted,
          ),
        ),
      ],
    );
  }

  Widget _filterChip(List<String> filters) {
    final content = Container(
      constraints: const BoxConstraints(minHeight: 38),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      alignment: Alignment.center,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            filters[_epFilter],
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: AnivioColour.ink,
            ),
          ),
          const SizedBox(width: 6),
          AnivioIcon('chevron-down', size: 12, color: AnivioColour.accent2),
        ],
      ),
    );
    if (nativeGlassActive) {
      return SizedBox(
        height: 38,
        child: NativeGlassButton(
          title: filters[_epFilter],
          symbol: 'chevron.down',
          fontSize: 14,
          radius: 19,
          label: _manga ? 'تصفية الفصول' : 'تصفية الحلقات',
          onTap: () => setState(() => _epFilter = (_epFilter + 1) % 3),
        ),
      );
    }
    return AnivioPressable(
      semanticLabel: _manga ? 'تصفية الفصول' : 'تصفية الحلقات',
      onTap: () => setState(() => _epFilter = (_epFilter + 1) % 3),
      child: NativeGlassBackground(
        radius: 999,
        interactive: true,
        fallback: Container(
          decoration: BoxDecoration(
            color: anivioTone(0xFF141418),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: anivioTone(0x1AFFFFFF)),
          ),
          child: content,
        ),
        child: content,
      ),
    );
  }

  Widget _sortArrow() {
    final content = SizedBox(
      width: 38,
      height: 38,
      child: Center(
        child: AnimatedRotation(
          turns: _newestFirst ? 0.5 : 0,
          duration: const Duration(milliseconds: 550),
          curve: const Cubic(0.34, 1.56, 0.64, 1),
          child: AnivioIcon(
            'arrow-down',
            size: 18,
            color: AnivioColour.accent2,
          ),
        ),
      ),
    );
    if (nativeGlassActive) {
      return AnimatedRotation(
        turns: _newestFirst ? 0.5 : 0,
        duration: const Duration(milliseconds: 550),
        curve: const Cubic(0.34, 1.56, 0.64, 1),
        child: SizedBox(
          width: 38,
          height: 38,
          child: NativeGlassButton(
            symbol: 'arrow.down',
            fontSize: 15,
            radius: 19,
            label: _manga ? 'قلب ترتيب الفصول' : 'قلب ترتيب الحلقات',
            onTap: () => setState(() => _newestFirst = !_newestFirst),
          ),
        ),
      );
    }
    return AnivioPressable(
      semanticLabel: _manga ? 'قلب ترتيب الفصول' : 'قلب ترتيب الحلقات',
      onTap: () => setState(() => _newestFirst = !_newestFirst),
      child: NativeGlassBackground(
        radius: 19,
        interactive: true,
        fallback: Container(
          decoration: BoxDecoration(
            color: anivioTone(0xFF141418),
            shape: BoxShape.circle,
            border: Border.all(color: anivioTone(0x1FFFFFFF)),
          ),
          child: content,
        ),
        child: content,
      ),
    );
  }

  List<Widget> _epsSlivers() {
    final d = _detail!;
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 20),
              _unitsHeader(d),
              if (_unitsState == _Units.ready &&
                  (_manga ? _chapters.isNotEmpty : _episodes.isNotEmpty) &&
                  !_selectionActive) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _manga
                            ? 'اضغط مطوّلاً على أي فصل لتحديد فصول كثيرة مرة وحدة'
                            : 'اضغط مطوّلاً على أي حلقة لتحديد حلقات كثيرة مرة وحدة',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s12_5,
                          fontWeight: FontWeight.w700,
                          color: AnivioColour.faint,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    AnivioPressable(
                      key: const ValueKey('chapterSelectEnter'),
                      semanticLabel: _manga ? 'تحديد فصول' : 'تحديد حلقات',
                      onTap: () => setState(
                        () => _manga
                            ? _chapterSelection.startEmpty()
                            : _episodeSelection.startEmpty(),
                      ),
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 38),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        decoration: BoxDecoration(
                          color: anivioTone(0x24E11D48),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: anivioTone(0x66E11D48)),
                        ),
                        child: Center(
                          widthFactor: 1,
                          child: Text(
                            'تحديد',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s13,
                              fontWeight: FontWeight.w900,
                              color: anivioTone(0xFFFB7185),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
      switch (_unitsState) {
        _Units.loading => const SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: 18),
          sliver: SliverToBoxAdapter(
            child: SakuraLoading(
              size: 64,
              minHeight: 218,
              label: 'جارٍ التحميل…',
            ),
          ),
        ),
        _Units.error => SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          sliver: SliverToBoxAdapter(
            child: StatePanel.error(onRetry: () => _loadUnits(d)),
          ),
        ),
        _Units.unavailable => SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          sliver: SliverToBoxAdapter(
            child: StatePanel(
              icon: 'captions',
              title: _manga
                  ? 'لا فصول عربية لهذا العمل بعد'
                  : 'لا حلقات صادرة لهذا العمل بعد',
            ),
          ),
        ),
        _Units.ready => _unitsSliver(d),
      },
    ];
  }

  Widget _unitsSliver(RichDetail d) {
    // The read/watched set is resolved ONCE for the whole list and
    // each row receives its seen flag. Before, every chapter row
    // re-ran _readChapterNumbers() — a full history-events scan —
    // so a 1200-chapter work scanned history 1200 times per build.
    if (_manga) {
      final read = _readChapterNumbers();
      // A refresh may have replaced the list; picks for chapters
      // that left it must not inflate the bar's count.
      _chapterSelection.prune(_chapters);
      final rows = _visibleChapters(read);
      // Load chapter bookmarks once; rows/bar read the cached set.
      unawaited(chapterBookmarks.load(_chapterWorkKey));
      if (rows.isEmpty) return _noUnitsMatchSliver();
      final dlStates = chapterDownloadStates(
        downloadEngine,
        _title,
        mediaId: _mediaId,
      );
      return SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        sliver: SliverList.builder(
          itemCount: rows.length,
          // Row eye keeps its exact old rule (unparseable number
          // reads as 0); the filter above treats it as unseen.
          itemBuilder: (context, i) => _chapterRow(
            rows[i],
            seen: read.contains(num.tryParse(rows[i].number) ?? 0),
            dlState:
                dlStates[num.tryParse(rows[i].number)] ??
                ChapterDownloadState.none,
          ),
        ),
      );
    }
    var numbers = [..._episodes];
    if (_newestFirst) numbers.sort((a, b) => b.compareTo(a));
    // Watched set once, exact rule only: watched minus explicit
    // unmarks. The resume pointer (lastEpisode) is where to
    // continue from — it must not light the eye for the next
    // episode or everything up to the pointer.
    final id = _mediaId;
    final watched = id == null ? const <int>{} : historyStore.watchedOf(id);
    bool seenOf(int n) =>
        id != null && watched.contains(n) && !historyStore.isUnwatched(id, n);
    final rows = numbers.where((n) {
      if (_epFilter == 0) return true;
      final seen = seenOf(n);
      return _epFilter == 1 ? seen : !seen;
    }).toList();
    _episodeSelection.prune(_episodes);
    unawaited(chapterBookmarks.load(_episodeWorkKey));
    if (rows.isEmpty) return _noUnitsMatchSliver();
    final dlStates = episodeDownloadStates(
      downloadEngine,
      _title,
      mediaId: _mediaId,
    );
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 18),
      sliver: SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, i) => _epRow(
          rows[i],
          d,
          seen: seenOf(rows[i]),
          dlState: dlStates[rows[i]] ?? ChapterDownloadState.none,
        ),
      ),
    );
  }

  Widget _noUnitsMatchSliver() => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    sliver: SliverToBoxAdapter(child: _noUnitsMatch()),
  );

  /// Chapters exactly as listed now (sort + read filter applied) —
  /// the set the selection shortcuts act on, so «الكل» never picks
  /// a chapter the filter is hiding.
  List<Chapter> _visibleChapters([Set<num>? read]) {
    var rows = [..._chapters];
    if (_newestFirst) rows = rows.reversed.toList();
    if (_epFilter == 0) return rows;
    final readSet = read ?? _readChapterNumbers();
    return rows.where((c) {
      final n = num.tryParse(c.number);
      final seen = n != null && readSet.contains(n);
      return _epFilter == 1 ? seen : !seen;
    }).toList();
  }

  /// Episodes exactly as listed now (sort + watched filter).
  List<int> _visibleEpisodes() {
    var numbers = [..._episodes];
    if (_newestFirst) numbers.sort((a, b) => b.compareTo(a));
    if (_epFilter == 0) return numbers;
    final watched = _watchedEpisodeNumbers();
    return numbers
        .where(
          (n) => _epFilter == 1 ? watched.contains(n) : !watched.contains(n),
        )
        .toList();
  }

  /// Exact watched set (watched minus explicit unmarks) — the eye's rule.
  Set<int> _watchedEpisodeNumbers() {
    final id = _mediaId;
    if (id == null) return const {};
    return historyStore
        .watchedOf(id)
        .where((n) => !historyStore.isUnwatched(id, n))
        .toSet();
  }

  String get _chapterWorkKey =>
      chapterBookmarkWorkKey(mediaId: _mediaId, title: _title);

  /// Episode bookmarks live under their own key so an anime and a
  /// manga sharing an id/title never share flags.
  String get _episodeWorkKey => 'episodes:$_chapterWorkKey';

  Set<num> _readChapterNumbers() {
    final id = _mediaId;
    if (id == null) return const {};
    return historyStore.readOf(id);
  }

  Widget _noUnitsMatch() => Padding(
    padding: EdgeInsets.symmetric(vertical: 26),
    child: Text(
      'لا عناصر مطابقة لهذا الفلتر',
      textAlign: TextAlign.center,
      style: TextStyle(
        fontFamily: AnivioType.arabicFace,
        fontSize: AnivioType.s13,
        color: AnivioColour.faint,
      ),
    ),
  );

  /// Episode/chapter row on the background: bare number, title
  /// block and bare icons, hairline underneath (no-cards preview).
  Widget _unitRow({
    required String tile,
    required String title,
    required String line,
    required bool seen,
    bool isFresh = false,
    required VoidCallback? onTap,
    required VoidCallback? onComment,
    VoidCallback? onToggleSeen,
    VoidCallback? onLongPress,
    bool? selectionSelected,
  }) {
    final selecting = selectionSelected != null;
    return GestureDetector(
      onLongPress: onLongPress,
      behavior: HitTestBehavior.opaque,
      child: AnivioPressable(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        semanticLabel: selecting
            ? (selectionSelected == true
                  ? 'إلغاء تحديد $title'
                  : 'تحديد $title')
            : null,
        selected: selectionSelected,
        child: Container(
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selectionSelected == true
                    ? AnivioColour.accent
                    : _hairline,
              ),
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 14),
          child: Row(
            children: [
              SizedBox(
                width: 34,
                child: Text(
                  tile,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: AnivioType.s17,
                    fontWeight: FontWeight.w900,
                    color: seen || selectionSelected == true
                        ? AnivioColour.accent
                        : AnivioColour.faint,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s15,
                              fontWeight: FontWeight.w900,
                              color: AnivioColour.ink,
                            ),
                          ),
                        ),
                        if (isFresh) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AnivioColour.accent,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: const Text(
                              'جديد',
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s12,
                        fontWeight: FontWeight.w700,
                        color: AnivioColour.faint,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              if (selecting)
                ChapterSelectCheck(selected: selectionSelected == true)
              else ...[
                AnivioPressable(
                  onTap: onComment,
                  semanticLabel: 'تعليقات $title',
                  expandHitTarget: true,
                  child: Opacity(
                    opacity: onComment == null ? 0.35 : 1,
                    child: _roundIcon('message-circle', false),
                  ),
                ),
                const SizedBox(width: 8),
                AnivioPressable(
                  onTap: onToggleSeen,
                  semanticLabel: seen
                      ? 'إلغاء تعليم $title كمُشاهَد'
                      : 'تعليم $title كمُشاهَد',
                  toggled: seen,
                  expandHitTarget: true,
                  child: Opacity(
                    opacity: onToggleSeen == null ? 0.35 : 1,
                    child: _roundIcon(seen ? 'eye' : 'eye-off', seen),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _epRow(
    int n,
    RichDetail d, {
    required bool seen,
    ChapterDownloadState dlState = ChapterDownloadState.none,
  }) {
    final selecting = _episodeSelection.active;
    final bookmarked = chapterBookmarks.isBookmarked(_episodeWorkKey, n);
    final last = d.episodes != null && n == d.episodes;
    return _unitRow(
      tile: '$n',
      isFresh: _freshUnit == '$n',
      title: _unitTitles['$n'] != null
          ? 'الحلقة $n · ${_unitTitles['$n']}'
          : last
          ? 'الحلقة $n والأخيرة'
          : 'الحلقة $n',
      line: [
        if (d.duration != null) '${d.duration} دقيقة',
        if (_episodesArabic == true) 'ترجمة عربية',
        if (_episodesArabic == false) 'ترجمة بواسطة الإضافات',
        if (seen) 'مشاهد',
        if (bookmarked) 'علامة مرجعية',
        switch (dlState) {
          ChapterDownloadState.completed => 'منزّلة',
          ChapterDownloadState.active => 'تنزّل…',
          ChapterDownloadState.queued => 'في طابور التنزيل',
          ChapterDownloadState.failed => 'فشل التنزيل',
          ChapterDownloadState.none => null,
        },
      ].whereType<String>().join(' · '),
      seen: seen,
      selectionSelected: selecting ? _episodeSelection.contains(n) : null,
      onLongPress: () => setState(() {
        if (selecting) {
          _episodeSelection.toggle(n);
        } else {
          _episodeSelection.start(n);
        }
      }),
      onTap: selecting
          ? () => setState(() => _episodeSelection.toggle(n))
          : widget.onOpenPlayer == null
          ? null
          : () {
              // Variants travel inside PlayerArgs only; global state
              // leaked them into unrelated players.
              widget.onOpenPlayer!(
                PlayerArgs(
                  mediaId: _mediaId,
                  title: d.title,
                  episode: n,
                  cover: d.cover ?? widget.args?.cover,
                  altTitles: d.titleVariants,
                  // This screen already searched + listed the
                  // work; hand both to the player instead of
                  // making the watch button wait through them
                  // again. Numbers only from a complete listing
                  // containing the tapped episode — a partial
                  // (progressive) list still passes its hits, so
                  // only the listing fetch repeats, not the search.
                  resolvedHits: _listing?.hits ?? const [],
                  resolvedEpisodes:
                      (_listing != null &&
                          _listing!.complete &&
                          _listing!.numbers.contains(n))
                      ? _listing!.numbers
                      : const [],
                ),
              );
            },
      onComment: _mediaId == null ? null : () => _openComments('$n'),
      onToggleSeen: _mediaId == null
          ? null
          : () {
              _markNegativeKeyTouched();
              historyStore.setWatched(
                _mediaId!,
                n,
                !seen,
                title: d.title,
                genres: d.genres,
              );
            },
    );
  }

  Widget _chapterRow(
    Chapter c, {
    required bool seen,
    required ChapterDownloadState dlState,
  }) {
    final n = num.tryParse(c.number) ?? 0;
    final selecting = _chapterSelection.active;
    final bookmarked = chapterBookmarks.isBookmarked(_chapterWorkKey, n);
    return _unitRow(
      tile: c.number,
      isFresh: _freshUnit == c.number,
      title: c.displayTitle.isNotEmpty
          ? 'الفصل ${c.number} · ${c.displayTitle}'
          : _unitTitles[c.number] != null
          ? 'الفصل ${c.number} · ${_unitTitles[c.number]}'
          : 'الفصل ${c.number}',
      line: [
        'ترجمة عربية',
        if (seen) 'مقروء',
        if (bookmarked) 'علامة مرجعية',
        switch (dlState) {
          ChapterDownloadState.completed => 'منزّل',
          ChapterDownloadState.active => 'ينزّل…',
          ChapterDownloadState.queued => 'في طابور التنزيل',
          ChapterDownloadState.failed => 'فشل التنزيل',
          ChapterDownloadState.none => null,
        },
      ].whereType<String>().join(' · '),
      seen: seen,
      selectionSelected: selecting ? _chapterSelection.contains(c) : null,
      onLongPress: () => setState(() {
        if (selecting) {
          _chapterSelection.toggle(c);
        } else {
          _chapterSelection.start(c);
        }
      }),
      onTap: selecting
          ? () => setState(() => _chapterSelection.toggle(c))
          : widget.onOpenReader == null
          ? null
          : () => widget.onOpenReader!(
              ReaderArgs(
                mediaId: _mediaId,
                title: _title,
                chapter: n,
                chapterId: c.id,
                cover: _detail?.cover ?? widget.args?.cover,
                country: _detail?.country ?? widget.args?.country,
                format: _detail?.format,
                altTitles: _detail?.titleVariants ?? const [],
                // Hand the reader the chapter list this page already
                // resolved, so opening a chapter goes straight to its
                // pages instead of re-searching the title and
                // re-fetching the whole list (same fix as episodes).
                resolvedChapters: _chapters,
              ),
            ),
      onComment: _mediaId == null ? null : () => _openComments(c.number),
      onToggleSeen: _mediaId == null
          ? null
          : () {
              _markNegativeKeyTouched();
              historyStore.setRead(
                _mediaId!,
                n,
                !seen,
                title: _title,
                genres: _detail?.genres ?? const [],
              );
            },
    );
  }

  // ------------------------------------------------ chapter multi-select

  List<Chapter> get _selectedChapters =>
      _chapterSelection.selectedIn(_chapters);

  List<num> get _selectedNumbers => [
    for (final c in _selectedChapters) ?num.tryParse(c.number),
  ];

  int get _selectedDownloadedCount => _selectedNumbers
      .where(
        (n) =>
            chapterDownloadState(
              downloadEngine,
              _title,
              n,
              mediaId: _mediaId,
            ) ==
            ChapterDownloadState.completed,
      )
      .length;

  bool get _selectedAllBookmarked {
    final numbers = _selectedNumbers;
    return numbers.isNotEmpty &&
        numbers.every((n) => chapterBookmarks.isBookmarked(_chapterWorkKey, n));
  }

  List<int> get _selectedEpisodes => _episodeSelection.selectedIn(_episodes);

  int get _selectedEpisodeDownloadedCount => _selectedEpisodes
      .where(
        (n) =>
            episodeDownloadState(
              downloadEngine,
              _title,
              n,
              mediaId: _mediaId,
            ) ==
            ChapterDownloadState.completed,
      )
      .length;

  bool get _selectedEpisodesAllBookmarked {
    final numbers = _selectedEpisodes;
    return numbers.isNotEmpty &&
        numbers.every((n) => chapterBookmarks.isBookmarked(_episodeWorkKey, n));
  }

  void _showSelectToast(String message, {Future<void> Function()? undo}) {
    _selectToastTimer?.cancel();
    setState(() => _selectToast = (message: message, undo: undo));
    _selectToastTimer = Timer(Duration(seconds: undo == null ? 4 : 6), () {
      if (mounted) setState(() => _selectToast = null);
    });
  }

  Widget _selectionBar() {
    return Positioned(
      left: 14,
      right: 14,
      // Mia + bottom bar hide during selection (shell gate), so
      // the panel owns the bottom edge and covers no rows beyond
      // the list's own bottom spacer.
      bottom: MediaQuery.paddingOf(context).bottom + 14,
      child: AnivioSelectionGate(
        child: _manga
            ? ChapterSelectionBar(
                count: _chapterSelection.count,
                downloadedCount: _selectedDownloadedCount,
                allBookmarked: _selectedAllBookmarked,
                onClose: () => setState(() => _chapterSelection.exit()),
                onSelectAll: () => setState(
                  () => _chapterSelection.selectAll(_visibleChapters()),
                ),
                onRange: () => setState(() => _selectSheet = 'range'),
                onInvert: () => setState(
                  () => _chapterSelection.invert(_visibleChapters()),
                ),
                onUnreadOnly: () => setState(
                  () => _chapterSelection.selectUnread(
                    _visibleChapters(),
                    _readChapterNumbers(),
                  ),
                ),
                onMarkRead: () => _bulkMarkRead(true),
                onMarkUnread: () => _bulkMarkRead(false),
                onDownload: _bulkDownload,
                onBookmark: _bulkBookmark,
                onDeleteDownloads: () =>
                    setState(() => _selectSheet = 'deleteDownloads'),
              )
            : ChapterSelectionBar(
                count: _episodeSelection.count,
                downloadedCount: _selectedEpisodeDownloadedCount,
                allBookmarked: _selectedEpisodesAllBookmarked,
                unseenChipLabel: 'غير المشاهد',
                seenActionLabel: 'مشاهد',
                unseenActionLabel: 'غير مشاهد',
                onClose: () => setState(() => _episodeSelection.exit()),
                onSelectAll: () => setState(
                  () => _episodeSelection.selectAll(_visibleEpisodes()),
                ),
                onRange: () => setState(() => _selectSheet = 'range'),
                onInvert: () => setState(
                  () => _episodeSelection.invert(_visibleEpisodes()),
                ),
                onUnreadOnly: () => setState(
                  () => _episodeSelection.selectUnwatched(
                    _visibleEpisodes(),
                    _watchedEpisodeNumbers(),
                  ),
                ),
                onMarkRead: () => _bulkMarkWatched(true),
                onMarkUnread: () => _bulkMarkWatched(false),
                onDownload: _bulkDownloadEpisodes,
                onBookmark: _bulkBookmarkEpisodes,
                onDeleteDownloads: () =>
                    setState(() => _selectSheet = 'deleteDownloads'),
              ),
      ),
    );
  }

  Widget _selectToastView() {
    final toast = _selectToast!;
    return Positioned(
      left: 18,
      right: 18,
      bottom:
          MediaQuery.paddingOf(context).bottom + (_selectionActive ? 288 : 24),
      child: Center(
        child: toast.undo == null
            ? Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: anivioTone(0xF20C0C10),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: anivioTone(0x24FFFFFF)),
                ),
                child: Text(
                  toast.message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s13_5,
                    fontWeight: FontWeight.w800,
                    color: anivioTone(0xFFF5F5F7),
                  ),
                ),
              )
            : ChapterUndoToast(
                message: toast.message,
                onUndo: () {
                  final undo = toast.undo!;
                  _selectToastTimer?.cancel();
                  setState(() => _selectToast = null);
                  unawaited(undo());
                },
              ),
      ),
    );
  }

  Widget _selectSheetView() {
    return Positioned.fill(
      child: switch (_selectSheet) {
        'range' => ChapterRangeSheet(
          unitNoun: _manga ? 'فصل' : 'حلقة',
          unitPlural: _manga ? 'الفصول' : 'الحلقات',
          onRange: (from, to) {
            // Range names units by number across the whole list;
            // on a hit the filter resets so every pick is visible.
            final matched = _manga
                ? _chapterSelection.selectRange(_chapters, from, to)
                : _episodeSelection.selectRange(_episodes, from, to);
            if (matched > 0) setState(() => _epFilter = 0);
            return matched;
          },
          onClose: () => setState(() => _selectSheet = ''),
        ),
        'queue' => BulkDownloadQueueSheet(
          engine: downloadEngine,
          title: _title,
          mediaId: _mediaId,
          downloader: _manga ? _bulkDownloader : _bulkEpisodeDownloader,
          kind: _manga ? DownloadKind.chapter : DownloadKind.episode,
          unitNoun: _manga ? 'فصل' : 'حلقة',
          preparingLabel: _manga ? 'جارٍ تجهيز الفصول…' : 'جارٍ تجهيز الحلقات…',
          onClose: () => setState(() => _selectSheet = ''),
        ),
        _ => ChapterDeleteDownloadsSheet(
          count: _manga
              ? _selectedDownloadedCount
              : _selectedEpisodeDownloadedCount,
          unitNoun: _manga ? 'فصل' : 'حلقة',
          seenNoun: _manga ? 'مقروءاً' : 'مشاهداً',
          onConfirmed: _manga
              ? _bulkDeleteDownloads
              : _bulkDeleteEpisodeDownloads,
          onClose: () => setState(() => _selectSheet = ''),
        ),
      },
    );
  }

  Future<void> _bulkMarkRead(bool seen) async {
    final id = _mediaId;
    final numbers = _selectedNumbers;
    if (id == null || numbers.isEmpty) {
      _showSelectToast('تعليم الفصول يحتاج عملاً معروفاً');
      return;
    }
    _markNegativeKeyTouched();
    final undo = await historyStore.setReadBulk(
      id,
      numbers,
      seen,
      title: _title,
      genres: _detail?.genres ?? const [],
    );
    if (!mounted) return;
    _showSelectToast(
      seen
          ? 'تعليم ${numbers.length} فصل كمقروء'
          : 'إلغاء تعليم ${numbers.length} فصل كمقروء',
      undo: () => historyStore.undoReadBulk(undo),
    );
  }

  Future<void> _bulkBookmark() async {
    final numbers = _selectedNumbers;
    if (numbers.isEmpty) return;
    final bookmarked = !_selectedAllBookmarked;
    final before = await chapterBookmarks.setBulk(
      _chapterWorkKey,
      numbers,
      bookmarked,
    );
    if (!mounted) return;
    _showSelectToast(
      bookmarked
          ? 'أُضيفت علامة إلى ${numbers.length} فصل'
          : 'أُزيلت العلامة من ${numbers.length} فصل',
      undo: () => chapterBookmarks.restore(_chapterWorkKey, numbers, before),
    );
  }

  Future<void> _bulkDownload() async {
    final chapters = _selectedChapters;
    if (chapters.isEmpty || _bulkDownloader.preparing) {
      if (_bulkDownloader.preparing) {
        setState(() => _selectSheet = 'queue');
      }
      return;
    }
    setState(() => _selectSheet = 'queue');
    final result = await _bulkDownloader.start(
      engine: downloadEngine,
      title: _title,
      poster: _detail?.cover ?? widget.args?.cover ?? '',
      mediaId: _mediaId,
      chapters: chapters,
      fetchPages: (c) =>
          mangaRepo.pages(c.id, title: _title, chapterNumber: c.number),
    );
    if (!mounted) return;
    _showSelectToast(
      [
        if (result.queued > 0) 'في طابور التنزيل: ${result.queued} فصل',
        if (result.already > 0) 'منزّلة أو بالطابور أصلاً: ${result.already}',
        if (result.failed > 0) 'تعذّر تجهيز: ${result.failed}',
        if (result.remaining > 0) 'ما تجهّز: ${result.remaining}',
      ].join(' · '),
    );
  }

  void _bulkDeleteDownloads() {
    var deleted = 0;
    for (final n in _selectedNumbers) {
      final item = chapterDownloadItem(
        downloadEngine,
        _title,
        n,
        mediaId: _mediaId,
      );
      if (item != null && downloadEngine.completed.contains(item)) {
        downloadEngine.deleteCompleted(item.id);
        deleted++;
      }
    }
    setState(() => _selectSheet = '');
    _showSelectToast('انحذفت تنزيلات $deleted فصل من جهازك');
  }

  Future<void> _bulkMarkWatched(bool seen) async {
    final id = _mediaId;
    final numbers = _selectedEpisodes;
    if (id == null || numbers.isEmpty) {
      _showSelectToast('تعليم الحلقات يحتاج عملاً معروفاً');
      return;
    }
    _markNegativeKeyTouched();
    final undo = await historyStore.setWatchedBulk(
      id,
      numbers,
      seen,
      title: _title,
      genres: _detail?.genres ?? const [],
    );
    if (!mounted) return;
    _showSelectToast(
      seen
          ? 'تعليم ${numbers.length} حلقة كمشاهدة'
          : 'إلغاء تعليم ${numbers.length} حلقة كمشاهدة',
      undo: () => historyStore.undoWatchedBulk(undo),
    );
  }

  Future<void> _bulkBookmarkEpisodes() async {
    final numbers = _selectedEpisodes;
    if (numbers.isEmpty) return;
    final bookmarked = !_selectedEpisodesAllBookmarked;
    final before = await chapterBookmarks.setBulk(
      _episodeWorkKey,
      numbers,
      bookmarked,
    );
    if (!mounted) return;
    _showSelectToast(
      bookmarked
          ? 'أُضيفت علامة إلى ${numbers.length} حلقة'
          : 'أُزيلت العلامة من ${numbers.length} حلقة',
      undo: () => chapterBookmarks.restore(_episodeWorkKey, numbers, before),
    );
  }

  /// Bulk episode download: resolve each episode through the same
  /// Arabic-first source the player uses, pick the download variant
  /// exactly like the player's download button, and preserve Arabic
  /// subtitles (hardsub, or the variant's soft Arabic track saved
  /// beside the file). No Arabic-preserving copy = counted failed,
  /// never a raw file. Addon-only episodes resolve in the player;
  /// here they fail honestly instead of downloading raw video.
  Future<void> _bulkDownloadEpisodes() async {
    final episodes = _selectedEpisodes;
    if (episodes.isEmpty || _bulkEpisodeDownloader.preparing) {
      if (_bulkEpisodeDownloader.preparing) {
        setState(() => _selectSheet = 'queue');
      }
      return;
    }
    setState(() => _selectSheet = 'queue');
    final source = ArabicFirstStreamSource(
      title: _title,
      altTitle: _detail?.titleVariants.firstOrNull,
      altTitles: _detail?.titleVariants ?? const [],
      presetHits: _listing?.hits ?? const [],
      presetEpisodes: (_listing != null && _listing!.complete)
          ? _listing!.numbers
          : const [],
      backend: backendClient,
    );
    List<Episode>? resolved;
    Future<EpisodeDownloadRequest?> resolve(int number) async {
      resolved ??= await source
          .episodes(_title)
          .timeout(const Duration(seconds: 95));
      Episode? episode;
      for (final e in resolved!) {
        if (e.number == number) episode = e;
      }
      if (episode == null) return null;
      final variants = await source
          .streams(episode)
          .timeout(const Duration(seconds: 95));
      final pick = playerDownloadVariant(
        variants,
        wantQuality: downloadEngine.settings.quality,
      );
      if (pick == null) return null;
      String? subtitleSrt;
      if (!pick.hardsub) {
        for (final t in pick.subtitles) {
          if (t.lang != 'ar') continue;
          try {
            final srt = await t.loadSrt().timeout(const Duration(seconds: 30));
            if (containsArabic(srt)) subtitleSrt = srt;
          } catch (_) {}
          if (subtitleSrt != null) break;
        }
        if (subtitleSrt == null) return null;
      }
      return (
        url: pick.url,
        headers: pick.headers,
        quality: pick.qualityKey == 'auto' ? null : pick.qualityKey,
        hardsub: pick.hardsub,
        subtitleSrt: subtitleSrt,
        masterUrl: pick.masterUrl,
      );
    }

    final result = await _bulkEpisodeDownloader.start(
      engine: downloadEngine,
      title: _title,
      poster: _detail?.cover ?? widget.args?.cover ?? '',
      mediaId: _mediaId,
      episodes: episodes,
      resolve: resolve,
    );
    if (!mounted) return;
    _showSelectToast(
      [
        if (result.queued > 0) 'في طابور التنزيل: ${result.queued} حلقة',
        if (result.already > 0) 'منزّلة أو بالطابور أصلاً: ${result.already}',
        if (result.failed > 0) 'تعذّر تجهيز: ${result.failed}',
        if (result.remaining > 0) 'ما تجهّز: ${result.remaining}',
      ].join(' · '),
    );
  }

  void _bulkDeleteEpisodeDownloads() {
    var deleted = 0;
    for (final n in _selectedEpisodes) {
      final item = episodeDownloadItem(
        downloadEngine,
        _title,
        n,
        mediaId: _mediaId,
      );
      if (item != null && downloadEngine.completed.contains(item)) {
        downloadEngine.deleteCompleted(item.id);
        deleted++;
      }
    }
    setState(() => _selectSheet = '');
    _showSelectToast('انحذفت تنزيلات $deleted حلقة من جهازك');
  }

  /// The statistics tab: AniList's vote bars and user-list donut.
  Widget _statsPanel() {
    final d = _detail!;
    final buckets = [
      for (var score = 10; score <= 100; score += 10)
        d.scoreDistribution[score] ?? 0,
    ];
    final maxBucket = buckets.fold(0, math.max);
    final slices = _slices(d);
    final total = slices.fold(0, (a, s) => a + s.count);
    // One reveal ticker drives bars + donut + count-ups together
    // (crafted, 60fps) instead of a ticker per element.
    return _StatsReveal(
      builder: (t) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _h('توزيع التقييمات'),
          if (d.voteCount == 0)
            const StatePanel(icon: 'chart-pie', title: 'لا أصوات بعد')
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
              child: Column(
                children: [
                  SizedBox(
                    height: 168,
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (var i = 0; i < buckets.length; i++) ...[
                            if (i > 0) const SizedBox(width: 7),
                            Expanded(
                              child: _bar(
                                i,
                                (maxBucket == 0
                                        ? 0
                                        : buckets[i] / maxBucket * 100) *
                                    Interval(
                                      i * 0.04,
                                      0.55 + i * 0.04,
                                      curve: Curves.easeOutCubic,
                                    ).transform(t),
                                buckets[i] == maxBucket && maxBucket > 0,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 13),
                  Text(
                    'أغلب الأصوات عند تقييم ${buckets.indexOf(maxBucket) + 1}/10 · إجمالي ${thousands((d.voteCount * t).round())} صوت',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13,
                      fontWeight: FontWeight.w700,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
              ),
            ),
          _h('قوائم المستخدمين'),
          if (total == 0)
            const StatePanel(icon: 'users', title: 'لا بيانات قوائم بعد')
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 6, 2, 4),
              child: Column(
                children: [
                  SizedBox(
                    width: 196,
                    height: 196,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        CustomPaint(
                          size: const Size(196, 196),
                          painter: _DonutPainter(
                            slices: slices,
                            total: total,
                            progress: Interval(
                              0.15,
                              1,
                              curve: Curves.easeOutCubic,
                            ).transform(t),
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              thousands((total * t).round()),
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontFamily: AnivioType.latinFace,
                                fontSize: AnivioType.s21,
                                fontWeight: FontWeight.w800,
                                color: AnivioColour.ink,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'إجمالي القوائم',
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: AnivioType.s12,
                                fontWeight: FontWeight.w800,
                                color: AnivioColour.muted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  for (final s in slices)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: _hairline)),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: s.colour,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            s.label,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s13_5,
                              fontWeight: FontWeight.w800,
                              color: anivioTone(0xFFE3DFE5),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            thousands((s.count * t).round()),
                            textDirection: TextDirection.ltr,
                            style: TextStyle(
                              fontFamily: AnivioType.latinFace,
                              fontSize: AnivioType.s13_5,
                              fontWeight: FontWeight.w800,
                              color: AnivioColour.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  List<_Slice> _slices(RichDetail d) {
    final defs = <(String, String, Color)>[
      ('COMPLETED', 'أكملوها', anivioTone(0xFFE11D48)),
      ('CURRENT', 'يتابعونها حالياً', anivioTone(0xFFFB923C)),
      ('PLANNING', 'يخططون لها', anivioTone(0xFFFACC15)),
      ('DROPPED', 'تركوها', anivioTone(0xFF38BDF8)),
      ('PAUSED', 'موقوفة مؤقتاً', anivioTone(0xFFA78BFA)),
      ('REPEATING', 'يعيدونها', anivioTone(0xFF64748B)),
    ];
    return [
      for (final def in defs)
        if ((d.statusDistribution[def.$1] ?? 0) > 0)
          _Slice(def.$3, def.$2, d.statusDistribution[def.$1]!),
    ];
  }

  /// .d-bar: one vote column, the tallest highlighted.
  Widget _bar(int i, double heightPercent, bool top) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: FractionallySizedBox(
              heightFactor: (heightPercent / 100).clamp(0.0, 1.0),
              child: Container(
                width: 24,
                decoration: BoxDecoration(
                  color: top ? AnivioColour.accent : anivioTone(0x73E11D48),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(7),
                    topRight: Radius.circular(7),
                    bottomLeft: Radius.circular(3),
                    bottomRight: Radius.circular(3),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '${i + 1}',
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontFamily: AnivioType.latinFace,
            fontSize: AnivioType.s12,
            fontWeight: top ? FontWeight.w800 : FontWeight.w700,
            color: top ? anivioWhiteInDark : AnivioColour.muted,
          ),
        ),
      ],
    );
  }

  /// The characters and staff tab.
  Widget _charsPanel() {
    final d = _detail!;
    final main = [
      for (final c in d.characters)
        if (c.role == 'MAIN') c,
    ];
    final support = [
      for (final c in d.characters)
        if (c.role != 'MAIN') c,
    ];
    if (d.characters.isEmpty && d.staff.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _h('الشخصيات والطاقم'),
          const StatePanel(icon: 'users', title: 'لا بيانات شخصيات بعد'),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (main.isNotEmpty) ...[
          _h('الشخصيات الرئيسية'),
          _charGrid(main, _mainExpanded),
          if (main.length > 4)
            _showAll(_mainExpanded, (v) => setState(() => _mainExpanded = v)),
        ],
        if (support.isNotEmpty) ...[
          _h('الشخصيات المساعدة'),
          _charGrid(support, _supportExpanded),
          if (support.length > 4)
            _showAll(
              _supportExpanded,
              (v) => setState(() => _supportExpanded = v),
            ),
        ],
        if (d.staff.isNotEmpty) ...[
          _h('طاقم العمل'),
          _staffGrid(d.staff),
          if (d.staff.length > 3)
            _showAll(_staffExpanded, (v) => setState(() => _staffExpanded = v)),
        ],
      ],
    );
  }

  /// .d-char-grid: four columns, gap 12; portrait 4/5 radius 16, name
  /// under it, voice actor under the name when AniList lists one.
  Widget _charGrid(List<CharacterInfo> chars, bool expanded) {
    final shown = expanded ? chars : chars.take(4).toList();
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final w = (box.maxWidth - gap * 3) / 4;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final c in shown)
              SizedBox(
                width: w,
                child: Column(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: AspectRatio(
                        aspectRatio: 4 / 5,
                        child: CoverImage(c.image ?? '', decodeWidth: 160),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      c.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: AnivioType.s11,
                        fontWeight: FontWeight.w700,
                        height: 1.4,
                        color: anivioTone(0xFFE3DFE5),
                      ),
                    ),
                    if (c.voiceActor != null)
                      Text(
                        c.voiceActor!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          fontFamily: AnivioType.latinFace,
                          fontSize: AnivioType.s10_5,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                          color: AnivioColour.faint,
                        ),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  /// .d-staff-grid: three columns; initials disc, name, role.
  Widget _staffGrid(List<StaffInfo> staff) {
    final shown = _staffExpanded ? staff : staff.take(3).toList();
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 12.0;
        final w = (box.maxWidth - gap * 2) / 3;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final p in shown)
              SizedBox(
                width: w,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(7, 6, 7, 4),
                  child: Column(
                    children: [
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AnivioColour.accent,
                          border: Border.fromBorderSide(
                            BorderSide(color: anivioTone(0x73FFFFFF), width: 1),
                          ),
                        ),
                        child: ClipOval(
                          child: p.image == null
                              ? Center(
                                  child: Text(
                                    _initials(p.name),
                                    textDirection: TextDirection.ltr,
                                    style: TextStyle(
                                      fontFamily: AnivioType.latinFace,
                                      fontSize: AnivioType.s16,
                                      fontWeight: FontWeight.w800,
                                      color: anivioTone(0xFFFFFFFF),
                                    ),
                                  ),
                                )
                              : CoverImage(p.image!, decodeWidth: 160),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        p.name,
                        textAlign: TextAlign.center,
                        textDirection: TextDirection.ltr,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AnivioType.latinFace,
                          fontSize: AnivioType.s12,
                          fontWeight: FontWeight.w700,
                          height: 1.4,
                          color: AnivioColour.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _roleAr(p.role),
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s11_5,
                          fontWeight: FontWeight.w800,
                          color: AnivioColour.faint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+'));
    return [
      for (final part in parts.take(2))
        if (part.isNotEmpty) part[0].toUpperCase(),
    ].join();
  }

  String _roleAr(String role) => switch (role) {
    'Director' => 'الإخراج',
    'Original Creator' || 'Original Story' => 'القصة الأصلية',
    'Character Design' => 'تصميم الشخصيات',
    'Music' => 'الموسيقى',
    'Producer' => 'الإنتاج',
    'Script' || 'Screenplay' => 'السيناريو',
    'Animation Director' => 'إخراج التحريك',
    'Art Director' => 'الإخراج الفني',
    'Story & Art' => 'القصة والرسم',
    'Art' => 'الرسم',
    'Story' => 'القصة',
    _ => role,
  };

  /// Episode/chapter row icon: bare; seen reads accent.
  Widget _roundIcon(String name, bool on) {
    // Bare icon, no circle (no-cards preview); seen reads accent.
    return SizedBox(
      width: 38,
      height: 38,
      child: Center(
        child: AnivioIcon(
          name,
          size: 20,
          color: on ? AnivioColour.accent2 : AnivioColour.muted,
        ),
      ),
    );
  }

  /// Show-all: bare accent2 text, full width (no-cards preview).
  Widget _showAll(bool expanded, void Function(bool) onToggle) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: AnivioPressable(
        onTap: () => onToggle(!expanded),
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          alignment: Alignment.center,
          child: Text(
            expanded ? 'عرض أقل' : 'عرض الكل',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s13_5,
              fontWeight: FontWeight.w900,
              color: AnivioColour.accent2,
            ),
          ),
        ),
      ),
    );
  }

  // --- Sheets (rating, status, comments), design-system radius 28 ---

  void _openComments(String unit) {
    _commentGen++;
    setState(() {
      _sheet = _Sheet.comments;
      _commentUnit = unit;
      _commentList = null;
      _commentsFailed = false;
      _commentActionError = null;
      _commentPage = 0;
      _commentsMoreFailed = false;
      _commentsEnded = false;
    });
    _loadComments();
  }

  Future<void> _loadComments() async {
    final id = _mediaId;
    if (id == null) {
      // No work id at all: comments cannot key to this work. Say
      // so instead of loading forever. (Synthetic negative ids
      // key comments exactly like AniList ids.)
      if (mounted) setState(() => _commentsFailed = true);
      return;
    }
    final unit = _commentUnit;
    final gen = _commentGen;
    try {
      final list = await _comments.list(
        id,
        _manga ? 'chapter' : 'episode',
        unit,
      );
      if (!mounted || _commentUnit != unit || gen != _commentGen) return;
      setState(() {
        _commentList = list;
        _commentPage = 0;
        _commentsEnded = list.length < _commentsPer;
        _commentsFailed = false;
      });
    } catch (_) {
      if (mounted && gen == _commentGen) {
        setState(() => _commentsFailed = true);
      }
    }
  }

  /// Endless episode/chapter comments: next page on sheet scroll,
  /// deduped by id, honest end, retry footer on failure.
  Future<void> _loadMoreComments() async {
    final id = _mediaId;
    if (id == null ||
        _commentList == null ||
        _commentsMoreBusy ||
        _commentsEnded ||
        _commentsMoreFailed) {
      return;
    }
    final unit = _commentUnit;
    final gen = _commentGen;
    setState(() => _commentsMoreBusy = true);
    try {
      final more = await _comments.list(
        id,
        _manga ? 'chapter' : 'episode',
        unit,
        page: _commentPage + 1,
      );
      if (!mounted || _commentUnit != unit || gen != _commentGen) return;
      setState(() {
        _commentPage++;
        if (more.length < _commentsPer) _commentsEnded = true;
        final have = {for (final c in _commentList!) c.id};
        _commentList = [
          ..._commentList!,
          for (final c in more)
            if (have.add(c.id)) c,
        ];
      });
    } catch (_) {
      if (mounted && gen == _commentGen) {
        setState(() => _commentsMoreFailed = true);
      }
    } finally {
      if (mounted && gen == _commentGen) {
        setState(() => _commentsMoreBusy = false);
      }
    }
  }

  Future<void> _postComment() async {
    final id = _mediaId;
    final body = _commentDraft.text.trim();
    if (id == null || body.isEmpty || _posting) return;
    final unit = _commentUnit;
    final gen = _commentGen;
    _markNegativeKeyTouched();
    setState(() {
      _posting = true;
      _commentActionError = null;
    });
    try {
      await _comments.post(id, _manga ? 'chapter' : 'episode', unit, body);
      if (gen == _commentGen) _commentDraft.clear();
      if (gen == _commentGen) await _loadComments();
      unawaited(RewardsRepository.instance.earn(
          'comment', 'episode-comment:${DateTime.now().microsecondsSinceEpoch}'));
    } catch (e) {
      // The list stays; only the failed post is reported, and the
      // draft is kept so nothing typed is lost.
      if (mounted && gen == _commentGen) {
        setState(
          () => _commentActionError =
              moderationErrorAr(e) ?? 'ما تمّش نشر تعليقك، حاول مرة ثانية.',
        );
      }
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  /// Destructive confirmation sheet, above the comments sheet.
  Widget _confirmView() {
    final confirm = _confirm!;
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: () => setState(() => _confirm = null),
        scrimColor: anivioTone(0x9E000000),
        child: Container(
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            26 + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: anivioSheetFill(anivioTone(0xF018181E)),
            border: Border(top: BorderSide(color: anivioTone(0x1AFFFFFF))),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _sheetHandle(),
              const SizedBox(height: 16),
              _sheetTitle(confirm.title),
              const SizedBox(height: 10),
              Text(
                confirm.body,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s14_5,
                  height: 1.8,
                  color: AnivioColour.muted,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: GlassPillButton(
                      title: confirm.label,
                      prominent: true,
                      height: 50,
                      fontSize: 15,
                      onTap: () async {
                        setState(() => _confirm = null);
                        await confirm.run();
                      },
                      fallback: AnivioPressable(
                        semanticLabel: confirm.label,
                        onTap: () async {
                          setState(() => _confirm = null);
                          await confirm.run();
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 50),
                          decoration: BoxDecoration(
                            color: AnivioColour.accent,
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Center(
                            child: Text(
                              confirm.label,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: AnivioType.s15,
                                fontWeight: FontWeight.w900,
                                color: anivioTone(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: GlassPillButton(
                      title: 'إلغاء',
                      height: 50,
                      fontSize: 15,
                      onTap: () => setState(() => _confirm = null),
                      fallback: AnivioPressable(
                        semanticLabel: 'إلغاء',
                        onTap: () => setState(() => _confirm = null),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 50),
                          decoration: BoxDecoration(
                            color: rdPanel2,
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(color: rdSurfaceBorder),
                          ),
                          child: Center(
                            child: Text(
                              'إلغاء',
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: AnivioType.s15,
                                fontWeight: FontWeight.w900,
                                color: AnivioColour.ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sheetView() {
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: () => setState(() => _sheet = _Sheet.none),
        scrimColor: anivioTone(0x9E000000),
        child: Container(
          constraints: const BoxConstraints(maxHeight: 640),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            26 + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: anivioSheetFill(anivioTone(0xF018181E)),
            border: Border(top: BorderSide(color: anivioTone(0x1AFFFFFF))),
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (_sheet == _Sheet.comments &&
                  n.metrics.pixels >= n.metrics.maxScrollExtent - 400) {
                _loadMoreComments();
              }
              return false;
            },
            child: _sheetBody(),
          ),
        ),
      ),
    );
  }

  Widget _sheetHandle() => Center(
    child: Container(
      width: 42,
      height: 5,
      decoration: BoxDecoration(
        color: anivioTone(0x38FFFFFF),
        borderRadius: BorderRadius.circular(999),
      ),
    ),
  );

  Widget _sheetBody() {
    final comments = _commentList;
    // A long comment list builds lazily (SliverList.builder)
    // instead of every loaded row at once. Past 12 rows the list
    // already fills the sheet's 640 cap, so the scroll view
    // taking the full sheet height changes nothing on screen;
    // shorter lists keep the exact shrink-wrapped column below.
    // Pages load 20 at a time, so the switch never happens
    // mid-scroll: a first page under the threshold is also the
    // last page. The cache extent keeps the composer (footer)
    // alive a little past the viewport so scrolling up to read
    // does not drop its focus immediately.
    if (_sheet == _Sheet.comments && comments != null && comments.length > 12) {
      return CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        scrollCacheExtent: const ScrollCacheExtent.pixels(800),
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _sheetHandle(),
                const SizedBox(height: 16),
                _commentsHead(),
              ],
            ),
          ),
          SliverList.builder(
            itemCount: comments.length,
            itemBuilder: (context, i) => _commentRow(comments[i]),
          ),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _commentsMore(comments),
                const SizedBox(height: 14),
                _commentComposer(),
              ],
            ),
          ),
        ],
      );
    }
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetHandle(),
          const SizedBox(height: 16),
          switch (_sheet) {
            _Sheet.rating => _ratingSheet(),
            _Sheet.status => _statusSheet(),
            _Sheet.comments => _commentsSheet(),
            _Sheet.none => const SizedBox.shrink(),
          },
        ],
      ),
    );
  }

  Widget _sheetTitle(String title) => Text(
    title,
    style: TextStyle(
      fontFamily: AnivioType.arabicFace,
      fontSize: AnivioType.s18,
      fontWeight: FontWeight.w900,
      color: AnivioColour.ink,
    ),
  );

  Widget _ratingSheet() {
    final rating = _rating;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sheetTitle('قيّم هذا العمل'),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var score = 1; score <= 10; score++)
              SizedBox(
                width: 52,
                height: 52,
                child: GlassChip(
                  label: '$score',
                  on: rating == score,
                  height: 52,
                  circle: true,
                  onTap: () {
                    if (_mediaId == null) return;
                    _markNegativeKeyTouched();
                    historyStore.setRating(_mediaId!, score);
                    setState(() => _sheet = _Sheet.none);
                  },
                ),
              ),
          ],
        ),
        if (rating != null) ...[
          const SizedBox(height: 14),
          AnivioPressable(
            onTap: () {
              _markNegativeKeyTouched();
              historyStore.setRating(_mediaId!, null);
              setState(() => _sheet = _Sheet.none);
            },
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 50),
              decoration: BoxDecoration(
                color: rdPanel2,
                borderRadius: BorderRadius.circular(15),
                border: Border.all(color: rdSurfaceBorder),
              ),
              child: Center(
                child: Text(
                  'إزالة تقييمي',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s15,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.muted,
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _statusSheet() {
    final current = _entry?.status;
    final statuses = MyList.statusesFor(manga: _manga);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sheetTitle('حالة العمل في مكتبتك'),
        const SizedBox(height: 14),
        for (final status in statuses) ...[
          AnivioPressable(
            onTap: () => _setStatus(status),
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 54),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: current == status ? anivioTone(0x24E11D48) : rdPanel2,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: current == status
                      ? anivioTone(0x80E11D48)
                      : rdSurfaceBorder,
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      statusAr(status, manga: _manga),
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s15,
                        fontWeight: FontWeight.w900,
                        color: AnivioColour.ink,
                      ),
                    ),
                  ),
                  if (current == status)
                    AnivioIcon('check', size: 19, color: AnivioColour.accent2),
                ],
              ),
            ),
          ),
          const SizedBox(height: 9),
        ],
        if (current != null)
          AnivioPressable(
            onTap: () => setState(
              () => _confirm = (
                title: 'إزالة من مكتبتك؟',
                body:
                    'بينحذف العمل من مكتبتك بحالته الحالية «${statusAr(current, manga: _manga)}». تقدمك يبقى مسجل.',
                label: 'إزالة',
                run: () => _setStatus(null),
              ),
            ),
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 54),
              decoration: BoxDecoration(
                color: rdPanel2,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: rdSurfaceBorder),
              ),
              child: Center(
                child: Text(
                  'إزالة من مكتبتي',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s15,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.accent2,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _commentsSheet() {
    final list = _commentList;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _commentsHead(),
        if (list != null && list.isNotEmpty) ...[
          for (final c in list) _commentRow(c),
          _commentsMore(list),
        ],
        const SizedBox(height: 14),
        _commentComposer(),
      ],
    );
  }

  /// Comments title plus the failed/loading/empty state, shared
  /// by the column sheet and the lazy sliver sheet.
  Widget _commentsHead() {
    final list = _commentList;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sheetTitle('تعليقات ${_manga ? 'الفصل' : 'الحلقة'} $_commentUnit'),
        const SizedBox(height: 14),
        if (_commentActionError != null) ...[
          Text(
            _commentActionError!,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s13_5,
              fontWeight: FontWeight.w800,
              color: AnivioColour.accent2,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (_commentsFailed)
          StatePanel.error(
            onRetry: () {
              setState(() => _commentsFailed = false);
              _loadComments();
            },
          )
        else if (list == null)
          const SakuraLoading(size: 52, minHeight: 140)
        else if (list.isEmpty)
          Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Text(
              'لا تعليقات بعد — كن أول من يعلّق.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s13_5,
                color: AnivioColour.muted,
              ),
            ),
          ),
      ],
    );
  }

  /// Load-more footer under the comment rows.
  Widget _commentsMore(List<EpisodeComment> list) {
    if (_commentsMoreFailed) {
      return StatePanel.error(
        onRetry: () {
          setState(() => _commentsMoreFailed = false);
          _loadMoreComments();
        },
      );
    }
    if (_commentsMoreBusy) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Center(
          child: SakuraLoading.inline(size: 24, label: 'جارٍ تحميل المزيد…'),
        ),
      );
    }
    if (_commentsEnded && list.isNotEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('وصلت لآخر التعليقات', textAlign: TextAlign.center),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _commentComposer() {
    if (!_comments.signedIn) {
      return StatePanel(
        icon: 'lock',
        title: 'سجّل دخولك عشان تعلّق',
        body: 'التعليقات مربوطة بحسابك في Anivio.',
        actionLabel: widget.onOpenLogin == null ? null : 'تسجيل الدخول',
        onAction: widget.onOpenLogin == null
            ? null
            : () {
                setState(() => _sheet = _Sheet.none);
                widget.onOpenLogin!();
              },
      );
    }
    return Row(
      children: [
        Expanded(
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(horizontal: 15),
            decoration: BoxDecoration(
              color: rdPanel2,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: rdSurfaceBorder),
            ),
            alignment: Alignment.center,
            child: AnivioAutoDirection(
              controller: _commentDraft,
              child: TextField(
                controller: _commentDraft,
                maxLength: 1000,
                buildCounter: (
                  _, {
                  required currentLength,
                  required isFocused,
                  maxLength,
                }) => null,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _postComment(),
                cursorColor: AnivioColour.accent2,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s14_5,
                  color: AnivioColour.ink,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: 'اكتب تعليقك…',
                  hintStyle: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s14_5,
                    color: AnivioColour.faint,
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        AnivioPressable(
          onTap: _posting ? null : _postComment,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: AnivioColour.accent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Center(
              child: AnivioIcon(
                'send',
                size: 20,
                color: anivioTone(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _commentRow(EpisodeComment c) {
    final mine = c.userId == _comments.me && c.userId.isNotEmpty;
    final name = c.username.trim().isEmpty ? 'مستخدم' : c.username;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: CosmeticsBuilder(
                  userId: c.userId,
                  builder: (cosmetics) => Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s13_5,
                            fontWeight: FontWeight.w900,
                            color: cosmetics.nameColour ?? AnivioColour.ink,
                          ),
                        ),
                      ),
                      if (cosmetics.title != null) ...[
                        const SizedBox(width: 6),
                        TitleBadge(cosmetics.title!, small: true),
                      ],
                    ],
                  ),
                ),
              ),
              Text(
                relativeTimeAr(c.createdAt),
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s11_5,
                  fontWeight: FontWeight.w700,
                  color: AnivioColour.faint,
                ),
              ),
              if (!mine)
                AdminShieldButton(
                  source: adminRepo,
                  size: 32,
                  iconSize: 16,
                  onTap: () => showAdminSheet(
                    context,
                    source: adminRepo,
                    targetUserId: c.userId,
                    targetName: name,
                    deleteKind: 'episode_comment',
                    deleteId: c.id,
                    deleteLabel: 'حذف التعليق',
                    onDeleted: () {
                      if (!mounted) return;
                      setState(() {
                        _commentList = [
                          for (final x
                              in _commentList ?? const <EpisodeComment>[])
                            if (x.id != c.id) x,
                        ];
                      });
                    },
                    onMessage: (message) {
                      if (mounted) {
                        setState(() => _commentActionError = message);
                      }
                    },
                  ),
                ),
              if (mine) ...[
                const SizedBox(width: 8),
                AnivioPressable(
                  semanticLabel: 'حذف تعليقي',
                  expandHitTarget: true,
                  onTap: () => setState(
                    () => _confirm = (
                      title: 'حذف التعليق؟',
                      body: 'بينحذف تعليقك هذا نهائياً: «${c.body}»',
                      label: 'حذف',
                      run: () async {
                        final gen = _commentGen;
                        try {
                          await _comments.remove(c.id);
                          if (gen == _commentGen) await _loadComments();
                        } catch (_) {
                          if (mounted && gen == _commentGen) {
                            setState(
                              () => _commentActionError =
                                  'ما تمّش حذف التعليق، حاول مرة ثانية.',
                            );
                          }
                        }
                      },
                    ),
                  ),
                  child: AnivioIcon(
                    'trash-2',
                    size: 16,
                    color: AnivioColour.faint,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          Text(
            c.body,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s14,
              height: 1.8,
              color: anivioTone(0xFFE3DFE5),
            ),
          ),
        ],
      ),
    );
  }
}

/// First-view chart reveal, same quality/timing as the profile
/// stats (1600ms ease, starts when scrolled into view, instant
/// under reduced motion): bars grow, the donut sweeps, numbers
/// count up.
class _StatsReveal extends StatefulWidget {
  const _StatsReveal({required this.builder});
  final Widget Function(double t) builder;

  @override
  State<_StatsReveal> createState() => _StatsRevealState();
}

class _StatsRevealState extends State<_StatsReveal> {
  final GlobalKey _key = GlobalKey();
  bool _on = false;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return widget.builder(1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_on || !mounted) return;
      final box = _key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top < MediaQuery.of(context).size.height - 24) {
        setState(() => _on = true);
      }
    });
    return KeyedSubtree(
      key: _key,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: _on ? 1.0 : 0.0),
        duration: const Duration(milliseconds: 1600),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => widget.builder(t),
      ),
    );
  }
}

/// The user-list donut: one stroked circle per slice, each dash-arc separated by
/// the reference's own 1.5px gap.
class _DonutPainter extends CustomPainter {
  const _DonutPainter({
    required this.slices,
    required this.total,
    this.progress = 1,
  });

  final List<_Slice> slices;
  final int total;

  /// 0..1 sweep reveal, like the profile stats donut.
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 21.0;
    final r = (size.shortestSide - stroke) / 2;
    final centre = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: centre, radius: r);
    final circ = 2 * math.pi * r;
    var offset = 0.0;
    for (final s in slices) {
      final len = s.count / total * circ;
      final arc = math.max(len * progress - 1.5, 0.0);
      final paint = Paint()
        ..color = s.colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt
        ..isAntiAlias = true;
      canvas.drawArc(rect, (offset / r) - math.pi / 2, arc / r, false, paint);
      offset += len;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.total != total || old.slices != slices || old.progress != progress;
}

/// Favourite heart with clear feedback: adding pops the heart,
/// fills it crimson and bursts six sakura petals; removing shrinks
/// it back. Previously the fill flipped silently (Hamza's video).
class _AnimatedHeart extends StatefulWidget {
  const _AnimatedHeart({required this.filled});
  final bool filled;
  @override
  State<_AnimatedHeart> createState() => _AnimatedHeartState();
}

class _AnimatedHeartState extends State<_AnimatedHeart>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  @override
  void didUpdateWidget(_AnimatedHeart old) {
    super.didUpdateWidget(old);
    if (widget.filled && !old.filled) _c.forward(from: 0);
    if (!widget.filled && old.filled) _c.reverse(from: 1);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 42,
      height: 42,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = _c.value;
          final pop = 1 + 0.5 * math.sin(math.pi * t.clamp(0.0, 1.0));
          return Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              if (t > 0 && t < 1)
                for (var i = 0; i < 6; i++)
                  Transform.translate(
                    offset: Offset(
                      math.cos(i * math.pi / 3) * 20 * t,
                      math.sin(i * math.pi / 3) * 20 * t - 4 * t,
                    ),
                    child: Opacity(
                      opacity: (1 - t).clamp(0.0, 1.0),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Color(0xFFFB7185),
                          borderRadius: BorderRadius.only(
                            topLeft: Radius.circular(6),
                            bottomRight: Radius.circular(6),
                          ),
                        ),
                      ),
                    ),
                  ),
              Transform.scale(
                scale: widget.filled ? pop : 1,
                child: AnivioIcon(
                  'heart',
                  size: 22,
                  // Unfilled: raw white over the dark top shade,
                  // legible in light mode too (see _heroIcon).
                  color: widget.filled
                      ? const Color(0xFFE11D48)
                      : const Color(0xFFFFFFFF),
                  filled: widget.filled,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
