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
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:material_ui/material_ui.dart'
    show
        InputBorder,
        InputDecoration,
        LinearProgressIndicator,
        Material,
        TextField;

import '../data/app_state.dart';
import '../data/arabic_source.dart';
import '../data/history_store.dart';
import '../data/my_list.dart';
import '../data/repositories/comments_repository.dart';
import '../data/sources/anilist_source.dart' show BrowseSource;
import '../data/supabase/sync_repository.dart' show LibraryRow;
import '../data/title_match.dart' show normTitle;
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_material.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../design/sakura_loading.dart';
import '../design/sakura_refresh.dart';
import 'continue_manga_card.dart';
import 'nav_args.dart';
import 'real_data_widgets.dart';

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
  int _tab = 0;
  bool _synOpen = false;
  bool _newestFirst = false;
  int _epFilter = 0; // 0 all, 1 seen, 2 unseen
  bool _mainExpanded = false;
  bool _supportExpanded = false;
  bool _staffExpanded = false;
  int _classOpen = -1;
  final Map<String, bool> _classVotes = {};

  BrowseSource get _source => widget.source ?? anilistSource;
  ArabicSource get _arabic => widget.arabic ?? arabicSource;
  CommentsSource get _comments => widget.comments ?? commentsRepo;

  bool get _manga => widget.args?.manga ?? false;
  String get _title => _detail?.title ?? widget.args?.title ?? '';

  RichDetail? _detail;
  int? _mediaId;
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
  bool _episodesArabic = true;
  List<Chapter> _chapters = const [];

  /// Unit number that appeared on the last sakura pull-to-refresh;
  /// its row wears the «جديد» badge from the approved preview.
  String? _freshUnit;

  _Sheet _sheet = _Sheet.none;
  String _commentUnit = '1';
  List<EpisodeComment>? _commentList;
  bool _commentsFailed = false;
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
    _load();
    SharedPreferences.getInstance().then((prefs) {
      if (!mounted) return;
      setState(() {
        for (final k in prefs.getKeys()) {
          if (k.startsWith('classVote:')) {
            final v = prefs.getBool(k);
            if (v != null) _classVotes[k.substring(10)] = v;
          }
        }
      });
    });
  }

  @override
  void dispose() {
    _incompleteRetry?.cancel();
    myList.removeListener(_rebuild);
    historyStore.removeListener(_rebuild);
    lastEpisode.removeListener(_rebuild);
    _commentDraft.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
      _notFound = false;
      _unitsState = _Units.loading;
      _synopsisAr = null;
      _synopsisFailed = false;
    });
    try {
      var id = widget.args?.id;
      if (id == null) {
        // Resolve by exact title match only; a fuzzy hit could open a
        // different work's page under this title.
        try {
          final found = await _source.search(widget.args?.title ?? '');
          final want = normTitle(widget.args?.title ?? '');
          for (final m in found) {
            if (m.id != null &&
                m.manga == _manga &&
                (normTitle(m.name) == want ||
                    m.altTitles.any((t) => normTitle(t) == want))) {
              id = m.id;
              break;
            }
          }
        } catch (_) {
          // AniList unreachable: a manga still opens title-based
          // below; anime has no title-based detail and rethrows via
          // the not-found path only when it also has no title.
          if (!_manga) rethrow;
        }
        if (id == null) {
          // Backend-only manga: in the Arabic catalog (search found
          // it there) but not on AniList. Open it by title — Arabic
          // chapters and synopsis resolve by title on the backend —
          // with no fabricated AniList id; id-keyed actions (library,
          // rating, comments) stay disabled via _mediaId == null.
          final title = widget.args?.title.trim() ?? '';
          if (_manga && title.isNotEmpty) {
            final detail = RichDetail(
              title: title,
              cover: widget.args?.cover,
              synonyms: widget.args?.altTitles ?? const [],
              titleVariants: [title, ...?widget.args?.altTitles],
            );
            if (!mounted) return;
            setState(() {
              _detail = detail;
              _loading = false;
            });
            unawaited(_loadUnits(detail));
            unawaited(_loadSynopsisAr(detail));
            return;
          }
          if (mounted) {
            setState(() {
              _loading = false;
              _notFound = true;
            });
          }
          return;
        }
      }
      _mediaId = id;
      // Prefetch the Arabic story by title while AniList detail
      // loads — serial detail->synopsis was the ~1min wait.
      final title0 = widget.args?.title.trim() ?? '';
      if (title0.isNotEmpty) {
        unawaited(
          _loadSynopsisAr(
            RichDetail(
              title: title0,
              cover: widget.args?.cover,
              synonyms: widget.args?.altTitles ?? const [],
              titleVariants: [title0, ...?widget.args?.altTitles],
            ),
          ),
        );
        // Prefetch chapters/episodes in parallel with the detail
        // load too: waiting for richDetail first made the units tab
        // spin seconds after the page already showed (strong
        // internet, device 2026-12-17). Results land in the
        // ArabicSource caches _loadUnits reads.
        if (_manga) {
          _chaptersPrefetch = _arabic.chapters(title0);
          // _loadUnits awaits this later; ignore() only stops an
          // early failure from reporting as unhandled meanwhile.
          _chaptersPrefetch!.ignore();
        } else {
          _listingPrefetch = _arabic.episodeListing(
            title0,
            altTitles: widget.args?.altTitles ?? const [],
          );
          _listingPrefetch!.ignore();
        }
      }
      final detail = await _source.richDetail(id);
      if (!mounted) return;
      setState(() {
        _detail = detail;
        _loading = false;
      });
      _backfillEntry(detail);
      unawaited(_loadUnits(detail));
      if (_synopsisAr == null) unawaited(_loadSynopsisAr(detail));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
        _offline = rdIsOffline(e);
      });
    }
  }

  /// Fill in genres/total/cover on the library entry now that the real
  /// facts are known (older entries were created without them).
  void _backfillEntry(RichDetail d) {
    final entry = myList.of(d.id);
    if (entry == null) return;
    final total = _manga ? d.chapters : d.episodes;
    if ((entry.genres.isEmpty && d.genres.isNotEmpty) ||
        (entry.totalUnits == null && total != null) ||
        (entry.cover.isEmpty && (d.cover ?? '').isNotEmpty)) {
      myList.set(
        ListEntry(
          id: entry.id,
          manga: entry.manga,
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
        final chapters =
            await (_chaptersPrefetch ?? _arabic.chapters(detail.title));
        if (!mounted || gen != _unitsGen) return;
        setState(() {
          _chapters = chapters;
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
        final listing =
            await (_listingPrefetch ??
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
          _episodesArabic = listing?.arabic ?? false;
          _unitsState = numbers.isEmpty ? _Units.unavailable : _Units.ready;
        });
        if (listing != null && !listing.complete) {
          _scheduleIncompleteRetry(detail, gen, 1);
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
          final chapters = await _arabic.chapters(detail.title);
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
            _episodesArabic = _episodesArabic || listing.arabic;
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
        _episodesArabic = _episodesArabic || listing.arabic;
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

  /// The mandatory Arabic story (anime, manga and manhwa alike):
  /// Arabic sources first, then the server's cached free translation
  /// — see [ArabicSource.synopsisAr]. Until it lands the panel shows
  /// a loading line; a failure offers retry. English and
  /// 'unavailable' never stand in for the story in the Arabic UI.
  Future<void> _loadSynopsisAr(RichDetail detail) async {
    if (mounted) setState(() => _synopsisFailed = false);
    final text = await _arabic
        .synopsisAr(
          detail.title,
          altTitle: detail.altTitle,
          altTitles: detail.titleVariants,
          manga: _manga,
          english: detail.synopsis,
        )
        .timeout(const Duration(seconds: 35), onTimeout: () => null);
    if (!mounted) return;
    if (text == null || text.isEmpty) {
      setState(() => _synopsisFailed = true);
      return;
    }
    setState(() => _synopsisAr = text);
  }

  ListEntry? get _entry => myList.of(_mediaId);
  int? get _rating =>
      _mediaId == null ? null : historyStore.ratingOf(_mediaId!);

  Future<void> _setStatus(String? status) async {
    final id = _mediaId;
    final detail = _detail;
    if (id == null || detail == null) return;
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
  }

  bool _seenEpisode(int n) {
    final id = _mediaId;
    if (id == null) return false;
    if (historyStore.isUnwatched(id, n)) return false;
    // Exact watched set only. The resume pointer (lastEpisode) is
    // where to continue from — starting episode 1, or finishing it
    // and advancing the pointer to episode 2, must not light the
    // eye for episode 2 or everything up to the pointer.
    return historyStore.isWatched(id, n);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            Positioned.fill(
              child: SakuraRefresh(
                // Approved on the chapters/episodes list only; other
                // tabs keep their plain scroll.
                enabled: _tab == 1 && !_loading && _detail != null,
                onRefresh: _refreshUnits,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 108),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _hero(),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (_loading) ...[
                              const SizedBox(height: 16),
                              const SakuraLoading(
                                size: 76,
                                minHeight: 300,
                                label: 'جارٍ التحميل…',
                              ),
                            ] else if (_notFound) ...[
                              const SizedBox(height: 16),
                              const StatePanel(
                                icon: 'search-x',
                                title: 'ما لقينا هذا العمل',
                                body: 'المصدر ما عنده عمل بهذا الاسم بالضبط، فما بنعرض بيانات عمل ثاني مكانه.',
                              ),
                            ] else if (_failed) ...[
                              const SizedBox(height: 16),
                              StatePanel.error(
                                onRetry: _load,
                                offline: _offline,
                              ),
                            ] else ...[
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
                                  _mediaId != null) ...[
                                const SizedBox(height: 14),
                                ContinueMangaCard(
                                  anime: Media(
                                    _title,
                                    _detail?.cover ?? widget.args?.cover ?? '',
                                    id: _mediaId,
                                    episodes: _detail?.episodes,
                                  ),
                                  onOpenReader: widget.onOpenReader,
                                  onOpenDetails: widget.onOpenDetails,
                                ),
                              ],
                              _tabsBar(),
                              if (_tab == 0) _infoPanel(),
                              if (_tab == 1) _epsPanel(),
                              if (_tab == 2) _statsPanel(),
                              if (_tab == 3) _charsPanel(),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (_sheet != _Sheet.none) _sheetView(),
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
    final genres = [
      for (final g in (d?.genres ?? const <String>[]).take(2)) genreAr(g),
    ];
    final year = d?.seasonYear ?? d?.startDate?.year;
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
                  anivioTone(0x8C050505),
                  anivioTone(0x00050505),
                  anivioTone(0x00050505),
                  anivioTone(0xB8050505),
                  anivioTone(0xFF050505),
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
                AnivioPressable(
                  onTap: widget.onBack,
                  child: _heroIcon('chevron-right'),
                ),
                const Spacer(),
                AnivioPressable(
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
                  // Library/status key on the AniList id: disabled
                  // for a backend-only work (no fabricated id).
                  onTap: _detail == null || _mediaId == null
                      ? null
                      : () => _setStatus(_entry == null ? 'planned' : null),
                  child: Opacity(
                    opacity: _detail == null || _mediaId == null ? 0.35 : 1,
                    child: _heroIcon('heart', filled: _entry != null),
                  ),
                ),
                const SizedBox(width: 9),
                AnivioPressable(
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
          Positioned(
            left: 20,
            right: 20,
            bottom: 38,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _title,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: _title.length > 42
                        ? AnivioType.s18
                        : _title.length > 28
                        ? AnivioType.s20
                        : AnivioType.s22,
                    fontWeight: FontWeight.w800,
                    height: 1.18,
                    color: AnivioColour.ink,
                  ),
                ),
                if (genres.isNotEmpty || year != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    [...genres, if (year != null) '$year'].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13_5,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                      color: anivioTone(0xFFF3D9DF),
                    ),
                  ),
                ],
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
      if (d.format != null) fact(_formatAr(d.format!)),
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
    'MANGA' => 'مانجا',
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
      child: AnivioSurface(
        spec: AnivioMaterial.panel,
        radius: BorderRadius.circular(22),
        padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 14),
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
            Text(
              d.voteCount > 0
                  ? '${thousands(d.voteCount)} صوت'
                  : 'لا أصوات بعد',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s12_5,
                fontWeight: FontWeight.w700,
                color: AnivioColour.muted,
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
            child: AnivioPressable(
              onTap: () => setState(() => _sheet = _Sheet.rating),
              behavior: HitTestBehavior.opaque,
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
          const SizedBox(width: 10),
          Expanded(
            child: AnivioPressable(
              onTap: () => setState(() => _sheet = _Sheet.status),
              behavior: HitTestBehavior.opaque,
              child: AnivioSurface(
                spec: AnivioMaterial.panel,
                radius: BorderRadius.circular(17),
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
                              ? 'أضف لقائمتي'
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
    final latinSynopsis =
        synopsis.isNotEmpty && !RegExp(r'[\u0600-\u06ff]').hasMatch(synopsis);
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
            textDirection: latinSynopsis ? TextDirection.ltr : null,
            textAlign: latinSynopsis ? TextAlign.left : null,
            style: TextStyle(
              fontFamily: latinSynopsis
                  ? AnivioType.latinFace
                  : AnivioType.arabicFace,
              fontSize: AnivioType.s14_5,
              height: 1.95,
              color: anivioTone(0xFFCFCCD2),
            ),
          ),
          if (latinSynopsis)
            Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'الملخص بالإنجليزية كما يوفره مصدر البيانات.',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s12,
                  fontWeight: FontWeight.w700,
                  color: AnivioColour.faint,
                ),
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
                AnivioSurface(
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
            ],
          ),
        ],
        _h('معلومات العمل'),
        LayoutBuilder(
          builder: (context, box) {
            const gap = 10.0;
            final half = (box.maxWidth - gap) / 2;
            final facts = <Widget>[
              if (d.source != null) _fact('المصدر', _sourceAr(d.source!), half),
              if (!_manga && d.duration != null)
                _fact('مدة الحلقة', '${d.duration} دقيقة', half),
              if (_manga && d.volumes != null)
                _fact('المجلدات', '${d.volumes}', half),
              if (d.studios.isNotEmpty)
                _fact('الاستوديو', d.studios.join('، '), half, latin: true),
              if (d.status != null) _fact('الحالة', _statusAr(d.status!), half),
              if (d.popularity != null)
                _fact('في قوائم المستخدمين', thousands(d.popularity!), half),
              if (d.favourites != null)
                _fact('المفضلة عند', thousands(d.favourites!), half),
              if (d.englishTitle != null && d.englishTitle != d.title)
                _fact(
                  'العنوان الإنجليزي',
                  d.englishTitle!,
                  box.maxWidth,
                  latin: true,
                ),
              if (d.startDate != null)
                _fact(
                  _manga ? 'فترة النشر' : 'فترة العرض',
                  d.endDate == null
                      ? 'من ${_date(d.startDate!)}'
                      : 'من ${_date(d.startDate!)} إلى ${_date(d.endDate!)}',
                  box.maxWidth,
                ),
            ];
            if (facts.isEmpty) {
              return Text(
                'لا معلومات إضافية من المصدر بعد.',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s13_5,
                  color: AnivioColour.muted,
                ),
              );
            }
            return Wrap(spacing: gap, runSpacing: gap, children: facts);
          },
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

  int _tagRank(RichDetail d, List<String> names) {
    var rank = 0;
    for (final t in d.tags) {
      if (names.contains(t.name) && t.rank > rank) rank = t.rank;
    }
    return rank;
  }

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
    final rows = <(String, int, String, String)>[
      (
        'مشاهد غير لائقة',
        d.isAdult ? 100 : _tagRank(d, ['Nudity', 'Sexual Content', 'Ecchi']),
        'لا وسوم مشاهد غير لائقة على هذا العمل حسب تصويت المشاهدين.',
        'وسوم المشاهدين تشير إلى مشاهد غير لائقة في هذا العمل.',
      ),
      (
        'عنف ودموية',
        _tagRank(d, ['Gore', 'Violence']),
        'لا وسوم عنف أو دموية على هذا العمل حسب تصويت المشاهدين.',
        'وسوم المشاهدين تشير إلى عنف ودموية في هذا العمل.',
      ),
      (
        'ألفاظ نابية',
        _tagRank(d, ['Profanity']),
        'لا وسوم ألفاظ نابية على هذا العمل حسب تصويت المشاهدين.',
        'وسوم المشاهدين تشير إلى ألفاظ نابية في هذا العمل.',
      ),
      (
        'مخدرات وكحول وتدخين',
        _tagRank(d, ['Drugs', 'Alcohol', 'Smoking']),
        'لا وسوم مخدرات أو كحول أو تدخين على هذا العمل حسب تصويت المشاهدين.',
        'وسوم المشاهدين تشير إلى مخدرات أو كحول أو تدخين في هذا العمل.',
      ),
      (
        'مشاهد مخيفة أو صادمة',
        _tagRank(d, ['Body Horror', 'Horror', 'Psychological']) > 0
            ? _tagRank(d, ['Body Horror', 'Horror', 'Psychological'])
            : (d.genres.contains('Horror') ? 70 : 0),
        'لا وسوم مشاهد مخيفة أو صادمة على هذا العمل حسب تصويت المشاهدين.',
        'وسوم المشاهدين تشير إلى مشاهد مخيفة أو صادمة في هذا العمل.',
      ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHead(
          'تصنيف المحتوى',
          'حسب تصويت المشاهدين — اضغط أي سطر للتفاصيل',
        ),
        Container(
          decoration: BoxDecoration(
            color: anivioTone(0xFF101013),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: anivioTone(0xFF1D1D22)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++)
                _classRow(d, i, rows[i], last: i == rows.length - 1),
            ],
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 16,
          runSpacing: 6,
          children: [
            _legend(const Color(0xFF34D399), 'لا يوجد'),
            _legend(const Color(0xFFFBBF24), 'خفيف / أحياناً'),
            _legend(const Color(0xFFF87171), 'واضح / متكرر'),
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

  Widget _classRow(
    RichDetail d,
    int i,
    (String, int, String, String) row, {
    required bool last,
  }) {
    final (label, rank, descNone, descSome) = row;
    final verdict = rank == 0
        ? 'لا يوجد'
        : rank < 60
        ? 'خفيف'
        : 'واضح';
    final colour = rank == 0
        ? const Color(0xFF34D399)
        : rank < 60
        ? const Color(0xFFFBBF24)
        : const Color(0xFFF87171);
    final pct = rank == 0 ? 100 : rank;
    final open = _classOpen == i;
    final vote = _classVotes['${d.id}:$i'];
    return Container(
      decoration: BoxDecoration(
        border: last
            ? null
            : Border(bottom: BorderSide(color: anivioTone(0xFF1A1A1F))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnivioPressable(
            onTap: () => setState(() => _classOpen = open ? -1 : i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Container(
                    width: 9,
                    height: 9,
                    decoration: BoxDecoration(
                      color: colour,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: colour.withValues(alpha: 0.7),
                          blurRadius: 8,
                        ),
                      ],
                    ),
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
                  if (rank > 0) ...[
                    const SizedBox(width: 6),
                    Text(
                      '($rank%)',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: AnivioType.s12,
                        color: AnivioColour.muted,
                      ),
                    ),
                  ],
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 250),
                    child: Text(
                      '⌄',
                      style: TextStyle(fontSize: 16, color: AnivioColour.muted),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 35, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    rank == 0 ? descNone : descSome,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13,
                      height: 1.85,
                      color: AnivioColour.muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: pct / 100,
                      minHeight: 6,
                      backgroundColor: anivioTone(0xFF222228),
                      valueColor: AlwaysStoppedAnimation(colour),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    rank == 0
                        ? 'لا وسم من المشاهدين لهذا البند'
                        : '$pct% من المصوّتين اختاروا «$verdict»',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s12_5,
                      color: AnivioColour.muted,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(
                        'هل توافق؟',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s12,
                          color: AnivioColour.muted,
                        ),
                      ),
                      const SizedBox(width: 8),
                      _voteChip(d, i, true, vote == true),
                      const SizedBox(width: 8),
                      _voteChip(d, i, false, vote == false),
                      if (vote != null) ...[
                        const SizedBox(width: 8),
                        Text(
                          'انحسب صوتك — شكراً',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s12,
                            color: AnivioColour.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _voteChip(RichDetail d, int i, bool yes, bool picked) {
    return AnivioPressable(
      onTap: () async {
        setState(() => _classVotes['${d.id}:$i'] = yes);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('classVote:${d.id}:$i', yes);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
        decoration: BoxDecoration(
          color: anivioTone(0xFF17171C),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: picked ? AnivioColour.accent : anivioTone(0xFF2B2B33),
          ),
        ),
        child: Text(
          yes ? 'نعم' : 'لا',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s12_5,
            color: picked ? AnivioColour.accent : AnivioColour.ink,
          ),
        ),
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
        const SizedBox(height: 9),
        Text(
          'يشتغل داخل التطبيق مباشرة بلا خروج لأي موقع خارجي.',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s12_5,
            height: 1.8,
            color: AnivioColour.muted,
          ),
        ),
      ],
    );
  }

  Future<void> _openTrailer(RichDetail d) async {
    final id = d.trailerId;
    if (id == null || id.isEmpty) return;
    final uri = d.trailerSite == 'dailymotion'
        ? Uri.parse('https://www.dailymotion.com/embed/video/$id')
        : Uri.parse(
            'https://www.youtube-nocookie.com/embed/$id?autoplay=1&rel=0',
          );
    await launchUrl(uri, mode: LaunchMode.inAppWebView);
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
            'PREQUEL' || 'PARENT' => 'السابق',
            'SEQUEL' => 'التالي',
            'SIDE_STORY' => 'قصة جانبية',
            'SPIN_OFF' => 'عمل فرعي',
            _ => 'نسخة أخرى',
          },
        ),
    ]..sort((a, b) => (a.$1.year ?? 9999).compareTo(b.$1.year ?? 9999));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionHead('أنمي ذات صلة', 'الأجزاء والمواسم بالترتيب'),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (var i = 0; i < parts.length; i++) ...[
              if (i > 0)
                Text(
                  '←',
                  style: TextStyle(fontSize: 12, color: AnivioColour.muted),
                ),
              Text(
                parts[i].$2 == 'أنت هنا'
                    ? '${parts[i].$1.name} — أنت هنا'
                    : parts[i].$1.name,
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: AnivioType.s11_5,
                  fontWeight: parts[i].$2 == 'أنت هنا'
                      ? FontWeight.w700
                      : FontWeight.w400,
                  color: parts[i].$2 == 'أنت هنا'
                      ? AnivioColour.accent
                      : AnivioColour.muted,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 262,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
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
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: current
                    ? Border.all(color: AnivioColour.accent, width: 2.5)
                    : null,
              ),
              clipBehavior: Clip.antiAlias,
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
              maxLines: 2,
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
    'MANGA' => 'مانجا',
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

  /// .d-hero-top .icon-btn: 42 circle. Measured in the reference's default
  /// (glass off) state: rgba(10,10,14,.82), a rgba(255,255,255,.34) border and
  /// the 0 10 24 shadow.
  Widget _heroIcon(String name, {bool filled = false}) {
    return AnivioSurface(
      spec: AnivioMaterial.heroButton,
      radius: const BorderRadius.all(Radius.circular(21)),
      child: SizedBox(
        width: 42,
        height: 42,
        child: Center(
          child: AnivioIcon(
            name,
            size: 20,
            color: anivioTone(0xFFFFFFFF),
            filled: filled,
          ),
        ),
      ),
    );
  }

  /// .d-card: margin-top 16, row gap 16, padding 0 2. Poster 96 wide at 2/3,
  /// rgba(0,0,0,.34) with a rgba(255,255,255,.13) border. The active tab is
  /// the accent fill at radius 13.
  Widget _tabsBar() {
    return Padding(
      padding: const EdgeInsets.only(top: 17),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: anivioTone(0x57000000),
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: anivioTone(0x21FFFFFF), width: 1),
        ),
        child: Row(
          children: [
            for (var i = 0; i < _tabs.length; i++)
              Expanded(
                child: AnivioPressable(
                  onTap: () => setState(() => _tab = i),
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    margin: EdgeInsets.only(
                      left: i == _tabs.length - 1 ? 0 : 4,
                    ),
                    decoration: BoxDecoration(
                      color: i == _tab ? AnivioColour.accent : null,
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 2,
                          vertical: 6,
                        ),
                        child: Text(
                          _tabs[i],
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: AnivioType.s12_8,
                            fontWeight: FontWeight.w800,
                            height: 1.35,
                            color: i == _tab
                                ? anivioTone(0xFFFFFFFF)
                                : AnivioColour.muted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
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

  /// .d-info: the panel material at radius 17, padding 13/15; the label 12 w800
  /// faint, the value 14.5 w900.
  Widget _fact(String label, String value, double width, {bool latin = false}) {
    return SizedBox(
      width: width,
      child: AnivioSurface(
        spec: AnivioMaterial.panel,
        radius: BorderRadius.circular(17),
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              label,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s12,
                fontWeight: FontWeight.w800,
                color: AnivioColour.faint,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              textDirection: latin ? TextDirection.ltr : null,
              textAlign: latin ? TextAlign.right : TextAlign.start,
              style: TextStyle(
                fontFamily: latin
                    ? AnivioType.latinFace
                    : AnivioType.arabicFace,
                fontSize: latin ? AnivioType.s13_5 : AnivioType.s14_5,
                fontWeight: FontWeight.w900,
                height: 1.55,
                color: AnivioColour.ink,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// .d-sim: a poster at 2/3 radius 13 with a 0 10 22 shadow, the English title
  /// .d-seg: the two segmented controls, radius 15, padding 4, on
  /// rgba(0,0,0,.34); the active segment is the accent at radius 11.
  Widget _seg(List<String> labels, int selected, void Function(int) onPick) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: anivioTone(0x57000000),
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: anivioTone(0x1FFFFFFF), width: 1),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: AnivioPressable(
                onTap: () => onPick(i),
                child: Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  margin: EdgeInsets.only(left: i == labels.length - 1 ? 0 : 4),
                  decoration: BoxDecoration(
                    color: i == selected ? AnivioColour.accent : null,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Center(
                    child: Text(
                      labels[i],
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s13_5,
                        fontWeight: FontWeight.w800,
                        color: i == selected
                            ? anivioTone(0xFFFFFFFF)
                            : AnivioColour.muted,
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

  /// The episodes tab: sort and filter controls, then the rows the reference's

  /// The episodes/chapters tab: sort and filter controls, then the
  /// Arabic units the backend actually has.
  Widget _epsPanel() {
    final d = _detail!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        _seg(
          const ['الأحدث', 'الأقدم'],
          _newestFirst ? 0 : 1,
          (i) => setState(() => _newestFirst = i == 0),
        ),
        const SizedBox(height: 9),
        _seg(
          _manga
              ? const ['الكل', 'قرأت', 'لم أقرأ']
              : const ['الكل', 'شاهد', 'غير شاهد'],
          _epFilter,
          (i) => setState(() => _epFilter = i),
        ),
        const SizedBox(height: 10),
        switch (_unitsState) {
          _Units.loading => const SakuraLoading(
            size: 64,
            minHeight: 218,
            label: 'جارٍ التحميل…',
          ),
          _Units.error => StatePanel.error(onRetry: () => _loadUnits(d)),
          _Units.unavailable => StatePanel(
            icon: 'captions',
            title: _manga
                ? 'لا فصول عربية لهذا العمل بعد'
                : 'لا حلقات صادرة لهذا العمل بعد',
            body: _manga
                ? 'ما لقينا فصولًا مترجمة للعربية لهذا العمل، فما بنعرض فصولًا بلغة ثانية مكانها.'
                : 'أول ما تصدر حلقاته بتلقاها هنا، وبترجمة عربية بس.',
          ),
          _Units.ready => _unitsList(d),
        },
      ],
    );
  }

  Widget _unitsList(RichDetail d) {
    if (_manga) {
      var rows = [..._chapters];
      if (_newestFirst) rows = rows.reversed.toList();
      final read = _readChapterNumbers();
      rows = rows.where((c) {
        final n = num.tryParse(c.number);
        final seen = n != null && read.contains(n);
        if (_epFilter == 1) return seen;
        if (_epFilter == 2) return !seen;
        return true;
      }).toList();
      if (rows.isEmpty) return _noUnitsMatch();
      return Column(children: [for (final c in rows) _chapterRow(c)]);
    }
    var numbers = [..._episodes];
    if (_newestFirst) numbers.sort((a, b) => b.compareTo(a));
    final rows = numbers.where((n) {
      final seen = _seenEpisode(n);
      if (_epFilter == 1) return seen;
      if (_epFilter == 2) return !seen;
      return true;
    }).toList();
    if (rows.isEmpty) return _noUnitsMatch();
    return Column(children: [for (final n in rows) _epRow(n, d)]);
  }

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

  /// .d-ep: the panel material at radius 18, padding 12/13, with the
  /// number tile, the title block and the two round buttons.
  Widget _unitRow({
    required String tile,
    required String title,
    required String line,
    required bool seen,
    bool isFresh = false,
    required VoidCallback? onTap,
    required VoidCallback onComment,
    VoidCallback? onToggleSeen,
  }) {
    return AnivioPressable(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.only(top: 10),
        child: AnivioSurface(
          spec: AnivioMaterial.panel,
          radius: BorderRadius.circular(18),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Row(
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 42),
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: anivioTone(0x38E11D48),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: anivioTone(0x66FB7185), width: 1),
                ),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    tile,
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: AnivioType.s16,
                      fontWeight: FontWeight.w800,
                      color: anivioWhiteInDark,
                    ),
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
              AnivioPressable(
                onTap: onComment,
                child: _roundIcon('message-circle', false),
              ),
              const SizedBox(width: 8),
              AnivioPressable(
                onTap: onToggleSeen,
                child: _roundIcon(seen ? 'eye' : 'eye-off', seen),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _epRow(int n, RichDetail d) {
    final seen = _seenEpisode(n);
    final last = d.episodes != null && n == d.episodes;
    return _unitRow(
      tile: '$n',
      isFresh: _freshUnit == '$n',
      title: last ? 'الحلقة $n والأخيرة' : 'الحلقة $n',
      line: [
        if (d.duration != null) '${d.duration} دقيقة',
        _episodesArabic ? 'ترجمة عربية' : 'ترجمة بواسطة الإضافات',
      ].join(' · '),
      seen: seen,
      onTap: widget.onOpenPlayer == null
          ? null
          : () {
              // Variants travel inside PlayerArgs only; global state
              // leaked them into unrelated players.
              widget.onOpenPlayer!(
                PlayerArgs(
                  mediaId: _mediaId,
                  title: d.title,
                  episode: n,
                  altTitles: d.titleVariants,
                ),
              );
            },
      onComment: () => _openComments('$n'),
      onToggleSeen: _mediaId == null
          ? null
          : () => historyStore.setWatched(
              _mediaId!,
              n,
              !seen,
              title: d.title,
              genres: d.genres,
            ),
    );
  }

  Widget _chapterRow(Chapter c) {
    final n = num.tryParse(c.number) ?? 0;
    final seen = _readChapterNumbers().contains(n);
    return _unitRow(
      tile: c.number,
      isFresh: _freshUnit == c.number,
      title: c.title.trim().isEmpty
          ? 'الفصل ${c.number}'
          : 'الفصل ${c.number} · ${c.title.trim()}',
      line: 'ترجمة عربية',
      seen: seen,
      onTap: widget.onOpenReader == null
          ? null
          : () => widget.onOpenReader!(
              ReaderArgs(
                mediaId: _mediaId,
                title: _title,
                chapter: n,
                chapterId: c.id,
              ),
            ),
      onComment: () => _openComments(c.number),
      onToggleSeen: _mediaId == null
          ? null
          : () => historyStore.setRead(
              _mediaId!,
              n,
              !seen,
              title: _title,
              genres: _detail?.genres ?? const [],
            ),
    );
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
            const StatePanel(
              icon: 'chart-pie',
              title: 'لا أصوات بعد',
              body: 'المصدر ما عنده توزيع تقييمات لهذا العمل توا.',
            )
          else
            AnivioSurface(
              spec: AnivioMaterial.panel,
              radius: BorderRadius.circular(22),
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 15),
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
            const StatePanel(
              icon: 'users',
              title: 'لا بيانات قوائم بعد',
              body: 'المصدر ما عنده توزيع قوائم لهذا العمل توا.',
            )
          else
            AnivioSurface(
              spec: AnivioMaterial.panel,
              radius: BorderRadius.circular(22),
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 15),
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
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: anivioTone(0x0BFFFFFF),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: anivioTone(0x14FFFFFF),
                          width: 1,
                        ),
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
          const StatePanel(
            icon: 'users',
            title: 'لا بيانات شخصيات بعد',
            body: 'المصدر ما عنده شخصيات أو طاقم لهذا العمل توا.',
          ),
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
                child: AnivioSurface(
                  spec: AnivioMaterial.panel,
                  radius: BorderRadius.circular(18),
                  padding: const EdgeInsets.fromLTRB(7, 15, 7, 13),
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

  /// .d-ep-btn: 40 circle; seen swaps it to the accent fill.
  Widget _roundIcon(String name, bool on) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: on ? AnivioColour.accent : anivioTone(0x0FFFFFFF),
        shape: BoxShape.circle,
        border: Border.all(
          color: on ? anivioTone(0x6BFFFFFF) : anivioTone(0x21FFFFFF),
          width: 1,
        ),
      ),
      child: Center(
        child: AnivioIcon(
          name,
          size: 18,
          color: on ? anivioTone(0xFFFFFFFF) : AnivioColour.muted,
        ),
      ),
    );
  }

  /// .d-show-all: full width, min-height 46, radius 15, accent2 on the panel.
  Widget _showAll(bool expanded, void Function(bool) onToggle) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: AnivioPressable(
        onTap: () => onToggle(!expanded),
        child: AnivioSurface(
          spec: AnivioMaterial.panel,
          radius: BorderRadius.circular(15),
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
      ),
    );
  }

  // --- Sheets (rating, status, comments), design-system radius 28 ---

  void _openComments(String unit) {
    setState(() {
      _sheet = _Sheet.comments;
      _commentUnit = unit;
      _commentList = null;
      _commentsFailed = false;
      _commentPage = 0;
      _commentsMoreFailed = false;
      _commentsEnded = false;
    });
    _loadComments();
  }

  Future<void> _loadComments() async {
    final id = _mediaId;
    if (id == null) return;
    final unit = _commentUnit;
    try {
      final list = await _comments.list(
        id,
        _manga ? 'chapter' : 'episode',
        unit,
      );
      if (!mounted || _commentUnit != unit) return;
      setState(() {
        _commentList = list;
        _commentPage = 0;
        _commentsEnded = list.length < _commentsPer;
      });
    } catch (_) {
      if (mounted) setState(() => _commentsFailed = true);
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
    setState(() => _commentsMoreBusy = true);
    try {
      final more = await _comments.list(
        id,
        _manga ? 'chapter' : 'episode',
        unit,
        page: _commentPage + 1,
      );
      if (!mounted || _commentUnit != unit) return;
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
      if (mounted) setState(() => _commentsMoreFailed = true);
    } finally {
      if (mounted) setState(() => _commentsMoreBusy = false);
    }
  }

  Future<void> _postComment() async {
    final id = _mediaId;
    final body = _commentDraft.text.trim();
    if (id == null || body.isEmpty || _posting) return;
    setState(() => _posting = true);
    try {
      await _comments.post(
        id,
        _manga ? 'chapter' : 'episode',
        _commentUnit,
        body,
      );
      _commentDraft.clear();
      await _loadComments();
    } catch (_) {
      if (mounted) setState(() => _commentsFailed = true);
    } finally {
      if (mounted) setState(() => _posting = false);
    }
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
            color: anivioTone(0xF018181E),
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
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 5,
                      decoration: BoxDecoration(
                        color: anivioTone(0x38FFFFFF),
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  switch (_sheet) {
                    _Sheet.rating => _ratingSheet(),
                    _Sheet.status => _statusSheet(),
                    _Sheet.comments => _commentsSheet(),
                    _Sheet.none => const SizedBox.shrink(),
                  },
                ],
              ),
            ),
          ),
        ),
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
        const SizedBox(height: 6),
        Text(
          'تقييمك يتحفظ في جهازك ويظهر على صفحة العمل.',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s13,
            color: AnivioColour.muted,
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (var score = 1; score <= 10; score++)
              AnivioPressable(
                onTap: _mediaId == null
                    ? null
                    : () {
                        historyStore.setRating(_mediaId!, score);
                        setState(() => _sheet = _Sheet.none);
                      },
                behavior: HitTestBehavior.opaque,
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: rating == score ? AnivioColour.accent : rdPanel2,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: rating == score
                          ? AnivioColour.accent
                          : rdSurfaceBorder,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      '$score',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: AnivioType.s17,
                        fontWeight: FontWeight.w900,
                        color: rating == score
                            ? anivioTone(0xFFFFFFFF)
                            : AnivioColour.ink,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (rating != null) ...[
          const SizedBox(height: 14),
          AnivioPressable(
            onTap: () {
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
        _sheetTitle('حالة العمل في قائمتك'),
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
            onTap: () => _setStatus(null),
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
                  'إزالة من قائمتي',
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
        _sheetTitle('تعليقات ${_manga ? 'الفصل' : 'الحلقة'} $_commentUnit'),
        const SizedBox(height: 14),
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
          )
        else ...[
          for (final c in list) _commentRow(c),
          if (_commentsMoreFailed)
            StatePanel.error(
              onRetry: () {
                setState(() => _commentsMoreFailed = false);
                _loadMoreComments();
              },
            )
          else if (_commentsMoreBusy)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Center(
                child: SakuraLoading.inline(
                  size: 24,
                  label: 'جارٍ تحميل المزيد…',
                ),
              ),
            )
          else if (_commentsEnded && list.isNotEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('وصلت لآخر التعليقات', textAlign: TextAlign.center),
            ),
        ],
        const SizedBox(height: 14),
        if (!_comments.signedIn)
          StatePanel(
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
          )
        else
          Row(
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
                  child: TextField(
                    controller: _commentDraft,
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
          ),
      ],
    );
  }

  Widget _commentRow(EpisodeComment c) {
    final mine = c.userId == _comments.me && c.userId.isNotEmpty;
    final name = c.username.trim().isEmpty ? 'مستخدم' : c.username;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: rdSurface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: rdSurfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s13_5,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.ink,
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
              if (mine) ...[
                const SizedBox(width: 8),
                AnivioPressable(
                  onTap: () async {
                    try {
                      await _comments.remove(c.id);
                      await _loadComments();
                    } catch (_) {
                      if (mounted) setState(() => _commentsFailed = true);
                    }
                  },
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
