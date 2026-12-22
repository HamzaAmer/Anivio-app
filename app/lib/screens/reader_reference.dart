// Reader, real: Reader v2 chrome (approved preview, Tachimanga-shaped
// chrome in Anivio identity) over real chapter pages.
//
// Chrome: floating glass chapter-title pill with a floating glass
// chapter dropdown (check on the current chapter), a … menu with
// share only (copies the chapter title — never a source name or URL,
// nothing opens outside the app), floating glass bottom bar (settings
// gear, bookmark, previous/next chapter, wide page-slider pill with
// current/total), a page pill when chrome is tap-hidden, and a black
// chapter-transition page that flows into the next chapter. Scrolling
// down hides ALL chrome (page pill included), scrolling up shows it,
// with a jitter threshold; a centre tap overrides manually; sheets
// and dropdowns are exempt. Settings rows: mode, direction, rotation,
// tap zones, background, side padding %, border crop, scroll-hide
// toggle (default on), double-tap zoom, auto-scroll — every control
// real and persisted. Sakura loading throughout.
//
// Data: Arabic chapters only (ArabicSource over the own backend,
// fareeqx → manhwalek → 3asq → MangaDex failover), pages fetched with
// manga_title + chapter_number so the backend can fail over at page
// level. A chapter with no Arabic source is honestly unavailable —
// never an English chapter. Downloaded chapters read page images from
// disk. Modes: webtoon vertical, paged RTL (manga) / LTR, pinch and
// double-tap zoom, tap zones, per-page loading/error/retry, bookmarks
// persisted per chapter, resume position (reading_progress +
// HistoryStore), end-of-chapter card with the real next chapter.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, DeviceOrientation, SystemChrome;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/account_scope.dart';
import '../data/app_state.dart';
import '../data/downloads/download_engine.dart';
import '../data/downloads/real_download_engine.dart';
import '../data/history_store.dart';
import '../data/prefs.dart';
import '../data/progress_marking.dart';
import '../data/reading_progress.dart';
import '../data/typed_models.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';
import 'nav_args.dart';

/// Page indices to prefetch around [current] (0-based) out of [count]
/// pages: the current page first, then up to [ahead] following pages in
/// reading order, then up to [behind] previous pages. Prefetching in
/// this order means the page being opened starts downloading before the
/// lookahead pages instead of competing with the whole chapter (a real
/// chapter is ~17 pages / ~43MB; building every page at once made page
/// 1 take ~4x longer than loading it first). Out-of-range [current] is
/// clamped; an empty chapter prefetches nothing.
List<int> readerPrefetchIndices(
  int current,
  int count, {
  int ahead = 4,
  int behind = 1,
}) {
  if (count <= 0) return const [];
  final cur = current.clamp(0, count - 1);
  return [
    cur,
    for (var i = cur + 1; i <= math.min(count - 1, cur + ahead); i++) i,
    for (var i = cur - 1; i >= math.max(0, cur - behind); i--) i,
  ];
}

/// Page-mode auto-scroll interval: one page per reading beat.
/// (The old 40ms tick flipped a whole chapter in a second and
/// marked it read.)
const readerAutoPageInterval = Duration(milliseconds: 3500);

/// Page a tap/drag at [dx] on the page bar means. The bar fills
/// from the reading-start edge: right in RTL, left in LTR, and the
/// seek ratio must agree with that fill.
int readerPageForBarTap({
  required double dx,
  required double width,
  required bool rtl,
  required int pageCount,
}) {
  if (width <= 0 || pageCount <= 0) return 1;
  final ratio = (rtl ? 1 - dx / width : dx / width).clamp(0.0, 1.0);
  return (ratio * (pageCount - 1)).round() + 1;
}

/// Scroll-direction chrome tracker with a jitter threshold: small
/// back-and-forth scroll wobble never toggles the chrome. Feed it
/// signed scroll deltas (positive = scrolling down / forward through
/// the chapter); it returns `false` once the accumulated downward
/// travel crosses [threshold] (hide all chrome), `true` once the
/// accumulated upward travel crosses it (show chrome), and null while
/// still under the threshold. Changing direction resets the
/// accumulation, so a deliberate reversal answers quickly.
class ReaderChromeScrollTracker {
  ReaderChromeScrollTracker({this.threshold = 28});

  final double threshold;
  double _accumulated = 0;

  bool? add(double delta) {
    if (delta == 0) return null;
    if (_accumulated != 0 && delta.sign != _accumulated.sign) {
      _accumulated = 0;
    }
    _accumulated += delta;
    if (_accumulated >= threshold) {
      _accumulated = 0;
      return false;
    }
    if (_accumulated <= -threshold) {
      _accumulated = 0;
      return true;
    }
    return null;
  }

  void reset() => _accumulated = 0;
}

abstract final class _C {
  static const crimson = Color(0xFFE11D48);
  static const crimson2 = Color(0xFFFB2C5D);
  static const stage = Color(0xFF050505);
  static const glass = Color(0xC70C0C10);
  static const glassLine = Color(0x17FFFFFF);
  static const txt = Color(0xFFF5F5F7);
  static const muted = Color(0xFFA1A1AA);
  static const faint = Color(0xFF71717A);
  static const sheetBg = Color(0xFF121218);
  static const iconBtn = Color(0xFFE4E4E7);
}

class ReferenceReaderScreen extends StatefulWidget {
  const ReferenceReaderScreen({
    super.key,
    this.args,
    this.onBack,
    this.chaptersLoader,
    this.pagesLoader,
    this.downloads,
  });

  /// The chapter being read. Null has no title to resolve: the screen
  /// shows its unavailable state rather than a sample chapter.
  final ReaderArgs? args;
  final VoidCallback? onBack;

  /// Test seams. Null uses the Arabic backend source / manga repository
  /// / shared download engine.
  final Future<List<Chapter>> Function(String title)? chaptersLoader;
  final Future<List<ChapterPage>> Function(Chapter chapter)? pagesLoader;
  final DownloadEngine? downloads;

  @override
  State<ReferenceReaderScreen> createState() => _ReferenceReaderScreenState();
}

class _ReferenceReaderScreenState extends State<ReferenceReaderScreen> {
  List<Chapter> _chapters = const [];
  int _chapterIndex = -1;
  List<ChapterPage>? _pages;
  bool _loading = true;
  bool _failed = false;
  bool _unavailable = false;

  int _page = 1;
  bool _vertical = true;
  bool _rtl = true;
  bool _chrome = true;

  /// Page pill shown while chrome is tap-hidden. Scrolling down
  /// hides everything, pill included, so this only survives a
  /// centre-tap hide.
  bool _pagePill = false;

  /// Reader v2 settings, all persisted (see _loadPrefs).
  bool _scrollHide = true;
  String _rotation = 'auto'; // auto | portrait | landscape
  bool _tapZonesReversed = false;
  double _sidePadding = 0; // percent of width, each side
  bool _borderCrop = false;

  /// Floating dropdown under the top chrome: '' | 'chapters' | 'menu'.
  String _dropdown = '';
  final ReaderChromeScrollTracker _chromeTracker = ReaderChromeScrollTracker();

  /// The user actually dragged this chapter (gates the seamless
  /// transition auto-advance so a resume-at-end never jumps chapters).
  bool _userScrolled = false;
  bool _transitioning = false;
  int _lastPagedPage = 0;
  bool _programmaticPageJump = false;
  bool _hint = false;
  bool _auto = false;
  bool _zoomed = false;
  int _zoomPage = 0;

  /// Live pointers on the page stage: two fingers = pinch = open
  /// the zoom overlay (the overlay owns pinch/pan from there, with
  /// tap / ✕ / pinch-out / back as reliable exits). Tracking via
  /// Listener never competes with scroll or page-turn gestures.
  final Set<int> _stagePointers = <int>{};
  final TransformationController _zoomTransform = TransformationController();
  bool _doubleTapZoom = true;
  String _sheet = '';
  String _bg = 'black';
  final Set<int> _bookmarks = <int>{};

  /// Chapters already marked read in this reader session, so the
  /// completion check fires once per chapter. Keyed by chapter id
  /// (numbers can repeat across sources).
  final Set<String> _markedRead = {};
  final Map<int, int> _pageRetry = {};

  /// Prefetch dedupe keys (`url@decodeWidth`) already requested for the
  /// open chapter, so page changes do not re-request the same window.
  /// Cleared when a chapter opens and when a page load fails, so a
  /// failed page can be fetched again on revisit/retry.
  final Set<String> _prefetched = <String>{};

  String? _toast;
  Timer? _toastTimer;
  Timer? _autoTimer;
  final ScrollController _scroll = ScrollController();
  ScrollController _chaptersScroll = ScrollController();
  final PageController _paged = PageController();
  SharedPreferences? _prefs;

  String get _title => widget.args?.title ?? '';
  int? get _mediaId => widget.args?.mediaId;
  Chapter? get _chapter =>
      _chapterIndex >= 0 && _chapterIndex < _chapters.length
      ? _chapters[_chapterIndex]
      : null;
  int get _pageCount => _pages?.length ?? 0;
  num get _chapterNumber =>
      num.tryParse(_chapter?.number ?? '') ?? widget.args?.chapter ?? 1;
  DownloadEngine get _downloads => widget.downloads ?? downloadEngine;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _downloads.addListener(_rebuild);
    _init();
  }

  @override
  void dispose() {
    // The rest of the app is portrait-locked; never leak a reader
    // rotation lock into it.
    unawaited(
      SystemChrome.setPreferredOrientations(const [
        DeviceOrientation.portraitUp,
      ]),
    );
    _toastTimer?.cancel();
    _autoTimer?.cancel();
    _scroll.dispose();
    _chaptersScroll.dispose();
    _paged.dispose();
    _zoomTransform.dispose();
    _downloads.removeListener(_rebuild);
    super.dispose();
  }

  Object? _dlSignature;

  void _rebuild() {
    if (!mounted) return;
    // Download progress ticks must not rebuild the reader: only a
    // structural change (this chapter finishing/downloading) does.
    final signature = (
      _downloads.completed.length,
      _downloads.active.length,
      _downloads.queued.length,
      _downloads
          .completedFor(
            DownloadKind.chapter,
            _title,
            _chapterNumber,
            mediaId: _mediaId,
          )
          ?.id,
    );
    if (signature == _dlSignature) return;
    _dlSignature = signature;
    setState(() {});
  }

  // ------------------------------------------------------------ data

  Future<void> _init() async {
    if (_title.isEmpty) {
      setState(() {
        _loading = false;
        _unavailable = true;
      });
      return;
    }
    // Prefs load beside the chapter work, never in front of it.
    final prefsReady = _loadPrefs();
    // Downloaded chapter: open from disk first, no network in the
    // way. The chapter list fills in behind it when the backend
    // answers; offline, the single downloaded chapter is the list.
    if (widget.args?.localDir != null) {
      await prefsReady;
      if (!mounted) return;
      _chapters = [
        Chapter(
          widget.args?.chapterId ?? 'local',
          '${widget.args?.chapter ?? 1}',
          '',
          0,
          language: 'ar',
        ),
      ];
      _chapterIndex = 0;
      await _openChapter(0, resume: true);
      unawaited(_fillChaptersFromBackend());
      return;
    }
    try {
      // Details already resolved this work's chapter list: open the
      // tapped chapter's pages directly instead of re-searching the
      // title and re-fetching the whole list (same fix as episodes).
      // Only when the handed list really contains the tapped chapter;
      // otherwise resolve by title as before.
      final handed = widget.args?.resolvedChapters ?? const <Chapter>[];
      final handedHasChapter = handed.any(
        (c) =>
            c.id == widget.args?.chapterId ||
            num.tryParse(c.number) == widget.args?.chapter,
      );
      final chapters = handedHasChapter
          ? handed
          : widget.chaptersLoader != null
          ? await widget.chaptersLoader!(_title)
          : await arabicSource.chapters(
              _title,
              altTitles: widget.args?.altTitles ?? const [],
            );
      await prefsReady;
      if (!mounted) return;
      if (chapters.isEmpty) {
        // No list from the backend, but a downloaded copy may still
        // be on disk — read that instead of declaring unavailable.
        final downloaded = _downloads.completedFor(
          DownloadKind.chapter,
          _title,
          widget.args?.chapter ?? 1,
          mediaId: _mediaId,
        );
        if (downloaded?.filePath == null) {
          setState(() {
            _loading = false;
            _unavailable = true;
          });
          return;
        }
        _chapters = [
          Chapter(
            widget.args?.chapterId ?? 'local',
            '${widget.args?.chapter ?? 1}',
            '',
            0,
            language: 'ar',
          ),
        ];
        _chapterIndex = 0;
        await _openChapter(0, resume: true);
        return;
      }
      _chapters = chapters;
      _chapterIndex = _indexOfChapter();
      if (_chapterIndex < 0) {
        _chapters = [
          Chapter(
            widget.args?.chapterId ?? 'local',
            '${widget.args?.chapter ?? 1}',
            '',
            0,
            language: 'ar',
          ),
        ];
        _chapterIndex = 0;
      }
      await _openChapter(_chapterIndex, resume: true);
    } catch (_) {
      // Offline with a downloaded copy: open it; only a genuine
      // miss shows the failure state (whose retry re-runs _init).
      final downloaded = _downloads.completedFor(
        DownloadKind.chapter,
        _title,
        widget.args?.chapter ?? 1,
        mediaId: _mediaId,
      );
      if (downloaded?.filePath != null && mounted) {
        _chapters = [
          Chapter(
            widget.args?.chapterId ?? 'local',
            '${widget.args?.chapter ?? 1}',
            '',
            0,
            language: 'ar',
          ),
        ];
        _chapterIndex = 0;
        await _openChapter(0, resume: true);
        return;
      }
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  /// Behind a downloaded chapter: fill the real chapter list when
  /// the backend answers, keeping the open chapter current.
  Future<void> _fillChaptersFromBackend() async {
    try {
      final chapters = widget.chaptersLoader != null
          ? await widget.chaptersLoader!(_title)
          : await arabicSource.chapters(
              _title,
              altTitles: widget.args?.altTitles ?? const [],
            );
      if (!mounted || chapters.isEmpty) return;
      final currentNumber = _chapterNumber;
      setState(() {
        _chapters = chapters;
        final at = chapters.indexWhere(
          (c) => num.tryParse(c.number) == currentNumber,
        );
        if (at >= 0) _chapterIndex = at;
      });
    } catch (_) {
      // Offline: the downloaded chapter alone is the honest list.
    }
  }

  /// Retry from the failure state. When _init itself failed there
  /// is no chapter to reopen — re-run _init (the old retry called
  /// _openChapter(-1) and did nothing).
  void _retry() {
    if (_chapters.isEmpty || _chapterIndex < 0) {
      setState(() {
        _loading = true;
        _failed = false;
      });
      unawaited(_init());
    } else {
      unawaited(_openChapter(_chapterIndex, resume: true));
    }
  }

  int _indexOfChapter() {
    final id = widget.args?.chapterId;
    if (id != null) {
      final at = _chapters.indexWhere((c) => c.id == id);
      if (at >= 0) return at;
    }
    final want = widget.args?.chapter ?? 1;
    var best = -1;
    for (var i = 0; i < _chapters.length; i++) {
      final n = num.tryParse(_chapters[i].number);
      if (n == want) return i;
      if (n != null && n < want) best = i;
    }
    return best;
  }

  Future<void> _loadPrefs() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final p = _prefs!;
      _vertical = p.getBool('reader_vertical') ?? true;
      _rtl = p.getBool('reader_rtl') ?? true;
      _bg = p.getString('reader_bg') ?? 'black';
      _doubleTapZoom = p.getBool('reader_double_tap_zoom') ?? true;
      _hint = p.getBool('reader_hint_seen') != true;
      _scrollHide = p.getBool('reader_scroll_hide') ?? true;
      _rotation = p.getString('reader_rotation') ?? 'auto';
      _tapZonesReversed = p.getString('reader_tap_zones') == 'reverse';
      _sidePadding = (p.getDouble('reader_side_padding') ?? 0).clamp(0, 20);
      _borderCrop = p.getBool('reader_border_crop') ?? false;
      _applyRotation();
    } catch (_) {}
  }

  String get _bookmarkKey => AccountScope.key(
    'reader_bookmarks_${_mediaId ?? _title}_$_chapterNumber',
  );

  void _loadBookmarks() {
    _bookmarks.clear();
    try {
      for (final s in _prefs?.getStringList(_bookmarkKey) ?? const <String>[]) {
        final n = int.tryParse(s);
        if (n != null) _bookmarks.add(n);
      }
    } catch (_) {}
  }

  void _saveBookmarks() {
    try {
      _prefs?.setStringList(_bookmarkKey, [
        for (final n in _bookmarks.toList()..sort()) '$n',
      ]);
    } catch (_) {}
  }

  int _openGeneration = 0;

  Future<void> _openChapter(int index, {bool resume = false}) async {
    if (index < 0 || index >= _chapters.length) return;
    // Rapid chapter switches: only the last open may land.
    final generation = ++_openGeneration;
    setState(() {
      _chapterIndex = index;
      _pages = null;
      _loading = true;
      _failed = false;
      _unavailable = false;
      _page = 1;
      _sheet = '';
      _dropdown = '';
      _userScrolled = false;
      _transitioning = false;
      _lastPagedPage = 0;
      _chromeTracker.reset();
      _pageRetry.clear();
      _prefetched.clear();
    });
    _loadBookmarks();
    final chapter = _chapters[index];
    try {
      final List<ChapterPage> pages;
      final localDir = widget.args?.localDir;
      final downloaded = _downloads.completedFor(
        DownloadKind.chapter,
        _title,
        _chapterNumber,
        mediaId: _mediaId,
      );
      if (localDir != null &&
          num.tryParse(chapter.number) == widget.args?.chapter) {
        pages = await _localPages(localDir);
      } else if (downloaded?.filePath != null) {
        pages = await _localPages(downloaded!.filePath!);
      } else if (widget.pagesLoader != null) {
        pages = await widget.pagesLoader!(chapter);
      } else {
        pages = await mangaRepo.pages(
          chapter.id,
          title: _title,
          chapterNumber: chapter.number,
        );
      }
      if (!mounted || generation != _openGeneration) return;
      if (pages.isEmpty) {
        setState(() {
          _loading = false;
          _unavailable = true;
        });
        return;
      }
      var startPage = 1;
      if (resume && _mediaId != null) {
        try {
          final saved = await readingProgress.load(_mediaId!);
          if (saved != null &&
              num.tryParse(saved.chapterNumber) == _chapterNumber &&
              saved.scrollFraction > 0) {
            startPage = (1 + saved.scrollFraction * (pages.length - 1))
                .round()
                .clamp(1, pages.length);
          }
        } catch (_) {}
      }
      setState(() {
        _pages = pages;
        _loading = false;
        _page = startPage;
      });
      _recordOpen();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (startPage > 1) {
          if (_vertical && _scroll.hasClients) {
            _scroll.jumpTo(
              _scroll.position.maxScrollExtent *
                  ((startPage - 1) / pages.length),
            );
          } else if (!_vertical && _paged.hasClients) {
            _jumpPaged(startPage - 1);
          }
        }
        // Warm the cache around the page the reader opens on (the
        // resume page), current page first.
        _prefetch(startPage - 1);
      });
    } catch (_) {
      if (mounted && generation == _openGeneration) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  Future<List<ChapterPage>> _localPages(String dirPath) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return const [];
    final files = <File>[];
    await for (final e in dir.list(followLinks: false)) {
      // Page images only: a .part leftover is an unfinished page,
      // never a readable one.
      if (e is File && !e.path.endsWith('.part')) files.add(e);
    }
    files.sort((a, b) => a.path.compareTo(b.path));
    return [
      for (var i = 0; i < files.length; i++)
        ChapterPage(index: i, url: files[i].path),
    ];
  }

  void _recordOpen() {
    try {
      // Started only: opening (or half-reading) a chapter never
      // marks it — or any following chapter — as read. Marking
      // happens in _maybeMarkRead at the completion threshold.
      recordProgress(
        Media(_title, widget.args?.cover ?? '', id: _mediaId, manga: true),
        manga: true,
        position: '$_chapterNumber',
        chapterId: _chapter?.id,
      );
    } catch (_) {}
    // Resuming near the end of a chapter already read to there
    // completes it; a fresh open at page 1 does not.
    _maybeMarkRead();
  }

  /// Marks exactly the current chapter read once the user reaches
  /// 90% of it (page or scroll fraction; manga and manhwa alike).
  /// Following chapters are never marked by this.
  void _maybeMarkRead({double? scrollFraction}) {
    if (_pageCount == 0) return;
    // «تعليم عند 90%» off: only the actual last page / very end
    // marks the chapter read.
    if (!Prefs.markWatched90) {
      final atEnd = scrollFraction != null
          ? scrollFraction >= 0.999
          : _page >= _pageCount;
      if (!atEnd) return;
    } else if (!chapterReachedCompletion(
      page: _page,
      pageCount: _pageCount,
      scrollFraction: scrollFraction,
    )) {
      return;
    }
    final key = _chapter?.id ?? '$_chapterNumber';
    if (!_markedRead.add(key)) return;
    try {
      recordProgress(
        Media(_title, widget.args?.cover ?? '', id: _mediaId, manga: true),
        manga: true,
        position: '$_chapterNumber',
        chapterId: _chapter?.id,
        completed: true,
      );
    } catch (_) {}
  }

  void _savePosition() {
    final id = _mediaId;
    if (id == null || _pageCount == 0) return;
    final fraction = _pageCount <= 1
        ? 0.0
        : ((_page - 1) / (_pageCount - 1)).clamp(0.0, 1.0);
    unawaited(
      readingProgress.save(
        id,
        ReadingPosition(_chapter?.id ?? '', '$_chapterNumber', fraction),
      ),
    );
  }

  void _setPage(int page) {
    final clamped = page.clamp(1, _pageCount == 0 ? 1 : _pageCount);
    if (clamped == _page) return;
    setState(() => _page = clamped);
    _savePosition();
    _maybeMarkRead();
    _prefetch(clamped - 1);
  }

  void _onScroll() {
    if (!_vertical || !_scroll.hasClients || _pageCount == 0) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final fraction = (_scroll.offset / max).clamp(0.0, 1.0);
    final page = (1 + fraction * _pageCount).floor().clamp(1, _pageCount);
    if (page != _page) {
      setState(() => _page = page);
      _savePosition();
      _prefetch(page - 1);
    }
    // Vertical strips (manhwa): scroll fraction is the honest
    // measure, checked even when the derived page did not change.
    _maybeMarkRead(scrollFraction: fraction);
  }

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Stack(
        children: [
          Material(
            color: _bgColour,
            // Expand: every child here is Positioned, and a Stack
            // with one non-positioned child (the auto-scroll pill's
            // shrink when chrome hides) sizes to THAT child — the
            // whole reader collapsed to a black screen with no way
            // to tap the chrome back.
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _onStageScroll,
                    child: _stage(),
                  ),
                ),
                _topBar(),
                if (_pageCount > 0) _bottomBar(),
                if (!_chrome && _pagePill && _pageCount > 0) _pagePillView(),
                if (_chrome && _pageCount > 0) _autoPill(),
                if (_hint && _pageCount > 0) _hintOverlay(),
                if (_zoomed && _pageCount > 0) _zoomOverlay(),
                if (_dropdown.isNotEmpty) _dropdownBackdrop(),
                if (_dropdown.isNotEmpty) _dropdownView(),
              ],
            ),
          ),
          if (_sheet.isNotEmpty) _backdrop(),
          if (_sheet.isNotEmpty) _sheetView(),
          if (_toast != null) _toastView(_toast!),
        ],
      ),
    );
  }

  Color get _bgColour => switch (_bg) {
    'gray' => const Color(0xFF333338),
    'white' => const Color(0xFFF2F2F4),
    'sepia' => const Color(0xFFE6D7B8),
    _ => _C.stage,
  };

  Widget _stage() {
    if (_loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SakuraLoading(size: 72, petalCount: 22),
            SizedBox(height: 14),
            Text(
              'نجهّز الفصل…',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: _C.muted,
              ),
            ),
          ],
        ),
      );
    }
    if (_unavailable) {
      return _stateView(
        icon: 'circle-alert',
        title: 'لا توجد ترجمة عربية لهذا العمل بعد',
        body: 'Anivio يعرض الفصول المترجمة للعربية فقط، وهذا العمل ما وصلته فصول عربية حتى الآن.',
        key: const ValueKey('readerUnavailable'),
      );
    }
    if (_failed) {
      return _stateView(
        icon: 'wifi-off',
        title: 'تعذّر تحميل الفصل',
        body: 'تحقق من الاتصال وحاول مجددًا.',
        key: const ValueKey('readerError'),
        onRetry: _retry,
      );
    }
    return _vertical ? _verticalView() : _pagedView();
  }

  Widget _stateView({
    required String icon,
    required String title,
    required String body,
    required Key key,
    VoidCallback? onRetry,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnivioIcon(icon, size: 40, color: _C.crimson2),
            const SizedBox(height: 14),
            Text(
              title,
              key: key,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 17,
                fontWeight: FontWeight.w900,
                color: _C.txt,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                height: 1.75,
                fontWeight: FontWeight.w500,
                color: _C.muted,
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 18),
              GestureDetector(
                onTap: onRetry,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  decoration: BoxDecoration(
                    color: _C.crimson,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Center(
                    widthFactor: 1,
                    child: Text(
                      'حاول مجددًا',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ pages

  /// Decode-width cap for a page bitmap: the screen width in physical
  /// pixels, clamped to ~1200 so a multi-megabyte page is never decoded
  /// at full source size just to be shown fit-to-width. Paged/zoom
  /// ([highRes]) decodes larger (up to 1600) so pinch zoom stays sharp.
  int _decodeWidth({bool highRes = false}) {
    final mq = MediaQuery.of(context);
    final physical = mq.size.width * mq.devicePixelRatio;
    return (highRes ? physical * 1.5 : physical).round().clamp(
      320,
      highRes ? 1600 : 1200,
    );
  }

  /// Prefetch the window around [currentIndex] (0-based) into the disk
  /// + memory cache, current page first. Deduped per url+decode width;
  /// local (downloaded) pages need no prefetch. The provider is wrapped
  /// in the same [ResizeImage] cap the page widget uses, so prefetched
  /// pages are decoded at display size, not full source size.
  void _prefetch(int currentIndex) {
    final pages = _pages;
    if (!mounted || pages == null || pages.isEmpty) return;
    final width = _decodeWidth(highRes: !_vertical);
    for (final i in readerPrefetchIndices(currentIndex, pages.length)) {
      final page = pages[i];
      if (!page.url.startsWith('http')) continue;
      final key = '${page.url}@$width';
      if (!_prefetched.add(key)) continue;
      unawaited(
        precacheImage(
          ResizeImage(
            CachedNetworkImageProvider(
              page.url,
              headers: page.headers.isEmpty ? null : page.headers,
            ),
            width: width,
          ),
          context,
          onError: (_, _) => _prefetched.remove(key),
        ),
      );
    }
  }

  /// Border crop: a fixed-percentage edge crop (scale + clip) that
  /// removes the uniform white/black frame many pages carry. It is
  /// a real visual crop, not content-aware border detection — that
  /// belongs to the reader-engine pass.
  Widget _maybeCrop(Widget child) {
    if (!_borderCrop) return child;
    return ClipRect(child: Transform.scale(scale: 1.045, child: child));
  }

  double get _sidePaddingPx =>
      MediaQuery.of(context).size.width * _sidePadding / 100;

  Widget _pageImage(
    int index, {
    BoxFit fit = BoxFit.fitWidth,
    bool highRes = false,
  }) {
    final page = _pages![index];
    final retry = _pageRetry[index] ?? 0;
    final width = _decodeWidth(highRes: highRes);
    if (!page.url.startsWith('http')) {
      return Image.file(
        File(page.url),
        key: ValueKey('page-$index-$retry'),
        fit: fit,
        cacheWidth: width,
        errorBuilder: (_, _, _) => _pageError(index),
      );
    }
    // Disk-cached: reopening a chapter (or revisiting a page) does not
    // re-download multi-megabyte pages. Headers ride along for sources
    // that gate page URLs (e.g. Referer).
    return CachedNetworkImage(
      key: ValueKey('page-$index-$retry'),
      imageUrl: page.url,
      httpHeaders: page.headers.isEmpty ? null : page.headers,
      fit: fit,
      memCacheWidth: width,
      fadeInDuration: const Duration(milliseconds: 150),
      placeholder: (_, _) => const AspectRatio(
        aspectRatio: 600 / 880,
        child: Center(child: SakuraLoading(size: 56)),
      ),
      errorWidget: (_, _, _) => _pageError(index),
    );
  }

  /// Retry a failed page: evict its (possibly corrupt/partial) cache
  /// entry first so the retry really re-downloads instead of serving
  /// the same broken file, then re-key the page widget.
  Future<void> _retryPage(int index) async {
    final page = _pages?[index];
    if (page != null && page.url.startsWith('http')) {
      _prefetched.removeWhere((k) => k.startsWith('${page.url}@'));
      try {
        await CachedNetworkImage.evictFromCache(page.url);
        // The page is displayed through a ResizeImage cap; evict those
        // memory entries too (both caps, whichever mode failed).
        for (final width in {_decodeWidth(), _decodeWidth(highRes: true)}) {
          await ResizeImage(
            CachedNetworkImageProvider(
              page.url,
              headers: page.headers.isEmpty ? null : page.headers,
            ),
            width: width,
          ).evict();
        }
      } catch (_) {}
    }
    if (mounted) {
      setState(() => _pageRetry[index] = (_pageRetry[index] ?? 0) + 1);
    }
  }

  Widget _pageError(int index) {
    return AspectRatio(
      aspectRatio: 600 / 880,
      child: Container(
        color: const Color(0xFF111116),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const AnivioIcon('image', size: 34, color: _C.faint),
            const SizedBox(height: 10),
            Text(
              'تعذّر تحميل الصفحة ${index + 1}',
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: _C.muted,
              ),
            ),
            const SizedBox(height: 12),
            GestureDetector(
              onTap: () => unawaited(_retryPage(index)),
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(horizontal: 22),
                decoration: BoxDecoration(
                  color: _C.crimson,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Center(
                  widthFactor: 1,
                  child: Text(
                    'حاول مجددًا',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFFFFFFF),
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

  Widget _verticalView() {
    return Listener(
      onPointerDown: (e) {
        _stagePointers.add(e.pointer);
        if (_stagePointers.length >= 2 && !_zoomed) _openZoom();
      },
      onPointerUp: (e) => _stagePointers.remove(e.pointer),
      onPointerCancel: (e) => _stagePointers.remove(e.pointer),
      child: GestureDetector(
        // Opaque: a tap anywhere on the stage is heard, even on a
        // still-loading placeholder or the gaps between pages —
        // deferring to the child left those taps dead and the hidden
        // chrome unrecoverable (stuck black screen). Centre third
        // toggles chrome (manual override); side zones page-scroll.
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final width = MediaQuery.of(context).size.width;
          final x = d.globalPosition.dx;
          if (x > width / 3 && x < width * 2 / 3) {
            _toggleChromeByTap();
            return;
          }
          _verticalTapScroll(forward: _tapIsForward(x, width));
        },
        // Lazy builder with a bounded cache extent: only the visible pages
        // (plus ~two screens of lookahead, already prefetched to disk) are
        // built/decoded. The old SingleChildScrollView+Column built every
        // page at once, so all ~17 multi-megabyte pages downloaded and
        // decoded in contention and page 1 waited behind all of them.
        // Items: header spacer, pages, transition page, bottom spacer.
        // Scroll position math stays scroll-fraction based (see _onScroll).
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: _sidePaddingPx),
          child: ListView.builder(
            controller: _scroll,
            scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
            itemCount: _pageCount + 3,
            itemBuilder: (context, i) {
              if (i == 0) return const SizedBox(height: 58);
              if (i <= _pageCount) {
                // Double-tap zooms THIS page, not whichever page the
                // scroll fraction happens to call current.
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: _doubleTapZoom ? () => _openZoom(i - 1) : null,
                  child: SizedBox(
                    width: double.infinity,
                    child: _maybeCrop(_pageImage(i - 1)),
                  ),
                );
              }
              if (i == _pageCount + 1) return _transitionPage();
              return const SizedBox(height: 24);
            },
          ),
        ),
      ),
    );
  }

  /// Which side tap means "forward": reading direction decides
  /// (RTL manga forwards on the left), the tap-zones setting can
  /// reverse it.
  bool _tapIsForward(double x, double width) {
    final forwardOnLeft = _rtl != _tapZonesReversed;
    return forwardOnLeft ? x < width / 2 : x > width / 2;
  }

  void _verticalTapScroll({required bool forward}) {
    if (!_scroll.hasClients) return;
    final viewport = _scroll.position.viewportDimension;
    final target =
        (_scroll.offset + (forward ? viewport * 0.85 : -viewport * 0.85)).clamp(
          0.0,
          _scroll.position.maxScrollExtent,
        );
    unawaited(
      _scroll.animateTo(
        target,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  Widget _pagedView() {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: _sidePaddingPx),
      child: PageView.builder(
        controller: _paged,
        reverse: !_rtl,
        // One extra page: the black chapter-transition page.
        itemCount: _pageCount + 1,
        onPageChanged: (i) {
          final previous = _lastPagedPage;
          _lastPagedPage = i;
          if (i < _pageCount) _setPage(i + 1);
          // Paged analogue of scroll-hide: turning forward hides all
          // chrome, turning back shows it. Programmatic jumps (slider
          // seek, resume, bookmark, mode switch) never hide it.
          if (_programmaticPageJump) {
            _programmaticPageJump = false;
          } else if (_scrollHide && _sheet.isEmpty && _dropdown.isEmpty) {
            if (i > previous) _applyScrollChrome(false);
            if (i < previous) _applyScrollChrome(true);
          }
        },
        itemBuilder: (context, i) {
          if (i >= _pageCount) return _transitionPage(paged: true);
          return LayoutBuilder(
            builder: (context, box) {
              return Listener(
                onPointerDown: (e) {
                  _stagePointers.add(e.pointer);
                  if (_stagePointers.length >= 2 && !_zoomed) _openZoom(i);
                },
                onPointerUp: (e) => _stagePointers.remove(e.pointer),
                onPointerCancel: (e) => _stagePointers.remove(e.pointer),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: _doubleTapZoom ? () => _openZoom(i) : null,
                  onTapUp: (d) {
                    final x = d.localPosition.dx;
                    if (x > box.maxWidth / 3 && x < box.maxWidth * 2 / 3) {
                      _toggleChromeByTap();
                      return;
                    }
                    _turn(_tapIsForward(x, box.maxWidth));
                  },
                  child: Center(
                    child: _maybeCrop(
                      _pageImage(i, fit: BoxFit.contain, highRes: true),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  void _jumpPaged(int pageIndex) {
    _programmaticPageJump = true;
    _paged.jumpToPage(pageIndex);
    // If the jump landed on the same page no onPageChanged fires to
    // clear the flag; clear it after the frame either way.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _programmaticPageJump = false;
    });
  }

  void _turn(bool forward) {
    final target = (_page + (forward ? 1 : -1)).clamp(1, _pageCount + 1);
    if (!_vertical && _paged.hasClients) {
      _paged.animateToPage(
        target - 1,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
    if (target <= _pageCount) _setPage(target);
  }

  Chapter? get _nextChapter => _chapterIndex + 1 < _chapters.length
      ? _chapters[_chapterIndex + 1]
      : null;

  /// Black chapter-transition page: end of this chapter, the real
  /// next chapter named, and (vertical) scrolling through it flows
  /// straight into the next chapter — see _onStageScroll.
  Widget _transitionPage({bool paged = false}) {
    final next = _nextChapter;
    final height = MediaQuery.of(context).size.height * (paged ? 1 : 0.72);
    return Container(
      key: const ValueKey('readerTransition'),
      width: double.infinity,
      constraints: BoxConstraints(minHeight: height),
      color: const Color(0xFF000000),
      padding: const EdgeInsets.fromLTRB(28, 40, 28, 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: const Color(0x24E11D48),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0x59E11D48)),
            ),
            child: const Center(
              child: AnivioIcon('check', size: 26, color: _C.crimson2),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'انتهى الفصل $_chapterNumber',
            style: const TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 21,
              fontWeight: FontWeight.w900,
              color: _C.txt,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            next == null
                ? 'هذا آخر فصل عربي متاح حتى الآن'
                : 'التالي: الفصل ${next.number}${next.title.trim().isNotEmpty ? ' — ${next.title.trim()}' : ''}',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14,
              height: 1.7,
              fontWeight: FontWeight.w500,
              color: _C.muted,
            ),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: _endButton(
                  next == null ? 'آخر فصل متاح' : 'الفصل التالي',
                  primary: next != null,
                  onTap: next == null
                      ? () => _showToast('هذا آخر فصل عربي متاح حتى الآن')
                      : () => _openChapter(_chapterIndex + 1),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _endButton(
                  'قائمة الفصول',
                  primary: false,
                  onTap: () => _openDropdown('chapters'),
                ),
              ),
            ],
          ),
          if (next != null && !paged) ...[
            const SizedBox(height: 18),
            const Text(
              'أو كمّل التمرير ويبدأ الفصل التالي مباشرة',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: _C.faint,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _endButton(
    String label, {
    required bool primary,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        decoration: BoxDecoration(
          color: primary ? _C.crimson : const Color(0x12FFFFFF),
          borderRadius: BorderRadius.circular(16),
          border: primary ? null : Border.all(color: _C.glassLine),
        ),
        child: Center(
          child: Text(
            label,
            style: const TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: Color(0xFFFFFFFF),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ chrome

  // ------------------------------------------------------------ chrome v2

  /// Floating glass surface: real backdrop blur over the page, near-
  /// black tint, hairline border. Anivio identity, not Tachimanga's.
  Widget _glass({
    required Widget child,
    double radius = 26,
    EdgeInsetsGeometry? padding,
  }) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: const Color(0xB30C0C10),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: _C.glassLine),
          ),
          child: child,
        ),
      ),
    );
  }

  /// Chrome show/hide motion: slide + fade, and hidden chrome never
  /// intercepts taps meant for the page.
  Widget _chromeWrap({
    required Key key,
    required bool top,
    required Widget child,
  }) {
    return IgnorePointer(
      key: key,
      ignoring: !_chrome,
      child: AnimatedSlide(
        offset: _chrome ? Offset.zero : Offset(0, top ? -0.4 : 0.4),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: _chrome ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: child,
        ),
      ),
    );
  }

  /// Centre-tap manual override: hiding by tap keeps the page pill;
  /// showing restores everything.
  void _toggleChromeByTap() {
    _chromeTracker.reset();
    setState(() {
      _chrome = !_chrome;
      _pagePill = !_chrome;
      if (_chrome) _dropdown = '';
    });
  }

  /// Scroll-driven chrome: down hides ALL chrome including the page
  /// pill, up shows it. Sheets/dropdowns/zoom/hint are exempt — the
  /// caller checks before feeding deltas.
  void _applyScrollChrome(bool show) {
    if (_chrome == show && (show || !_pagePill)) return;
    setState(() {
      _chrome = show;
      if (!show) {
        _pagePill = false;
        _dropdown = '';
      }
    });
  }

  bool get _chromeExempt =>
      _sheet.isNotEmpty || _dropdown.isNotEmpty || _zoomed || _hint;

  bool _onStageScroll(ScrollNotification n) {
    if (!_vertical || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _userScrolled = true;
      if (_scrollHide && !_chromeExempt) {
        final show = _chromeTracker.add(n.scrollDelta ?? 0);
        if (show != null) _applyScrollChrome(show);
      }
    }
    // Seamless chapter flow: scrolling through the black transition
    // page to the very bottom opens the next chapter directly.
    if (n is ScrollEndNotification &&
        _userScrolled &&
        !_transitioning &&
        _chromeExempt == false &&
        n.metrics.extentAfter < 6 &&
        _nextChapter != null) {
      _transitioning = true;
      unawaited(_openChapter(_chapterIndex + 1));
    }
    return false;
  }

  void _openDropdown(String name) {
    if (name == 'chapters') {
      // Park the list at the current chapter (newest first, so its
      // row sits at length-1-index; ~64px per row), with context.
      _chaptersScroll.dispose();
      final row = _chapters.length - 1 - _chapterIndex;
      _chaptersScroll = ScrollController(
        initialScrollOffset: row <= 1 ? 0 : (row - 1) * 64.0,
      );
    }
    _chromeTracker.reset();
    setState(() {
      _dropdown = _dropdown == name ? '' : name;
      if (_dropdown.isNotEmpty) _chrome = true;
    });
  }

  Widget _dropdownBackdrop() {
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _dropdown = ''),
        child: const ColoredBox(color: Color(0x00000000)),
      ),
    );
  }

  Widget _dropdownView() {
    final media = MediaQuery.of(context);
    final top = media.padding.top + 72;
    if (_dropdown == 'menu') {
      // … menu: share only. No source name, no source URL, no
      // open-in-web — sources stay hidden and nothing leaves the app.
      return PositionedDirectional(
        top: top,
        end: 14,
        width: 236,
        child: _glass(
          radius: 22,
          padding: const EdgeInsets.all(6),
          child: GestureDetector(
            key: const ValueKey('readerShare'),
            onTap: _shareChapter,
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: const Row(
                children: [
                  AnivioIcon('share-2', size: 20, color: _C.crimson2),
                  SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'مشاركة',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: _C.txt,
                          ),
                        ),
                        Text(
                          'نسخ عنوان الفصل',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: _C.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return Positioned(
      top: top,
      left: 14,
      right: 14,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.58),
        child: _glass(
          radius: 26,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(text: 'الفصول'),
                            TextSpan(
                              text: '  ${_chapters.length}',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                color: _C.muted,
                              ),
                            ),
                          ],
                        ),
                        style: const TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          color: _C.txt,
                        ),
                      ),
                    ),
                    _iconButton(
                      'x',
                      onTap: () => setState(() => _dropdown = ''),
                    ),
                  ],
                ),
              ),
              Flexible(child: _chaptersBody()),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _shareChapter() async {
    setState(() => _dropdown = '');
    final chapterTitle = _chapter?.title.trim() ?? '';
    final text =
        '$_title — الفصل $_chapterNumber${chapterTitle.isNotEmpty ? ' — $chapterTitle' : ''}';
    try {
      await Clipboard.setData(ClipboardData(text: text));
      _showToast('نُسخ عنوان الفصل للمشاركة');
    } catch (_) {
      _showToast('تعذّر النسخ');
    }
  }

  Widget _topBar() {
    final media = MediaQuery.of(context);
    return Positioned(
      top: media.padding.top + 10,
      left: 14,
      right: 14,
      child: _chromeWrap(
        key: const ValueKey('readerTopChrome'),
        top: true,
        child: Row(
          children: [
            _glass(
              radius: 24,
              child: _iconButton(
                'chevron-right',
                key: const ValueKey('readerBack'),
                onTap: widget.onBack,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: GestureDetector(
                key: const ValueKey('readerChapterPill'),
                onTap: _chapters.isEmpty
                    ? null
                    : () => _openDropdown('chapters'),
                behavior: HitTestBehavior.opaque,
                child: _glass(
                  radius: 24,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _title,
                              textDirection: TextDirection.ltr,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: AnivioType.latinFace,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                height: 1.2,
                                letterSpacing: 0.3,
                                color: _C.muted,
                              ),
                            ),
                            Text(
                              'الفصل $_chapterNumber${(_chapter?.title.trim().isNotEmpty ?? false) ? ' • ${_chapter!.title.trim()}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                height: 1.25,
                                color: _C.txt,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      AnivioIcon(
                        'chevron-down',
                        size: 18,
                        color: _dropdown == 'chapters' ? _C.crimson2 : _C.muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            _glass(
              radius: 24,
              child: _iconButton(
                'ellipsis',
                key: const ValueKey('readerMoreMenu'),
                on: _dropdown == 'menu',
                onTap: () => _openDropdown('menu'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadChapter() async {
    if (_pages == null || _pages!.isEmpty) return;
    if (_downloads.completedFor(
          DownloadKind.chapter,
          _title,
          _chapterNumber,
          mediaId: _mediaId,
        ) !=
        null) {
      _showToast('الفصل منزّل على جهازك');
      return;
    }
    try {
      await _downloads.enqueueChapter(
        mediaId: _mediaId,
        title: _title,
        poster: widget.args?.cover ?? '',
        chapter: _chapterNumber,
        pages: _pages!,
      );
      _showToast('بدأ تنزيل الفصل $_chapterNumber');
    } catch (_) {
      _showToast('تعذّر بدء التنزيل');
    }
  }

  Widget _iconButton(
    String icon, {
    Key? key,
    VoidCallback? onTap,
    bool on = false,
    bool dimmed = false,
    int badge = 0,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 46,
        height: 46,
        child: Stack(
          children: [
            Center(
              child: AnivioIcon(
                icon,
                size: 22,
                color: dimmed
                    ? _C.faint
                    : on
                    ? _C.crimson2
                    : _C.iconBtn,
                filled: on && icon == 'bookmark',
              ),
            ),
            if (badge > 0)
              PositionedDirectional(
                top: 4,
                end: 4,
                child: Container(
                  constraints: const BoxConstraints(minWidth: 16),
                  height: 16,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  decoration: BoxDecoration(
                    color: _C.crimson,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Center(
                    child: Text(
                      '$badge',
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFFFFFFF),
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

  void _prevChapterTap() {
    if (_chapterIndex <= 0) {
      _showToast('هذا أول فصل');
      return;
    }
    unawaited(_openChapter(_chapterIndex - 1));
  }

  void _nextChapterTap() {
    if (_nextChapter == null) {
      _showToast('هذا آخر فصل عربي متاح حتى الآن');
      return;
    }
    unawaited(_openChapter(_chapterIndex + 1));
  }

  Widget _bottomBar() {
    final media = MediaQuery.of(context);
    return Positioned(
      bottom: media.padding.bottom + 14,
      left: 14,
      right: 14,
      child: _chromeWrap(
        key: const ValueKey('readerBottomChrome'),
        top: false,
        child: _glass(
          radius: 28,
          padding: const EdgeInsets.all(6),
          child: Row(
            children: [
              _iconButton(
                'settings',
                key: const ValueKey('readerSettingsGear'),
                onTap: () => _openSheet('settings'),
              ),
              _iconButton(
                'bookmark',
                key: const ValueKey('readerBookmark'),
                on: _bookmarks.contains(_page),
                badge: _bookmarks.length,
                onTap: _toggleBookmark,
              ),
              // RTL: previous chapter points right (backwards),
              // next chapter points left (forwards).
              _iconButton(
                'chevron-right',
                key: const ValueKey('readerPrevChapter'),
                dimmed: _chapterIndex <= 0,
                onTap: _prevChapterTap,
              ),
              Expanded(child: _sliderPill()),
              _iconButton(
                'chevron-left',
                key: const ValueKey('readerNextChapter'),
                dimmed: _nextChapter == null,
                onTap: _nextChapterTap,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Wide page-slider pill: slider + current/total inside one glass
  /// pill. Fill grows from the reading-start edge (right in RTL).
  Widget _sliderPill() {
    return Container(
      key: const ValueKey('readerSliderPill'),
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: const Color(0x14FFFFFF),
        borderRadius: BorderRadius.circular(23),
        border: Border.all(color: _C.glassLine),
      ),
      child: Row(
        children: [
          Expanded(child: _slider()),
          const SizedBox(width: 10),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$_page'),
                TextSpan(
                  text: ' / $_pageCount',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: _C.faint,
                  ),
                ),
              ],
            ),
            key: const ValueKey('readerPageCounter'),
            textDirection: TextDirection.ltr,
            style: const TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: _C.txt,
            ),
          ),
        ],
      ),
    );
  }

  /// Small page pill that survives a centre-tap chrome hide (never a
  /// scroll hide — that hides everything).
  Widget _pagePillView() {
    final media = MediaQuery.of(context);
    return Positioned(
      bottom: media.padding.bottom + 18,
      left: 0,
      right: 0,
      child: Center(
        child: _glass(
          radius: 999,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Text(
            '$_page / $_pageCount',
            key: const ValueKey('readerPagePill'),
            textDirection: TextDirection.ltr,
            style: const TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: _C.txt,
            ),
          ),
        ),
      ),
    );
  }

  Widget _slider() {
    // Fill/thumb grow from the reading-start edge: right in RTL
    // reading, left in LTR — matching readerPageForBarTap's ratio.
    final startAlign = _rtl ? Alignment.centerRight : Alignment.centerLeft;
    final endAlign = _rtl ? Alignment.centerLeft : Alignment.centerRight;
    return LayoutBuilder(
      builder: (context, box) {
        final t = _pageCount <= 1 ? 0.0 : (_page - 1) / (_pageCount - 1);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (d) =>
              _seekTo(d.localPosition.dx, box.maxWidth),
          onTapDown: (d) => _seekTo(d.localPosition.dx, box.maxWidth),
          child: SizedBox(
            height: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: const Color(0x29FFFFFF),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                Align(
                  alignment: startAlign,
                  child: FractionallySizedBox(
                    widthFactor: t.clamp(0.0, 1.0),
                    child: Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: _C.crimson,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: startAlign,
                  child: FractionallySizedBox(
                    widthFactor: t.clamp(0.0, 1.0),
                    child: Align(
                      alignment: endAlign,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFFFF),
                          shape: BoxShape.circle,
                          border: Border.all(color: _C.crimson, width: 3),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _seekTo(double dx, double width) {
    if (width <= 0 || _pageCount == 0) return;
    final page = readerPageForBarTap(
      dx: dx,
      width: width,
      rtl: _rtl,
      pageCount: _pageCount,
    );
    _setPage(page);
    if (!_vertical && _paged.hasClients) {
      _jumpPaged(_page - 1);
    } else if (_vertical && _scroll.hasClients) {
      final max = _scroll.position.maxScrollExtent;
      _scroll.jumpTo(max * ((_page - 1) / _pageCount));
    }
  }

  Widget _autoPill() {
    return PositionedDirectional(
      start: 16,
      bottom: MediaQuery.of(context).padding.bottom + 86,
      child: GestureDetector(
        onTap: _toggleAuto,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.fromLTRB(11, 9, 15, 9),
          decoration: BoxDecoration(
            color: _C.glass,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(
              color: _auto ? const Color(0x8CE11D48) : _C.glassLine,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: const BoxDecoration(
                  color: _C.crimson,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: AnivioIcon(
                    _auto ? 'pause' : 'play',
                    size: 15,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              const Text(
                'تمرير تلقائي',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: _C.txt,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                _auto ? 'متوسط' : 'إيقاف',
                style: const TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: _C.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ behaviour

  void _toggleMode() {
    setState(() => _vertical = !_vertical);
    _prefs?.setBool('reader_vertical', _vertical);
    _restartAuto();
    _showToast(_vertical ? 'وضع عمودي' : 'وضع الصفحات');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_vertical && _paged.hasClients) _jumpPaged(_page - 1);
      if (_vertical && _scroll.hasClients && _pageCount > 0) {
        _scroll.jumpTo(
          _scroll.position.maxScrollExtent * ((_page - 1) / _pageCount),
        );
      }
      // The other mode decodes at a different cap; warm that variant.
      _prefetch(_page - 1);
    });
  }

  void _toggleAuto() {
    setState(() => _auto = !_auto);
    _restartAuto();
  }

  void _restartAuto() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (!_auto) return;
    if (_vertical) {
      _autoTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
        if (!_scroll.hasClients) return;
        if (_scrollHide && _chrome && _sheet.isEmpty) {
          _applyScrollChrome(false);
        }
        final max = _scroll.position.maxScrollExtent;
        if (_scroll.offset >= max) {
          _stopAuto();
          return;
        }
        _scroll.jumpTo((_scroll.offset + 1.4).clamp(0, max));
      });
    } else {
      // Page mode: one page per reading beat, stopping at the end
      // (the old 40ms tick flipped the chapter in a second).
      _autoTimer = Timer.periodic(readerAutoPageInterval, (_) {
        if (_page >= _pageCount) {
          _stopAuto();
          return;
        }
        _turn(true);
      });
    }
  }

  void _stopAuto() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (mounted && _auto) setState(() => _auto = false);
  }

  void _toggleBookmark() {
    setState(() {
      if (!_bookmarks.remove(_page)) _bookmarks.add(_page);
    });
    _saveBookmarks();
    _showToast(
      _bookmarks.contains(_page) ? 'انحفظت الصفحة $_page' : 'انشالت العلامة',
    );
  }

  void _openSheet(String name) {
    _chromeTracker.reset();
    setState(() {
      _sheet = name;
      if (name.isNotEmpty) _dropdown = '';
    });
  }

  void _applyRotation() {
    unawaited(
      SystemChrome.setPreferredOrientations(switch (_rotation) {
        'portrait' => const [DeviceOrientation.portraitUp],
        'landscape' => const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
        _ => const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ],
      }),
    );
  }

  void _showToast(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 1800), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  // ------------------------------------------------------------ overlays

  Widget _hintOverlay() {
    return Positioned.fill(
      child: Container(
        color: const Color(0x75000000),
        child: Stack(
          children: [
            Row(
              children: [
                _hintZone('chevron-right', 'السابق', 'المس هنا للتنقل'),
                _hintZone(
                  'hand',
                  'اللوحة',
                  'المس الوسط لإظهار أو إخفاء الأدوات',
                ),
                _hintZone('chevron-left', 'التالي', 'المس هنا للتنقل'),
              ],
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 112,
              child: Center(
                child: GestureDetector(
                  onTap: () {
                    setState(() => _hint = false);
                    _prefs?.setBool('reader_hint_seen', true);
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 34,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: _C.crimson,
                      borderRadius: BorderRadius.circular(26),
                    ),
                    child: const Text(
                      'فهمت، يالله نقرأ',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFFFFFFFF),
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

  Widget _hintZone(String icon, String title, String note) {
    return Expanded(
      child: Container(
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: Color(0x59FFFFFF))),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: const Color(0x24FFFFFF),
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0x4DFFFFFF)),
              ),
              child: Center(
                child: AnivioIcon(
                  icon,
                  size: 22,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: Color(0xFFFFFFFF),
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(
                note,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 12.5,
                  height: 1.6,
                  fontWeight: FontWeight.w500,
                  color: Color(0xC7FFFFFF),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openZoom([int? index]) {
    if (_pageCount == 0) return;
    // Open already zoomed (2x, centred) on the exact page that was
    // tapped/pinched: opening at scale 1 over a black backdrop, or
    // on a different page, read as a stuck black screen.
    final size = MediaQuery.of(context).size;
    _zoomTransform.value = Matrix4.identity()
      ..translateByDouble(-size.width / 2, -size.height / 2, 0, 1)
      ..scaleByDouble(2, 2, 2, 1);
    setState(() {
      _zoomPage = (index ?? _page - 1).clamp(0, _pageCount - 1);
      _zoomed = true;
      _chrome = true;
    });
  }

  void _closeZoom() {
    _zoomTransform.value = Matrix4.identity();
    setState(() => _zoomed = false);
  }

  Widget _zoomOverlay() {
    return Positioned.fill(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closeZoom();
        },
        child: Container(
          color: const Color(0xE6050505),
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  // No onDoubleTap here: a single tap must close at
                  // once, never wait out a double-tap arena.
                  onTap: _closeZoom,
                  child: InteractiveViewer(
                    transformationController: _zoomTransform,
                    minScale: 1,
                    maxScale: 4,
                    onInteractionEnd: (_) {
                      if (_zoomTransform.value.getMaxScaleOnAxis() <= 1.05) {
                        _closeZoom();
                      }
                    },
                    child: Center(
                      child: _pageImage(
                        _zoomPage.clamp(0, _pageCount - 1),
                        fit: BoxFit.contain,
                        highRes: true,
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 18,
                left: 14,
                child: _iconButton('x', onTap: _closeZoom),
              ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 28,
                child: Text(
                  'قرّب بإصبعين — المس أي مكان أو ✕ للإغلاق',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: Color(0xB3FFFFFF),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toastView(String text) {
    return Positioned(
      top: 118,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
            decoration: BoxDecoration(
              color: const Color(0xEB14141A),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: _C.glassLine),
            ),
            child: Text(
              text,
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: Color(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _backdrop() {
    return Positioned.fill(
      child: GestureDetector(
        onTap: () => _openSheet(''),
        child: Container(color: const Color(0x8C000000)),
      ),
    );
  }

  Widget _sheetView() {
    final title = switch (_sheet) {
      'bookmarks' => 'العلامات المرجعية',
      _ => 'إعدادات القارئ',
    };
    final sub = switch (_sheet) {
      'bookmarks' => _bookmarks.isEmpty ? '' : '${_bookmarks.length}',
      _ => '',
    };
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final available =
        media.size.height -
        keyboard -
        (keyboard > 0 ? media.viewPadding.top + 12 : 0);
    return Positioned(
      left: 0,
      right: 0,
      // Built outside AnivioSheetLayer, so lift it above the
      // keyboard the same way the layer does.
      bottom: keyboard,
      child: AnivioSheetChromeGate(
        onDismiss: () => _openSheet(''),
        child: AnivioSheetDrag(
          onDismiss: () => _openSheet(''),
          child: AnivioSheetKeyboardReveal(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: (media.size.height * 0.86).clamp(
                  0.0,
                  available < 0 ? 0.0 : available,
                ),
              ),
              child: Container(
                decoration: const BoxDecoration(
                  color: _C.sheetBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
                  border: Border(top: BorderSide(color: Color(0x1FFFFFFF))),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(0, 10, 0, 2),
                      child: SizedBox(
                        width: 42,
                        height: 5,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0x47FFFFFF),
                            borderRadius: BorderRadius.all(Radius.circular(3)),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(text: title),
                                  if (sub.isNotEmpty)
                                    TextSpan(
                                      text: '  $sub',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        color: _C.muted,
                                      ),
                                    ),
                                ],
                              ),
                              style: const TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 19,
                                fontWeight: FontWeight.w900,
                                color: _C.txt,
                              ),
                            ),
                          ),
                          _iconButton('x', onTap: () => _openSheet('')),
                        ],
                      ),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
                        child: _sheet == 'bookmarks'
                            ? _bookmarksBody()
                            : _settingsBody(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ sheets

  /// Chapter numbers with a dated read event for this work,
  /// resolved ONCE for the whole sheet. Before, every row ran
  /// historyStore.events.any(...) — a full events scan per row,
  /// so a 1200-chapter sheet scanned history 1200 times. This
  /// keeps the exact old rule (dated events only, not the read
  /// set readOf merges in).
  Set<num> _readEventNumbers() {
    final id = _mediaId;
    if (id == null) return const {};
    return {
      for (final e in historyStore.events)
        if (e.manga && e.mediaId == id) e.number,
    };
  }

  Widget _chaptersBody() {
    // Newest first in the sheet, like the details chapter list.
    final readNumbers = _readEventNumbers();
    Widget rowAt(int i) {
      final index = _chapters.length - 1 - i;
      return _chapterRow(_chapters[index], index, readNumbers);
    }

    // Long lists build lazily (ListView.builder) instead of every
    // chapter row at once. Past 20 rows the list already fills
    // the sheet's max height, so the list view taking that full
    // height changes nothing on screen; shorter lists keep the
    // exact shrink-wrapped column and sheet sizing.
    if (_chapters.length > 20) {
      return ListView.builder(
        controller: _chaptersScroll,
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
        itemCount: _chapters.length,
        itemBuilder: (context, i) => rowAt(i),
      );
    }
    return SingleChildScrollView(
      controller: _chaptersScroll,
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (var i = 0; i < _chapters.length; i++) rowAt(i)],
      ),
    );
  }

  Widget _chapterRow(Chapter c, int index, Set<num> readNumbers) {
    final current = index == _chapterIndex;
    final n = num.tryParse(c.number);
    // Read means actually read (dated event / marked this session),
    // never merely "before the current chapter".
    final read =
        !current &&
        n != null &&
        (readNumbers.contains(n) || _markedRead.contains(c.id));
    return GestureDetector(
      key: ValueKey('chapter${c.number}'),
      onTap: () {
        setState(() => _dropdown = '');
        unawaited(_openChapter(index));
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 62),
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
        decoration: BoxDecoration(
          color: current ? const Color(0x1CE11D48) : null,
          borderRadius: BorderRadius.circular(17),
          border: current ? Border.all(color: const Color(0x66E11D48)) : null,
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: current ? _C.crimson : const Color(0x12FFFFFF),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: current ? _C.crimson : _C.glassLine),
              ),
              child: Center(
                child: Text(
                  c.number,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                    color: _C.txt,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.title.trim().isEmpty
                        ? 'الفصل ${c.number}'
                        : c.title.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: _C.txt,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    current && _pageCount > 0
                        ? 'صفحة $_page من $_pageCount'
                        : 'ترجمة عربية',
                    style: const TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: _C.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (current)
              Container(
                width: 28,
                height: 28,
                decoration: const BoxDecoration(
                  color: _C.crimson,
                  shape: BoxShape.circle,
                ),
                child: const Center(
                  child: AnivioIcon(
                    'check',
                    size: 16,
                    color: Color(0xFFFFFFFF),
                    strokeWidth: 3,
                  ),
                ),
              )
            else if (read)
              const Text(
                'مقروء',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: _C.faint,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _settingsBody() {
    final downloaded =
        _downloads.completedFor(
          DownloadKind.chapter,
          _title,
          _chapterNumber,
          mediaId: _mediaId,
        ) !=
        null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _group(
          'book-open',
          'وضع القراءة',
          _seg(
            [('paged', 'صفحات', 'book-open'), ('vertical', 'عمودي', 'rows-3')],
            _vertical ? 'vertical' : 'paged',
            (v) {
              if ((_vertical ? 'vertical' : 'paged') != v) _toggleMode();
            },
          ),
        ),
        _group(
          'arrow-left',
          'اتجاه القراءة',
          _seg(
            [
              ('rtl', 'يمين ← يسار (مانغا)', null),
              ('ltr', 'يسار ← يمين', null),
            ],
            _rtl ? 'rtl' : 'ltr',
            (v) {
              setState(() => _rtl = v == 'rtl');
              _prefs?.setBool('reader_rtl', _rtl);
            },
          ),
        ),
        _group(
          'rotate-cw',
          'الدوران',
          _seg(
            [
              ('auto', 'تلقائي', null),
              ('portrait', 'عمودي', null),
              ('landscape', 'أفقي', null),
            ],
            _rotation,
            (v) {
              setState(() => _rotation = v);
              _prefs?.setString('reader_rotation', v);
              _applyRotation();
            },
          ),
        ),
        _group(
          'hand',
          'مناطق اللمس',
          _seg(
            [('default', 'افتراضي', null), ('reverse', 'معكوس', null)],
            _tapZonesReversed ? 'reverse' : 'default',
            (v) {
              setState(() => _tapZonesReversed = v == 'reverse');
              _prefs?.setString('reader_tap_zones', v);
            },
          ),
        ),
        _group('sun', 'خلفية القارئ', _swatches()),
        _group(
          'square',
          'الحشو الجانبي',
          Row(
            children: [
              Expanded(
                child: _valueSlider(_sidePadding / 20, (t) {
                  setState(() => _sidePadding = (t * 20).roundToDouble());
                  _prefs?.setDouble('reader_side_padding', _sidePadding);
                }),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 44,
                child: Text(
                  '${_sidePadding.round()}%',
                  key: const ValueKey('readerSidePaddingValue'),
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: _C.txt,
                  ),
                ),
              ),
            ],
          ),
        ),
        _group(
          'crop',
          'قص حدود الصورة',
          _toggleRow('يزيل الإطارات حول الصفحة', _borderCrop, (v) {
            setState(() => _borderCrop = v);
            _prefs?.setBool('reader_border_crop', v);
          }),
        ),
        _group(
          'eye-off',
          'إخفاء الأدوات عند التمرير',
          _toggleRow('النزول يخفي كل شيء والصعود يظهره', _scrollHide, (v) {
            setState(() => _scrollHide = v);
            _prefs?.setBool('reader_scroll_hide', v);
            _chromeTracker.reset();
          }),
        ),
        _group(
          'sliders-horizontal',
          'التكبير',
          _toggleRow('النقر المزدوج للتكبير', _doubleTapZoom, (v) {
            setState(() => _doubleTapZoom = v);
            _prefs?.setBool('reader_double_tap_zoom', v);
          }),
        ),
        _group(
          'play',
          'التمرير التلقائي',
          _toggleRow('تشغيل التمرير التلقائي', _auto, (v) {
            if (v != _auto) _toggleAuto();
          }),
        ),
        _group(
          'bookmark',
          'الفصل',
          Column(
            children: [
              _actionRow(
                downloaded ? 'check' : 'download',
                downloaded ? 'الفصل منزّل' : 'تنزيل الفصل',
                downloaded ? 'جاهز للقراءة دون اتصال' : 'الفصل $_chapterNumber',
                key: const ValueKey('readerDownloadRow'),
                onTap: _downloadChapter,
              ),
              const SizedBox(height: 9),
              _actionRow(
                'bookmark',
                'العلامات المرجعية',
                _bookmarks.isEmpty
                    ? 'لا علامات بعد'
                    : '${_bookmarks.length} علامة في هذا الفصل',
                key: const ValueKey('readerBookmarksRow'),
                onTap: () => _openSheet('bookmarks'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _actionRow(
    String icon,
    String title,
    String sub, {
    Key? key,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0x0AFFFFFF),
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: _C.glassLine),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: const Color(0x24E11D48),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Center(
                child: AnivioIcon(icon, size: 20, color: _C.crimson2),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: _C.txt,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: const TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: _C.muted,
                    ),
                  ),
                ],
              ),
            ),
            const AnivioIcon('chevron-left', size: 18, color: _C.faint),
          ],
        ),
      ),
    );
  }

  /// 0..1 value slider, fill from the reading-start edge (right).
  Widget _valueSlider(double t, ValueChanged<double> onChanged) {
    return LayoutBuilder(
      builder: (context, box) {
        void pick(double dx) {
          if (box.maxWidth <= 0) return;
          onChanged((1 - dx / box.maxWidth).clamp(0.0, 1.0));
        }

        return GestureDetector(
          key: const ValueKey('readerSidePaddingSlider'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => pick(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
          child: SizedBox(
            height: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: const Color(0x29FFFFFF),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: t.clamp(0.0, 1.0),
                    child: Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: _C.crimson,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FractionallySizedBox(
                    widthFactor: t.clamp(0.0, 1.0),
                    child: const Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0xFFFFFFFF),
                            shape: BoxShape.circle,
                            border: Border.fromBorderSide(
                              BorderSide(color: _C.crimson, width: 3),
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
      },
    );
  }

  Widget _group(String icon, String title, Widget body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AnivioIcon(icon, size: 16, color: _C.crimson2),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: _C.muted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 11),
          body,
        ],
      ),
    );
  }

  Widget _seg(
    List<(String, String, String?)> items,
    String value,
    ValueChanged<String> onPick,
  ) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0x0FFFFFFF),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _C.glassLine),
      ),
      child: Row(
        children: [
          for (final it in items) ...[
            Expanded(
              child: GestureDetector(
                onTap: () => onPick(it.$1),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  decoration: BoxDecoration(
                    color: it.$1 == value ? _C.crimson : null,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (it.$3 != null) ...[
                          AnivioIcon(
                            it.$3!,
                            size: 17,
                            color: it.$1 == value
                                ? const Color(0xFFFFFFFF)
                                : _C.muted,
                          ),
                          const SizedBox(width: 7),
                        ],
                        Flexible(
                          child: Text(
                            it.$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: it.$1 == value
                                  ? const Color(0xFFFFFFFF)
                                  : _C.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (it != items.last) const SizedBox(width: 2),
          ],
        ],
      ),
    );
  }

  Widget _swatches() {
    const options = [
      ('black', 'أسود', Color(0xFF050505), Color(0xFFFFFFFF)),
      ('gray', 'رمادي', Color(0xFF333338), Color(0xFFFFFFFF)),
      ('white', 'أبيض', Color(0xFFF2F2F4), Color(0xFF111111)),
      ('sepia', 'سيبيا', Color(0xFFE6D7B8), Color(0xFF5B4632)),
    ];
    return Row(
      children: [
        for (final o in options)
          Expanded(
            child: GestureDetector(
              onTap: () {
                setState(() => _bg = o.$1);
                _prefs?.setString('reader_bg', o.$1);
              },
              behavior: HitTestBehavior.opaque,
              child: Column(
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: o.$3,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _bg == o.$1
                            ? _C.crimson
                            : const Color(0x2EFFFFFF),
                        width: 2,
                      ),
                    ),
                    child: _bg == o.$1
                        ? Center(
                            child: AnivioIcon(
                              'check',
                              size: 19,
                              color: o.$4,
                              strokeWidth: 3,
                            ),
                          )
                        : null,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    o.$2,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: _bg == o.$1 ? _C.txt : _C.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _toggleRow(String title, bool on, ValueChanged<bool> onPick) {
    return GestureDetector(
      onTap: () => onPick(!on),
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: _C.txt,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 51,
            height: 31,
            decoration: BoxDecoration(
              color: on ? _C.crimson : const Color(0x29FFFFFF),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Align(
              alignment: on
                  ? AlignmentDirectional.centerStart
                  : AlignmentDirectional.centerEnd,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Container(
                  width: 27,
                  height: 27,
                  decoration: const BoxDecoration(
                    color: Color(0xFFFFFFFF),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bookmarksBody() {
    if (_bookmarks.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(20, 38, 20, 30),
        child: Column(
          children: [
            SizedBox(
              width: 62,
              height: 62,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(0x0FFFFFFF),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: AnivioIcon('bookmark', size: 26, color: _C.faint),
                ),
              ),
            ),
            SizedBox(height: 14),
            Text(
              'لا علامات بعد',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 16.5,
                fontWeight: FontWeight.w800,
                color: _C.txt,
              ),
            ),
            SizedBox(height: 6),
            Text(
              'المس أيقونة العلامة في الشريط السفلي وأنت تقرأ،\nوتنحفظ الصفحة هنا للرجوع لها بسرعة.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13,
                height: 1.7,
                fontWeight: FontWeight.w500,
                color: _C.muted,
              ),
            ),
          ],
        ),
      );
    }
    final pages = _bookmarks.toList()..sort();
    return Column(
      children: [
        for (final p in pages)
          GestureDetector(
            onTap: () {
              _openSheet('');
              _setPage(p);
              if (!_vertical && _paged.hasClients) {
                _jumpPaged(p - 1);
              } else if (_vertical && _scroll.hasClients && _pageCount > 0) {
                _scroll.jumpTo(
                  _scroll.position.maxScrollExtent * ((p - 1) / _pageCount),
                );
              }
            },
            behavior: HitTestBehavior.opaque,
            child: Container(
              margin: const EdgeInsets.only(bottom: 9),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0x0AFFFFFF),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(color: _C.glassLine),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: const Color(0x24E11D48),
                      borderRadius: BorderRadius.circular(13),
                    ),
                    child: const Center(
                      child: AnivioIcon(
                        'bookmark',
                        size: 20,
                        color: _C.crimson2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'صفحة $p',
                          style: const TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: _C.txt,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'الفصل $_chapterNumber',
                          style: const TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            color: _C.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      setState(() => _bookmarks.remove(p));
                      _saveBookmarks();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: const SizedBox(
                      width: 40,
                      height: 40,
                      child: Center(
                        child: AnivioIcon('trash-2', size: 18, color: _C.faint),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
