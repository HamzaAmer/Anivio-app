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
//
// Reader v2 engine (PR2, logic in data/reader_engine.dart): true page
// dimensions (backend page_dimensions when sent, else learned from
// the decoded image and cached per URL) with reserved aspect ratios
// — no layout jumps; in-page resume (page + offset fraction);
// in-place zoom (paged: InteractiveViewer in the page; vertical: a
// transparent transform-only layer exactly over the page's on-screen
// rect, driven finger-by-finger from the pinch itself — no jump to a
// preset scale, no rebuild or re-decode during the gesture, the
// scroll position never moves); content-aware border crop replacing
// the fixed 4.5% scale; per-mode page gap and tap zones; per-title
// auto mode (manhwa strip vertical, manga paged RTL) and per-title
// settings; full decode width (never capped below the screen's
// physical width on high/max) with FilterQuality.high and a real
// image-quality option.
import 'dart:async';

import '../design/anivio_design_system.dart' show AnivioAppleSwitch;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageByteFormat, ImageFilter;

import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, DeviceOrientation, SystemChrome;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show AlwaysStoppedAnimation, LinearProgressIndicator, Material;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/account_scope.dart';
import '../data/app_state.dart';
import '../data/chapter_bookmarks.dart';
import '../data/chapter_selection.dart';
import '../data/downloads/download_engine.dart';
import '../data/downloads/real_download_engine.dart';
import '../data/history_store.dart';
import '../data/prefs.dart';
import '../data/progress_marking.dart';
import '../data/reader_engine.dart';
import '../data/reading_progress.dart';
import '../data/typed_models.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/hold_confirm.dart';
import '../design/sakura_loading.dart';
import '../glass/app_glass.dart' show liquidGlassN;
import '../glass/native_glass.dart';
import '../glass/glass_segmented.dart' show GlassSegmented;
import '../data/rewards.dart' show RewardsRepository;
import 'chapter_multi_select.dart';
import 'continue_manga_card.dart';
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

/// Header clearance: the top chrome sits 10px under the safe-area
/// top and is ~54px tall, so page 1 (and the chapter dropdown)
/// start at safeTop + 64 — one constant for the layout header, the
/// vertical list's first spacer and the dropdown position, instead
/// of the old fixed 58 that slid page 1 under the chrome on
/// notched phones.
const double _readerHeaderClearance = 64;

abstract final class _C {
  static const crimson = Color(0xFFE11D48);
  static const crimson2 = Color(0xFFFB2C5D);
  static const stage = Color(0xFF050505);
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
    this.onOpenPlayer,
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

  /// «شاهد من هنا» at a verified chapter breakpoint (shell route).
  final OpenPlayer? onOpenPlayer;

  @override
  State<ReferenceReaderScreen> createState() => _ReferenceReaderScreenState();
}

class _ReferenceReaderScreenState extends State<ReferenceReaderScreen>
    with SingleTickerProviderStateMixin {
  List<Chapter> _chapters = const [];
  int _chapterIndex = -1;
  List<ChapterPage>? _pages;
  bool _loading = true;
  bool _failed = false;
  bool _unavailable = false;

  /// Current page (1-based) as a notifier, not setState state:
  /// turning/scrolling a page used to rebuild the whole reader
  /// (stage, every visible page image, chrome) just to move the
  /// slider thumb and counter. Now only the bottom bar / page pill
  /// listen; everything else reads [_page] imperatively.
  final ValueNotifier<int> _pageN = ValueNotifier<int>(1);
  int get _page => _pageN.value;
  set _page(int v) => _pageN.value = v;
  bool _vertical = true;
  bool _rtl = true;
  bool _chrome = true;

  /// Page pill shown while chrome is tap-hidden. Scrolling down
  /// hides everything, pill included, so this only survives a
  /// centre-tap hide.
  bool _pagePill = false;

  /// Reader v2 settings, all persisted (see _loadPrefs). Global
  /// values are the defaults for new titles; a title pins its own
  /// (ReaderTitleSettings) once the user changes something while
  /// reading it, and auto mode pins the mode it decided.
  String _rotation = 'auto'; // auto | portrait | landscape
  String _tapZonesVertical = 'default'; // default | reverse | off
  String _tapZonesPaged = 'default';
  double _sidePadding = 0; // percent of width, each side
  bool _borderCrop = false;
  double _gapVertical = 0; // px between pages, vertical mode
  double _gapPaged = 0; // px between pages, paged mode
  String _quality = readerQualityHigh; // saver | high | max
  ReaderTitleSettings _titleSettings = const ReaderTitleSettings();

  /// Learned true page sizes + border crops, cached per page URL
  /// across chapters and sessions (reserved aspects, no jumps).
  PageDimensionCache _dims = PageDimensionCache();
  final Set<String> _learning = <String>{};

  /// Bumped whenever learned dimensions change, so the reserved-
  /// aspect / layout caches below know to recompute (and only then).
  int _dimsVersion = 0;

  /// Chapter median aspect, frozen once enough pages are known
  /// (>= 3, or all of them): unknown pages borrow it, and a median
  /// that kept shifting as pages learned resized every unknown
  /// page mid-scroll. Reset per chapter and on border-crop toggle.
  double? _frozenMedianAspect;

  /// Cached reserved aspects + layout: _onScroll asked for the
  /// layout on every scroll event and every build recomputed the
  /// aspects O(pages) several times over.
  List<double>? _cachedAspects;
  Object? _cachedAspectsKey;
  ReaderLayout? _cachedLayout;
  Object? _cachedLayoutKey;
  Timer? _dimsSaveTimer;
  Timer? _positionSaveTimer;

  /// Fraction through the current page where reading sits (vertical
  /// mode), saved for in-page resume.
  double _offsetFraction = 0;

  /// Floating dropdown under the top chrome: '' | 'chapters'.
  /// (Chapter actions live in the ⋯ bottom sheet, not a dropdown.)
  String _dropdown = '';

  /// Pressed chapter row, as a notifier: tap-down/up used to
  /// setState the whole reader behind the dropdown.
  final ValueNotifier<String?> _pressedChapterN = ValueNotifier<String?>(null);
  final ReaderChromeScrollTracker _chromeTracker = ReaderChromeScrollTracker();

  /// The user actually dragged this chapter (gates the seamless
  /// transition auto-advance so a resume-at-end never jumps chapters).
  bool _userScrolled = false;
  bool _transitioning = false;
  int _lastPagedPage = 0;
  bool _programmaticPageJump = false;
  bool _hint = false;
  bool _auto = false;

  /// Auto-scroll enabled in settings (persisted). The floating pill
  /// exists only while this is on; the pill itself pauses/resumes
  /// the running scroll (approved reader-menu preview).
  bool _autoEnabled = false;

  /// Vertical in-place zoom: a transparent transform-only layer
  /// exactly over the page's on-screen rect (scroll never
  /// moves, neighbours stay visible around it, closing returns to
  /// the identical place). The pinch itself drives the matrix from
  /// the fingers' real distance/focal point — the old code jumped
  /// straight to 2x on the second finger, mounted a second fading
  /// copy of the page and rebuilt the whole reader, which is the
  /// jank Hamza filmed. Now the gesture only writes
  /// [_zoomTransform] (a GPU layer transform over a RepaintBoundary);
  /// nothing rebuilds, re-decodes or re-lays-out while fingers move.
  /// Paged zoom is a real InteractiveViewer inside the page itself.
  final ValueNotifier<bool> _zoomedN = ValueNotifier<bool>(false);
  bool get _zoomed => _zoomedN.value;

  /// True while the close glide runs: the pointer-up that
  /// recognised the double-tap must not replace it with pan
  /// inertia, or the zoom never unmounts.
  bool _zoomClosing = false;
  int _zoomPage = 0;
  Rect? _zoomRect;
  ScrollHoldController? _zoomHold;

  /// Live pointers on the page stage / zoom layer: two fingers =
  /// pinch = zoom this page in place, one finger pans while zoomed.
  /// Tracking via Listener never competes with scroll or page-turn
  /// gestures; the scroll position is held for the whole zoom.
  final Set<int> _stagePointers = <int>{};
  final Map<int, Offset> _pointerPositions = {};
  Offset? _doubleTapAt;
  final TransformationController _zoomTransform = TransformationController();

  // Pinch/pan session anchors (vertical zoom).
  double _pinchStartDist = 1;
  double _pinchStartScale = 1;
  Offset _pinchAnchor = Offset.zero; // content point under the focal
  Offset? _panStartPos;
  Offset _panStartTranslation = Offset.zero;
  final List<(Duration, Offset)> _focalSamples = [];

  /// Shared zoom animation (double-tap, snap-back, pan inertia) for
  /// both modes: tweens a TransformationController, nothing else.
  late final AnimationController _zoomAnim;
  TransformationController? _animTarget;
  Matrix4Tween? _animTween;
  VoidCallback? _animDone;

  /// Per-page zoom controllers (paged mode), reset when the page is
  /// left so returning to it starts unzoomed in place.
  final Map<int, TransformationController> _pagedZoom = {};
  final ValueNotifier<bool> _pagedZoomedN = ValueNotifier<bool>(false);
  bool get _pagedZoomed => _pagedZoomedN.value;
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

  /// Chapter multi-select (PR3) in the chapter dropdown: same
  /// selection/bar/actions as the details chapter list.
  final ChapterSelection _chapterSelection = ChapterSelection();
  final BulkChapterDownloader _bulkDownloader = BulkChapterDownloader();
  String _selectSheet = ''; // '' | 'range' | 'queue' | 'deleteDownloads'
  ({String message, Future<void> Function() undo})? _undoToast;
  Timer? _undoToastTimer;
  Timer? _autoTimer;
  final ScrollController _scroll = ScrollController();

  /// Chapter-dropdown scroll controller, created only while the
  /// dropdown is open (parked at the current chapter) and released
  /// on close — never a standing controller for a closed list.
  ScrollController? _chaptersScroll;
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
    _zoomAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..addListener(_onZoomAnimTick);
    _scroll.addListener(_onScroll);
    _downloads.addListener(_rebuild);
    chapterBookmarks.addListener(_selectRebuild);
    historyStore.addListener(_selectRebuild);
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
    _undoToastTimer?.cancel();
    _bulkDownloader.dispose();
    _autoTimer?.cancel();
    _dimsSaveTimer?.cancel();
    _positionSaveTimer?.cancel();
    _flushDims();
    _scroll.dispose();
    _chaptersScroll?.dispose();
    _pageN.dispose();
    _pressedChapterN.dispose();
    _paged.dispose();
    _zoomAnim.dispose();
    _zoomHold?.cancel();
    _zoomedN.dispose();
    _pagedZoomedN.dispose();
    _zoomTransform.dispose();
    for (final c in _pagedZoom.values) {
      c.dispose();
    }
    _downloads.removeListener(_rebuild);
    chapterBookmarks.removeListener(_selectRebuild);
    historyStore.removeListener(_selectRebuild);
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

  String get _titleKey =>
      AccountScope.key('reader_title_${_mediaId ?? _title}');

  Future<void> _loadPrefs() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final p = _prefs!;
      _vertical = p.getBool('reader_vertical') ?? true;
      _rtl = p.getBool('reader_rtl') ?? true;
      _bg = p.getString('reader_bg') ?? 'black';
      _doubleTapZoom = p.getBool('reader_double_tap_zoom') ?? true;
      _hint = p.getBool('reader_hint_seen') != true;
      _autoEnabled = p.getBool('reader_auto_enabled') ?? false;
      _rotation = p.getString('reader_rotation') ?? 'auto';
      // Per-mode tap zones; the old single setting seeds both.
      final legacyZones = p.getString('reader_tap_zones') ?? 'default';
      _tapZonesVertical =
          p.getString('reader_tap_zones_vertical') ?? legacyZones;
      _tapZonesPaged = p.getString('reader_tap_zones_paged') ?? legacyZones;
      _sidePadding = (p.getDouble('reader_side_padding') ?? 0).clamp(0, 20);
      _borderCrop = p.getBool('reader_border_crop') ?? false;
      _gapVertical = (p.getDouble('reader_gap_vertical') ?? 0).clamp(0, 32);
      _gapPaged = (p.getDouble('reader_gap_paged') ?? 0).clamp(0, 32);
      _quality = p.getString('reader_quality') ?? readerQualityHigh;
      _dims = PageDimensionCache.decode(p.getString('reader_page_dims'));
      _dimsVersion++;
      // Per-title settings override the global defaults. Mode: a
      // pinned per-title mode wins; otherwise auto mode decides from
      // the work's origin (manhwa strip vertical, manga paged RTL)
      // and pins its decision for this title; page shape refines it
      // in _maybeAutoModeByShape when the origin is unknown.
      _titleSettings = ReaderTitleSettings.decode(p.getString(_titleKey));
      final t = _titleSettings;
      if (t.rtl != null) _rtl = t.rtl!;
      if (t.tapZonesVertical != null) _tapZonesVertical = t.tapZonesVertical!;
      if (t.tapZonesPaged != null) _tapZonesPaged = t.tapZonesPaged!;
      if (t.sidePadding != null) _sidePadding = t.sidePadding!.clamp(0, 20);
      if (t.borderCrop != null) _borderCrop = t.borderCrop!;
      if (t.gapVertical != null) _gapVertical = t.gapVertical!.clamp(0, 32);
      if (t.gapPaged != null) _gapPaged = t.gapPaged!.clamp(0, 32);
      if (t.vertical != null) {
        _vertical = t.vertical!;
      } else {
        final auto = readerAutoVertical(
          country: widget.args?.country,
          format: widget.args?.format,
        );
        if (auto != null) {
          _vertical = auto;
          if (!_vertical) _rtl = true; // manga reads paged RTL
          _pinTitleSettings(_titleSettings.copyWith(vertical: auto));
        }
      }
      _applyRotation();
    } catch (_) {}
  }

  /// Pin [next] as this title's settings (and keep it in memory).
  void _pinTitleSettings(ReaderTitleSettings next) {
    _titleSettings = next;
    _prefs?.setString(_titleKey, next.encode());
  }

  void _flushDims() {
    try {
      _prefs?.setString('reader_page_dims', _dims.encode());
    } catch (_) {}
  }

  void _scheduleDimsSave() {
    _dimsSaveTimer?.cancel();
    _dimsSaveTimer = Timer(const Duration(milliseconds: 600), _flushDims);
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
    // New chapter: its median freezes afresh, cached layout goes.
    _frozenMedianAspect = null;
    _cachedAspects = null;
    _cachedAspectsKey = null;
    _cachedLayout = null;
    _cachedLayoutKey = null;
    setState(() {
      _chapterIndex = index;
      _pages = null;
      _loading = true;
      _failed = false;
      _unavailable = false;
      _page = 1;
      _sheet = '';
      _closeDropdownState();
      _selectSheet = '';
      _chapterSelection.exit();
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
      // Backend-provided dimensions seed the learned cache at once.
      var seededDims = false;
      for (final page in pages) {
        if (page.width != null && page.height != null) {
          seededDims = true;
          _dims.learn(
            page.url,
            LearnedPage(
              width: page.width!,
              height: page.height!,
              crop: _dims[page.url]?.crop,
            ),
          );
        }
      }
      if (seededDims) _dimsVersion++;
      _maybeAutoModeByShape(pages);
      var startPage = 1;
      var startOffset = 0.0;
      if (resume && _mediaId != null) {
        try {
          final saved = await readingProgress.load(_mediaId!);
          if (saved != null &&
              num.tryParse(saved.chapterNumber) == _chapterNumber) {
            if (saved.page != null && saved.page! > 0) {
              // In-page resume: exact page + fraction through it.
              startPage = saved.page!.clamp(1, pages.length);
              startOffset = saved.offsetFraction;
            } else if (saved.scrollFraction > 0) {
              startPage = (1 + saved.scrollFraction * (pages.length - 1))
                  .round()
                  .clamp(1, pages.length);
            }
          }
        } catch (_) {}
      }
      setState(() {
        _pages = pages;
        _loading = false;
        _page = startPage;
        _offsetFraction = startOffset;
      });
      _resetZoom();
      for (final c in _pagedZoom.values) {
        c.value = Matrix4.identity();
      }
      _recordOpen();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (startPage > 1 || startOffset > 0) {
          if (_vertical && _scroll.hasClients) {
            _scroll.jumpTo(
              _layout()
                  .offsetFor(startPage - 1, startOffset)
                  .clamp(0.0, _scroll.position.maxScrollExtent),
            );
          } else if (!_vertical && _paged.hasClients) {
            _jumpPaged(startPage - 1);
          }
        }
        // Warm the cache around the page the reader opens on (the
        // resume page), current page first.
        _prefetch(startPage - 1);
        _learnWindow(startPage - 1);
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

  // ------------------------------------------------------------ engine

  /// True aspect of a page when known: backend dimensions first,
  /// then the learned cache.
  double? _knownAspect(ChapterPage page) =>
      page.aspect ?? _dims[page.url]?.aspect;

  /// Aspect actually shown: cropped when border crop is on and the
  /// page's frame has been analysed.
  double? _visibleAspect(ChapterPage page) {
    final raw = _knownAspect(page);
    if (raw == null) return null;
    final crop = _borderCrop ? _dims[page.url]?.crop : null;
    return crop == null || crop.isEmpty ? raw : crop.croppedAspect(raw);
  }

  /// Reserved aspects for the open chapter: each page's own true
  /// aspect, unknown pages borrowing the chapter median so the
  /// layout is strip-shaped (or manga-shaped) from the start. The
  /// median freezes once >= 3 pages (or all) are known — a live
  /// median resized every unknown page as pages learned, mid-scroll.
  /// Cached until pages/dimensions/crop actually change.
  List<double> _reservedAspects() {
    final pages = _pages ?? const <ChapterPage>[];
    final key = (pages, _dims, _dimsVersion, _borderCrop);
    final cached = _cachedAspects;
    if (cached != null && _cachedAspectsKey == key) return cached;
    final known = [
      for (final p in pages)
        if (_visibleAspect(p) != null) _visibleAspect(p)!,
    ];
    var median = _frozenMedianAspect;
    if (median == null) {
      median = medianAspect(known);
      if (median != null &&
          (known.length >= 3 || known.length >= pages.length)) {
        _frozenMedianAspect = median;
      }
    }
    final aspects = [
      for (final p in pages)
        _visibleAspect(p) ?? median ?? readerFallbackAspect,
    ];
    _cachedAspects = aspects;
    _cachedAspectsKey = key;
    return aspects;
  }

  /// Cached layout (scroll events ask for it constantly): recomputed
  /// only when aspects, width, gap or the header clearance change.
  ReaderLayout _layout() {
    final media = MediaQuery.of(context);
    final aspects = _reservedAspects();
    final header = media.padding.top + _readerHeaderClearance;
    final contentWidth = media.size.width - 2 * _sidePaddingPx;
    final key = (aspects, contentWidth, _gapVertical, header);
    final cached = _cachedLayout;
    if (cached != null && _cachedLayoutKey == key) return cached;
    final layout = ReaderLayout(
      aspects: aspects,
      contentWidth: contentWidth,
      gap: _gapVertical,
      header: header,
    );
    _cachedLayout = layout;
    _cachedLayoutKey = key;
    return layout;
  }

  /// Auto mode from page shape when the origin is unknown and the
  /// user has not pinned a mode for this title: a strip-shaped
  /// median aspect reads vertical, a manga-shaped one paged RTL.
  /// Only before reading actually starts — never yank the mode
  /// from under a reader who already scrolled or turned a page.
  void _maybeAutoModeByShape(List<ChapterPage> pages) {
    if (_titleSettings.vertical != null || _userScrolled || _page > 1) {
      return;
    }
    final aspects = [
      for (final p in pages)
        if (_knownAspect(p) != null) _knownAspect(p)!,
    ];
    if (aspects.length < 3 && aspects.length < pages.length) return;
    final auto = readerAutoVertical(
      country: widget.args?.country,
      format: widget.args?.format,
      aspects: aspects,
    );
    if (auto == null) return;
    if (auto != _vertical) {
      _vertical = auto;
      if (!_vertical) _rtl = true;
    }
    _pinTitleSettings(_titleSettings.copyWith(vertical: auto));
  }

  ImageProvider _pageProvider(ChapterPage page) => page.url.startsWith('http')
      ? CachedNetworkImageProvider(
          page.url,
          headers: page.headers.isEmpty ? null : page.headers,
        )
      : FileImage(File(page.url));

  /// Learn a page's true aspect (and border crop, when crop is on)
  /// from a small decode, cache it per URL, and rebuild so the
  /// reserved space becomes exact. The sample decode rides the same
  /// disk cache as the page itself, so it costs no extra download.
  void _learnPage(int index) {
    final pages = _pages;
    if (pages == null || index < 0 || index >= pages.length) return;
    final page = pages[index];
    final known = _dims[page.url];
    if (known != null && (!_borderCrop || known.crop != null)) return;
    if (!_learning.add(page.url)) return;
    final oldAspect = _visibleAspect(page);
    final stream = ResizeImage(
      _pageProvider(page),
      width: 480,
    ).resolve(const ImageConfiguration());
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) async {
        stream.removeListener(listener);
        _learning.remove(page.url);
        var crop = _dims[page.url]?.crop;
        if (_borderCrop && crop == null) {
          try {
            final bytes = await info.image.toByteData(
              format: ImageByteFormat.rawRgba,
            );
            if (bytes != null) {
              crop = detectBorderCrop(
                bytes.buffer.asUint8List(),
                info.image.width,
                info.image.height,
              );
            }
          } catch (_) {}
        }
        if (!mounted) return;
        _dims.learn(
          page.url,
          LearnedPage(
            width: info.image.width,
            height: info.image.height,
            crop: crop,
          ),
        );
        _dimsVersion++;
        _scheduleDimsSave();
        // A page above the viewport changing height must not shove
        // what is being read: compensate the scroll offset by the
        // exact delta.
        final newAspect = _visibleAspect(page);
        if (_vertical &&
            _scroll.hasClients &&
            oldAspect != null &&
            newAspect != null &&
            newAspect != oldAspect &&
            index < _page - 1) {
          final width = MediaQuery.of(context).size.width - 2 * _sidePaddingPx;
          final delta = width * (1 / newAspect - 1 / oldAspect);
          _scroll.jumpTo(
            (_scroll.offset + delta).clamp(
              0.0,
              _scroll.position.maxScrollExtent,
            ),
          );
        }
        // Only rebuild when the reserved box actually changes: a
        // page whose backend aspect already matched (the common
        // case) used to setState the whole reader per page learned.
        final aspectChanged =
            oldAspect == null ||
            newAspect == null ||
            (newAspect - oldAspect).abs() > 0.001;
        if (aspectChanged) setState(() {});
        final current = _pages;
        if (current != null) _maybeAutoModeByShape(current);
      },
      onError: (_, _) {
        stream.removeListener(listener);
        _learning.remove(page.url);
      },
    );
    stream.addListener(listener);
  }

  void _learnWindow(int currentIndex) {
    final pages = _pages;
    if (pages == null) return;
    for (final i in readerPrefetchIndices(currentIndex, pages.length)) {
      _learnPage(i);
    }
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
    // بتلات ساكورا: +8 for this chapter, silent in the reader.
    unawaited(RewardsRepository.instance
        .earn('chapter', '${_mediaId ?? _title}:$_chapterNumber'));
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
    // Chapter fraction stays for progress displays; page + offset
    // fraction is what resume actually uses.
    final fraction = _pageCount <= 1
        ? _offsetFraction
        : (((_page - 1) + _offsetFraction) / _pageCount).clamp(0.0, 1.0);
    unawaited(
      readingProgress.save(
        id,
        ReadingPosition(
          _chapter?.id ?? '',
          '$_chapterNumber',
          fraction,
          page: _page,
          offsetFraction: _vertical ? _offsetFraction : 0,
        ),
      ),
    );
  }

  void _savePositionSoon() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = Timer(
      const Duration(milliseconds: 400),
      _savePosition,
    );
  }

  void _setPage(int page) {
    final clamped = page.clamp(1, _pageCount == 0 ? 1 : _pageCount);
    if (clamped == _page) return;
    // Notifier only — the bottom bar/page pill listen, the stage
    // and page images never rebuild for a page turn.
    _page = clamped;
    _savePosition();
    _maybeMarkRead();
    _prefetch(clamped - 1);
    _learnWindow(clamped - 1);
  }

  void _onScroll() {
    if (!_vertical || !_scroll.hasClients || _pageCount == 0) return;
    final max = _scroll.position.maxScrollExtent;
    if (max <= 0) return;
    final fraction = (_scroll.offset / max).clamp(0.0, 1.0);
    // Exact page + in-page fraction from the reserved layout, not
    // scroll-fraction guessing (pages are not all the same height).
    final at = _layout().positionAt(_scroll.offset);
    final page = (at.page + 1).clamp(1, _pageCount);
    final moved = (at.fraction - _offsetFraction).abs() > 0.02;
    _offsetFraction = at.fraction;
    if (page != _page) {
      _page = page; // notifier only, no whole-reader rebuild
      _savePosition();
      _prefetch(page - 1);
      _learnWindow(page - 1);
    } else if (moved) {
      _savePositionSoon();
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
                if (_chrome && _autoEnabled && _pageCount > 0) _autoPill(),
                if (_hint && _pageCount > 0) _hintOverlay(),
                ValueListenableBuilder<bool>(
                  valueListenable: _zoomedN,
                  builder: (_, zoomed, _) => zoomed && _pageCount > 0
                      ? _zoomOverlay()
                      : const SizedBox.shrink(),
                ),
                if (_dropdown.isNotEmpty) _dropdownBackdrop(),
                if (_dropdown.isNotEmpty) _dropdownView(),
              ],
            ),
          ),
          if (_sheet.isNotEmpty) Positioned.fill(child: _sheetView()),
          if (_toast != null) _toastView(_toast!),
          if (_undoToast != null) _undoToastView(),
          if (_selectSheet.isNotEmpty) _selectSheetView(),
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

  /// Decode width for a page bitmap, from the image-quality setting:
  /// high = the screen's full physical width (never capped below
  /// it — the old 1200/1600 caps softened wide phones), max = twice
  /// it for sharp pinch zoom, saver = 0.6x by the user's choice.
  /// Very tall strips are held to 1.25x (see readerDecodeWidth).
  int _decodeWidth({double? aspect}) {
    final mq = MediaQuery.of(context);
    return readerDecodeWidth(
      physicalWidth: mq.size.width * mq.devicePixelRatio,
      quality: _quality,
      aspect: aspect,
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
    for (final i in readerPrefetchIndices(currentIndex, pages.length)) {
      final page = pages[i];
      if (!page.url.startsWith('http')) continue;
      final width = _decodeWidth(aspect: _knownAspect(page));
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

  /// Content-aware border crop: clip exactly the uniform paper
  /// frame detected for this page (reader_engine.detectBorderCrop,
  /// cached per URL). No frame detected — or not analysed yet —
  /// means no crop: content is never cut by a fixed percentage
  /// the way the old 4.5% scale cut it.
  Widget _cropClip(int index, Widget child) {
    if (!_borderCrop) return child;
    final crop = _dims[_pages![index].url]?.crop;
    if (crop == null || crop.isEmpty) return child;
    return LayoutBuilder(
      builder: (context, box) {
        final contentW = box.maxWidth / (1 - crop.left - crop.right);
        final contentH = box.maxHeight / (1 - crop.top - crop.bottom);
        return Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned(
              left: -crop.left * contentW,
              top: -crop.top * contentH,
              width: contentW,
              height: contentH,
              child: child,
            ),
          ],
        );
      },
    );
  }

  double get _sidePaddingPx =>
      MediaQuery.of(context).size.width * _sidePadding / 100;

  /// One page in its reserved aspect box: the box is exact once the
  /// page's true size is known (backend or learned cache), so the
  /// image landing never moves the layout. FilterQuality.high
  /// everywhere; decode width from the quality setting.
  Widget _pageImage(int index, {required double aspect, bool fade = true}) {
    final page = _pages![index];
    final retry = _pageRetry[index] ?? 0;
    final width = _decodeWidth(aspect: _knownAspect(page));
    final Widget image;
    if (!page.url.startsWith('http')) {
      image = Image.file(
        File(page.url),
        key: ValueKey('page-$index-$retry'),
        fit: BoxFit.fitWidth,
        alignment: Alignment.topCenter,
        cacheWidth: width,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, _, _) => _pageError(index),
      );
    } else {
      // Disk-cached: reopening a chapter (or revisiting a page) does
      // not re-download multi-megabyte pages. Headers ride along for
      // sources that gate page URLs (e.g. Referer).
      image = CachedNetworkImage(
        key: ValueKey('page-$index-$retry'),
        imageUrl: page.url,
        httpHeaders: page.headers.isEmpty ? null : page.headers,
        fit: BoxFit.fitWidth,
        alignment: Alignment.topCenter,
        memCacheWidth: width,
        filterQuality: FilterQuality.high,
        fadeInDuration: fade
            ? const Duration(milliseconds: 150)
            : Duration.zero,
        placeholder: (_, _) => const Center(child: SakuraLoading(size: 56)),
        errorWidget: (_, _, _) => _pageError(index),
      );
    }
    return AspectRatio(
      aspectRatio: aspect,
      child: ClipRect(child: _cropClip(index, image)),
    );
  }

  /// Retry a failed page: evict its (possibly corrupt/partial) cache
  /// entry first so the retry really re-downloads instead of serving
  /// the same broken file, then re-key the page widget.
  Future<void> _retryPage(int index) async {
    final page = _pages?[index];
    if (page != null && page.url.startsWith('http')) {
      _prefetched.removeWhere((k) => k.startsWith('${page.url}@'));
      final mq = MediaQuery.of(context);
      final physical = mq.size.width * mq.devicePixelRatio;
      try {
        await CachedNetworkImage.evictFromCache(page.url);
        // The page is displayed through a ResizeImage decode width;
        // evict those memory entries too (every quality width).
        for (final quality in [
          readerQualitySaver,
          readerQualityHigh,
          readerQualityMax,
        ]) {
          await ResizeImage(
            CachedNetworkImageProvider(
              page.url,
              headers: page.headers.isEmpty ? null : page.headers,
            ),
            width: readerDecodeWidth(
              physicalWidth: physical,
              quality: quality,
              aspect: _knownAspect(page),
            ),
          ).evict();
        }
      } catch (_) {}
    }
    if (mounted) {
      setState(() => _pageRetry[index] = (_pageRetry[index] ?? 0) + 1);
    }
  }

  Widget _pageError(int index) {
    // Fills the page's reserved aspect box (see _pageImage).
    return Container(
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
    );
  }

  Widget _verticalView() {
    final aspects = _reservedAspects();
    final headerHeight =
        MediaQuery.paddingOf(context).top + _readerHeaderClearance;
    return Listener(
      onPointerDown: _zoomPointerDown,
      onPointerMove: _zoomPointerMove,
      onPointerUp: _zoomPointerUp,
      onPointerCancel: _zoomPointerUp,
      child: GestureDetector(
        // Opaque: a tap anywhere on the stage is heard, even on a
        // still-loading placeholder or the gaps between pages —
        // deferring to the child left those taps dead and the hidden
        // chrome unrecoverable (stuck black screen). Centre third
        // toggles chrome (manual override); side zones page-scroll
        // per the vertical tap-zones setting.
        behavior: HitTestBehavior.opaque,
        onTapUp: (d) {
          final width = MediaQuery.of(context).size.width;
          switch (readerTapAction(
            x: d.globalPosition.dx,
            width: width,
            rtl: _rtl,
            zones: _tapZonesVertical,
          )) {
            case ReaderTapAction.chrome:
              _toggleChromeByTap();
            case ReaderTapAction.forward:
              _verticalTapScroll(forward: true);
            case ReaderTapAction.back:
              _verticalTapScroll(forward: false);
            case ReaderTapAction.none:
              break;
          }
        },
        // Lazy builder with a bounded cache extent: only the visible
        // pages (plus ~two screens of lookahead, already prefetched
        // to disk) are built/decoded. Every page reserves its true
        // aspect up front, so offsets are exact (ReaderLayout) and
        // nothing jumps when an image lands.
        // Items: header spacer, pages (+gap), transition, spacer.
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: _sidePaddingPx),
          child: ValueListenableBuilder<bool>(
            valueListenable: _zoomedN,
            builder: (_, zoomed, child) => ListView.builder(
              controller: _scroll,
              physics: zoomed ? const NeverScrollableScrollPhysics() : null,
              scrollCacheExtent: const ScrollCacheExtent.pixels(1200),
              itemCount: _pageCount + 3,
              itemBuilder: (context, i) {
                if (i == 0) return SizedBox(height: headerHeight);
                if (i <= _pageCount) {
                  final index = i - 1;
                  // Double-tap zooms THIS page in place, around the
                  // tapped point — not whichever page is current.
                  return Column(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onDoubleTapDown: (d) => _doubleTapAt = d.globalPosition,
                        onDoubleTap: _doubleTapZoom
                            ? () => _openZoom(index, focal: _doubleTapAt)
                            : null,
                        child: SizedBox(
                          width: double.infinity,
                          child: _pageImage(index, aspect: aspects[index]),
                        ),
                      ),
                      if (_gapVertical > 0 && index < _pageCount - 1)
                        SizedBox(height: _gapVertical),
                    ],
                  );
                }
                if (i == _pageCount + 1) return _transitionPage();
                return const SizedBox(height: 24);
              },
            ),
          ),
        ),
      ),
    );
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

  TransformationController _zoomControllerFor(int index) =>
      _pagedZoom.putIfAbsent(index, TransformationController.new);

  Widget _pagedView() {
    final aspects = _reservedAspects();
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: _sidePaddingPx),
      child: ValueListenableBuilder<bool>(
        valueListenable: _pagedZoomedN,
        builder: (_, pagedZoomed, _) => PageView.builder(
          controller: _paged,
          reverse: !_rtl,
          // While a page is zoomed in place, panning owns the drag;
          // page turns resume the moment it is back at scale 1.
          physics: pagedZoomed ? const NeverScrollableScrollPhysics() : null,
          // One extra page: the black chapter-transition page.
          itemCount: _pageCount + 1,
          onPageChanged: (i) {
            final previous = _lastPagedPage;
            _lastPagedPage = i;
            // Leaving a page resets its in-place zoom.
            if (previous != i) {
              _pagedZoom[previous]?.value = Matrix4.identity();
              _pagedZoomedN.value = false;
            }
            if (i < _pageCount) _setPage(i + 1);
            // Paged analogue of scroll-hide: turning forward hides all
            // chrome, turning back shows it. Programmatic jumps (slider
            // seek, resume, bookmark, mode switch) never hide it.
            if (_programmaticPageJump) {
              _programmaticPageJump = false;
            } else if (_sheet.isEmpty && _dropdown.isEmpty) {
              if (i > previous) _applyScrollChrome(false);
              if (i < previous) _applyScrollChrome(true);
            }
          },
          itemBuilder: (context, i) {
            if (i >= _pageCount) return _transitionPage(paged: true);
            final controller = _zoomControllerFor(i);
            return LayoutBuilder(
              builder: (context, box) {
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTapDown: (d) => _doubleTapAt = d.localPosition,
                  onDoubleTap: _doubleTapZoom
                      ? () => _togglePagedZoom(i, box.biggest)
                      : null,
                  onTapUp: (d) {
                    final action = readerTapAction(
                      x: d.localPosition.dx,
                      width: box.maxWidth,
                      rtl: _rtl,
                      zones: _tapZonesPaged,
                    );
                    // Zoomed in place: side taps never turn the page
                    // out from under the pan; centre still toggles.
                    if (_pagedZoomed && action != ReaderTapAction.chrome) {
                      return;
                    }
                    switch (action) {
                      case ReaderTapAction.chrome:
                        _toggleChromeByTap();
                      case ReaderTapAction.forward:
                        _turn(true);
                      case ReaderTapAction.back:
                        _turn(false);
                      case ReaderTapAction.none:
                        break;
                    }
                  },
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: _gapPaged / 2),
                    // True in-place zoom: pinch/pan inside the page,
                    // context and place preserved, no overlay. The
                    // page rasterises once into its own layer; the
                    // pinch then only moves that texture on the GPU.
                    // panEnabled flips through the notifier (viewer
                    // shell only, child cached) — the old setState
                    // rebuilt the whole reader mid-pinch.
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _pagedZoomedN,
                      child: RepaintBoundary(
                        child: Center(child: _pageImage(i, aspect: aspects[i])),
                      ),
                      builder: (_, pagedZoomed, child) => InteractiveViewer(
                        transformationController: controller,
                        minScale: 1,
                        maxScale: 4,
                        panEnabled: pagedZoomed,
                        onInteractionStart: (_) => _zoomAnim.stop(),
                        onInteractionUpdate: (_) => _syncPagedZoomed(i),
                        onInteractionEnd: (_) {
                          if (controller.value.getMaxScaleOnAxis() <= 1.05) {
                            _animateZoom(
                              controller,
                              Matrix4.identity(),
                              onDone: () => _syncPagedZoomed(i),
                            );
                          } else {
                            _syncPagedZoomed(i);
                          }
                        },
                        child: child!,
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  void _syncPagedZoomed(int index) {
    // Notifier only: crossing the threshold rebuilds the PageView /
    // viewer shells, never the reader, and never per pinch frame.
    _pagedZoomedN.value =
        _zoomControllerFor(index).value.getMaxScaleOnAxis() > 1.05;
  }

  /// Double-tap in paged mode: glide to 2.5x around the tapped
  /// point, or back to exactly scale 1 in place — animated, the
  /// old instant matrix swap read as a jump cut.
  void _togglePagedZoom(int index, Size viewport) {
    final controller = _zoomControllerFor(index);
    if (controller.value.getMaxScaleOnAxis() > 1.05) {
      _animateZoom(
        controller,
        Matrix4.identity(),
        onDone: () => _syncPagedZoomed(index),
      );
    } else {
      final focal = _doubleTapAt ?? viewport.center(Offset.zero);
      const scale = 2.5;
      final tx = (-focal.dx * (scale - 1)).clamp(
        viewport.width - viewport.width * scale,
        0.0,
      );
      final ty = (-focal.dy * (scale - 1)).clamp(
        viewport.height - viewport.height * scale,
        0.0,
      );
      _pagedZoomedN.value = true;
      _animateZoom(
        controller,
        Matrix4.identity()
          ..translateByDouble(tx, ty, 0, 1)
          ..scaleByDouble(scale, scale, scale, 1),
      );
    }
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
          SizedBox(
            width: 54,
            height: 54,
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
                : 'التالي: الفصل ${next.number}${next.displayTitle.isNotEmpty ? ' — ${next.displayTitle}' : ''}',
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
          if (_mediaId != null && _mediaId! > 0) ...[
            const SizedBox(height: 18),
            ContinueAnimeCard(
              manga: Media(
                _title,
                widget.args?.cover ?? '',
                id: _mediaId,
                manga: true,
                country: widget.args?.country,
              ),
              lastReadChapter: _chapterNumber,
              onOpenPlayer: widget.onOpenPlayer,
              forceDark: true,
            ),
          ],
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
    return GlassPillButton(
      onTap: onTap,
      title: label,
      prominent: primary,
      height: 52,
      fallback: GestureDetector(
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
    final drawn = ClipRRect(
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
    // iOS 26+ Liquid Glass on: Apple's own surface (dark-tinted,
    // pinned dark — reader chrome is white-on-dark in both themes),
    // drawn icons/text inside it. No native buttons nested in the
    // surface: glass-in-glass is what doubled/muddied the chrome.
    return NativeGlassBackground(
      radius: radius,
      forceDark: true,
      fallback: drawn,
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
  }

  /// Chrome show/hide motion: slide + fade, and hidden chrome never
  /// intercepts taps meant for the page.
  Widget _chromeWrap({
    required Key key,
    required bool top,
    required Widget child,
  }) {
    if (nativeGlassActive) {
      return IgnorePointer(
        key: key,
        ignoring: !_chrome,
        child: Visibility(
          visible: _chrome,
          maintainState: true,
          maintainAnimation: true,
          maintainSize: true,
          child: child,
        ),
      );
    }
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
      if (_chrome) _closeDropdownState();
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
        _closeDropdownState();
      }
    });
  }

  bool get _chromeExempt =>
      _sheet.isNotEmpty ||
      _dropdown.isNotEmpty ||
      _zoomed ||
      _pagedZoomed ||
      _hint;

  bool _onStageScroll(ScrollNotification n) {
    if (!_vertical || n.metrics.axis != Axis.vertical) return false;
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _userScrolled = true;
      if (!_chromeExempt) {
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

  /// Close the dropdown and release its scroll controller. Safe to
  /// call inside setState; the controller itself disposes after the
  /// frame, once the list has unmounted.
  void _closeDropdownState() {
    _dropdown = '';
    _pressedChapterN.value = null;
    final controller = _chaptersScroll;
    _chaptersScroll = null;
    if (controller != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
    }
  }

  void _openDropdown(String name) {
    _chromeTracker.reset();
    if (_dropdown == name) {
      setState(_closeDropdownState);
      return;
    }
    if (name == 'chapters') {
      // Controller exists only while the dropdown is open. Park the
      // list at the current chapter (newest first, so its row sits
      // at length-1-index; 46px rows, current row 120px below the
      // list top — approved preview openChapPop).
      final row = _chapters.length - 1 - _chapterIndex;
      _chaptersScroll = ScrollController(
        initialScrollOffset: math.max(0.0, row * 46.0 + 8 - 120),
      );
    }
    setState(() {
      _dropdown = name;
      _chrome = true;
    });
  }

  Widget _dropdownBackdrop() {
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          _closeDropdownState();
          _chapterSelection.exit();
        }),
        child: const ColoredBox(color: Color(0x00000000)),
      ),
    );
  }

  /// Floating chapter list — approved reader-v2 preview #chapPop
  /// exactly: centred panel under the title pill (width
  /// min(330, 88%), max-height 60dvh, radius 24, white .16
  /// border, 0 24 60 shadow, pop-in fade + rise), simple rows
  /// with a dot and a check on the current chapter, and the
  /// footer button «كل الفصول والتحديد المتعدد» which enters
  /// multi-select in place (long-press a row does the same). No
  /// header, no close X — tapping outside or the pill closes it,
  /// exactly like the preview's scrim.
  ///
  /// Transparency follows Liquid Glass (Hamza 2026-12-23): glass
  /// on = the reference glass, rgba(26,26,32,.68) over blur 22
  /// saturate 1.4; glass off = fully opaque, nothing behind the
  /// list shows through and no backdrop blur runs.
  Widget _dropdownView() {
    final media = MediaQuery.of(context);
    final selecting = _chapterSelection.active;
    final width = math.min(330.0, media.size.width * 0.88);
    return Positioned(
      top: media.padding.top + _readerHeaderClearance,
      left: (media.size.width - width) / 2,
      width: width,
      child: TweenAnimationBuilder<double>(
        key: const ValueKey('readerChapterPop'),
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
        // No opacity/transform over native views (duplication).
        builder: (context, t, child) => nativeGlassActive
            ? child!
            : Opacity(
                opacity: t,
                child: Transform.translate(
                  offset: Offset(0, -8 * (1 - t)),
                  child: child,
                ),
              ),
        child: ConstrainedBox(
          // One panel height cap, selecting or not: the panel used
          // to jump 0.6 -> 0.8 of the screen when multi-select
          // entered, shoving the list under the finger.
          constraints: BoxConstraints(maxHeight: media.size.height * 0.72),
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(24),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x8C000000),
                  offset: Offset(0, 24),
                  blurRadius: 60,
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: ValueListenableBuilder<bool>(
                valueListenable: liquidGlassN,
                builder: (context, glassOn, _) {
                  final panel = Container(
                    key: const ValueKey('readerChapterPopPanel'),
                    decoration: BoxDecoration(
                      // Native glass: the Apple surface behind IS the
                      // panel — no second near-opaque fill/border
                      // painted over it (that killed the material).
                      color: !glassOn
                          ? const Color(0xFF1A1A20)
                          : nativeGlassActive
                          ? const Color(0x00000000)
                          : const Color(0xAD1A1A20),
                      borderRadius: BorderRadius.circular(24),
                      border: nativeGlassActive && glassOn
                          ? null
                          : Border.all(color: const Color(0x29FFFFFF)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(child: _chaptersBody()),
                        if (selecting)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                            child: _chapterSelectionBar(),
                          )
                        else
                          Container(
                            decoration: const BoxDecoration(
                              border: Border(
                                top: BorderSide(color: Color(0x1FFFFFFF)),
                              ),
                            ),
                            padding: const EdgeInsets.all(8),
                            child: Semantics(
                              button: true,
                              label: 'كل الفصول والتحديد المتعدد',
                              child: GestureDetector(
                                key: const ValueKey('chapterSelectEnter'),
                                onTap: _chapters.isEmpty
                                    ? null
                                    : () => setState(
                                        () => _chapterSelection.startEmpty(),
                                      ),
                                behavior: HitTestBehavior.opaque,
                                child: Container(
                                  constraints: const BoxConstraints(
                                    minHeight: 46,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0x14FFFFFF),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Center(
                                    child: Text.rich(
                                      TextSpan(
                                        children: [
                                          const TextSpan(
                                            text: 'كل الفصول والتحديد المتعدد',
                                          ),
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
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFFFFFFF),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                  if (!glassOn) return panel;
                  if (nativeGlassActive) {
                    return NativeGlassBackground(
                      radius: 24,
                      forceDark: true,
                      fallback: panel,
                      child: panel,
                    );
                  }
                  return BackdropFilter(
                    filter: ImageFilter.compose(
                      outer: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                      inner: const ColorFilter.matrix(<double>[
                        1.307, -0.246, -0.061, 0, 0, //
                        -0.123, 1.437, -0.061, 0, 0, //
                        -0.123, -0.246, 1.669, 0, 0, //
                        0, 0, 0, 1, 0,
                      ]),
                    ),
                    child: panel,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _shareChapter() async {
    setState(() => _sheet = '');
    final chapterTitle = _chapter?.displayTitle ?? '';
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
        // ONE glass surface for the whole top chrome, drawn icons
        // inside it — was three surfaces with native glass buttons
        // nested in two of them (glass-in-glass).
        child: _glass(
          radius: 27,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              _iconButton(
                'chevron-right',
                label: 'رجوع',
                key: const ValueKey('readerBack'),
                onTap: widget.onBack,
              ),
              Expanded(
                child: GestureDetector(
                  key: const ValueKey('readerChapterPill'),
                  onTap: _chapters.isEmpty
                      ? null
                      : () => _openDropdown('chapters'),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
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
                                'الفصل $_chapterNumber${(_chapter?.displayTitle.isNotEmpty ?? false) ? ' • ${_chapter!.displayTitle}' : ''}',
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
                          color: _dropdown == 'chapters'
                              ? _C.crimson2
                              : _C.muted,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _iconButton(
                'ellipsis',
                label: 'إجراءات الفصل',
                key: const ValueKey('readerMoreMenu'),
                on: _sheet == 'actions',
                onTap: () => _openSheet('actions'),
                onSwipeDown: () => _openSheet('actions'),
              ),
            ],
          ),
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

  /// One chrome icon button: a drawn icon (SF Symbol on iOS) inside
  /// the chrome's single glass surface — never a native glass button
  /// nested in that surface. [label] is the meaningful accessibility
  /// name («رجوع», «إعدادات القارئ»…), not the icon's file name.
  Widget _iconButton(
    String icon, {
    Key? key,
    required String label,
    VoidCallback? onTap,
    bool on = false,
    bool dimmed = false,
    int badge = 0,
    VoidCallback? onSwipeDown,
    VoidCallback? onSwipeUp,
  }) => _ReaderChromeIconButton(
    key: key,
    icon: icon,
    label: label,
    onTap: onTap,
    on: on,
    dimmed: dimmed,
    badge: badge,
    onSwipeDown: onSwipeDown,
    onSwipeUp: onSwipeUp,
  );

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
        // One glass surface, drawn icons inside; only this bar
        // rebuilds when the page changes (page notifier).
        child: ValueListenableBuilder<int>(
          valueListenable: _pageN,
          builder: (context, page, _) => _glass(
            radius: 28,
            padding: const EdgeInsets.all(6),
            child: Row(
              children: [
                _iconButton(
                  'settings',
                  label: 'إعدادات القارئ',
                  key: const ValueKey('readerSettingsGear'),
                  onTap: () => _openSheet('settings'),
                  onSwipeUp: () => _openSheet('settings'),
                ),
                _iconButton(
                  'bookmark',
                  label: 'علامة مرجعية',
                  key: const ValueKey('readerBookmark'),
                  on: _bookmarks.contains(page),
                  badge: _bookmarks.length,
                  onTap: _toggleBookmark,
                ),
                // RTL: previous chapter points right (backwards),
                // next chapter points left (forwards).
                _iconButton(
                  'chevron-right',
                  label: 'الفصل السابق',
                  key: const ValueKey('readerPrevChapter'),
                  dimmed: _chapterIndex <= 0,
                  onTap: _prevChapterTap,
                ),
                Expanded(child: _sliderPill(page)),
                _iconButton(
                  'chevron-left',
                  label: 'الفصل التالي',
                  key: const ValueKey('readerNextChapter'),
                  dimmed: _nextChapter == null,
                  onTap: _nextChapterTap,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Wide page-slider pill: slider + current/total inside the
  /// bottom bar's one glass surface. Fill grows from the
  /// reading-start edge (right in RTL).
  Widget _sliderPill(int page) {
    return Container(
      key: const ValueKey('readerSliderPill'),
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          Expanded(child: _slider(page)),
          const SizedBox(width: 10),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$page'),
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
        child: ValueListenableBuilder<int>(
          valueListenable: _pageN,
          builder: (context, page, _) => _glass(
            radius: 999,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
            child: Text(
              '$page / $_pageCount',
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
      ),
    );
  }

  Widget _slider(int page) {
    // Fill/thumb grow from the reading-start edge: right in RTL
    // reading, left in LTR — matching readerPageForBarTap's ratio.
    final t = _pageCount <= 1 ? 0.0 : (page - 1) / (_pageCount - 1);
    return LayoutBuilder(
      builder: (context, box) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (d) =>
            _seekTo(d.localPosition.dx, box.maxWidth),
        onTapDown: (d) => _seekTo(d.localPosition.dx, box.maxWidth),
        child: _ReaderSliderTrack(t: t, rtl: _rtl),
      ),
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
    _offsetFraction = 0;
    _setPage(page);
    if (!_vertical && _paged.hasClients) {
      _jumpPaged(_page - 1);
    } else if (_vertical && _scroll.hasClients) {
      _scroll.jumpTo(
        _layout()
            .offsetOf(_page - 1)
            .clamp(0.0, _scroll.position.maxScrollExtent),
      );
    }
  }

  Widget _autoPill() {
    return PositionedDirectional(
      start: 16,
      bottom: MediaQuery.of(context).padding.bottom + 86,
      child: GestureDetector(
        key: const ValueKey('readerAutoPill'),
        onTap: _toggleAuto,
        behavior: HitTestBehavior.opaque,
        child: _glass(
          radius: 26,
          padding: const EdgeInsets.fromLTRB(11, 9, 15, 9),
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
    _resetZoom();
    setState(() {
      _vertical = !_vertical;
    });
    _prefs?.setBool('reader_vertical', _vertical);
    // The user's explicit choice pins this title's mode over auto.
    _pinTitleSettings(_titleSettings.copyWith(vertical: _vertical));
    _restartAuto();
    _showToast(_vertical ? 'وضع عمودي' : 'وضع الصفحات');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_vertical && _paged.hasClients) _jumpPaged(_page - 1);
      if (_vertical && _scroll.hasClients && _pageCount > 0) {
        _scroll.jumpTo(
          _layout()
              .offsetFor(_page - 1, _offsetFraction)
              .clamp(0.0, _scroll.position.maxScrollExtent),
        );
      }
      _prefetch(_page - 1);
      _learnWindow(_page - 1);
    });
  }

  void _toggleAuto() {
    setState(() => _auto = !_auto);
    _restartAuto();
  }

  /// Settings switch for auto-scroll: enabling shows the pill
  /// (paused — tap it to run); disabling stops scrolling and the
  /// pill disappears completely (approved preview — no pill while
  /// off, and enabling must not hide the chrome it just revealed).
  void _setAutoEnabled(bool v) {
    setState(() {
      _autoEnabled = v;
      _auto = false;
    });
    _prefs?.setBool('reader_auto_enabled', v);
    _restartAuto();
  }

  void _restartAuto() {
    _autoTimer?.cancel();
    _autoTimer = null;
    if (!_auto) return;
    if (_vertical) {
      _autoTimer = Timer.periodic(const Duration(milliseconds: 40), (_) {
        // Zoomed in place: auto-scroll must not move the page out
        // from under the reader's fingers.
        if (!_scroll.hasClients || _zoomed) return;
        if (_chrome && _sheet.isEmpty) {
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
        if (_pagedZoomed) return;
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
      if (name.isNotEmpty) _closeDropdownState();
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
            SizedBox(
              width: 52,
              height: 52,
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

  // ------------------------------------------------------------ zoom
  //
  // Smoothness contract (Tachimanga-feel): the fingers drive the
  // matrix directly, frame by frame, from their real distance and
  // focal point. During a pinch/pan the only write is
  // _zoomTransform.value — a GPU layer transform over the page's
  // RepaintBoundary. No setState, no layout, no image re-decode or
  // resize, no chrome rebuild. The old code jumped to a preset 2x
  // on the second finger, mounted a second fading copy of the page
  // inside an InteractiveViewer the in-flight gesture could not
  // reach, and rebuilt the whole reader — that was the jank.

  void _onZoomAnimTick() {
    final target = _animTarget;
    final tween = _animTween;
    if (target == null || tween == null) return;
    target.value = tween.transform(
      Curves.easeOutCubic.transform(_zoomAnim.value),
    );
    if (_zoomAnim.isCompleted) {
      final done = _animDone;
      _animTarget = null;
      _animTween = null;
      _animDone = null;
      done?.call();
    }
  }

  /// Glide [controller] to [target] (double-tap, snap-back, inertia).
  void _animateZoom(
    TransformationController controller,
    Matrix4 target, {
    VoidCallback? onDone,
    Duration duration = const Duration(milliseconds: 260),
  }) {
    _zoomAnim.stop();
    _animTarget = controller;
    _animTween = Matrix4Tween(begin: controller.value, end: target);
    _animDone = onDone;
    _zoomAnim.duration = duration;
    unawaited(_zoomAnim.forward(from: 0));
  }

  static Matrix4 _zoomMatrix(double scale, Offset translation) =>
      Matrix4.identity()
        ..translateByDouble(translation.dx, translation.dy, 0, 1)
        ..scaleByDouble(scale, scale, scale, 1);

  double get _zoomScale => _zoomTransform.value.getMaxScaleOnAxis();

  Offset get _zoomTranslation => Offset(
    _zoomTransform.value.storage[12],
    _zoomTransform.value.storage[13],
  );

  /// Keep the scaled page covering its own rect (full pan range on
  /// a tall manhwa strip, hard bounds like Tachimanga).
  Offset _clampZoomTranslation(double scale, Offset t) {
    final rect = _zoomRect;
    if (rect == null) return t;
    // Bounds flip sign below scale 1 (rubber-band), so order them.
    final minX = math.min(0.0, rect.width - rect.width * scale);
    final maxX = math.max(0.0, rect.width - rect.width * scale);
    final minY = math.min(0.0, rect.height - rect.height * scale);
    final maxY = math.max(0.0, rect.height - rect.height * scale);
    return Offset(t.dx.clamp(minX, maxX), t.dy.clamp(minY, maxY));
  }

  void _resetZoom() {
    _zoomAnim.stop();
    _animTarget = null;
    _animTween = null;
    _animDone = null;
    _zoomHold?.cancel();
    _zoomHold = null;
    _stagePointers.clear();
    _pointerPositions.clear();
    _panStartPos = null;
    _focalSamples.clear();
    _zoomTransform.value = Matrix4.identity();
    _zoomRect = null;
    _zoomClosing = false;
    _zoomedN.value = false;
    _pagedZoomedN.value = false;
  }

  /// Mount the zoom layer over [page] at identity — pixel-identical
  /// to the page beneath, so mounting is invisible — and freeze the
  /// scroll position for the whole zoom (place is retained exactly).
  bool _mountZoom(int page) {
    if (_pageCount == 0 || !_scroll.hasClients) return false;
    final layout = _layout();
    _zoomPage = page.clamp(0, _pageCount - 1);
    _zoomRect = Rect.fromLTWH(
      _sidePaddingPx,
      layout.offsetOf(_zoomPage) - _scroll.offset,
      layout.contentWidth,
      layout.pageHeight(_zoomPage),
    );
    _zoomTransform.value = Matrix4.identity();
    _zoomHold?.cancel();
    _zoomHold = _scroll.position.hold(() {});
    _zoomClosing = false;
    _zoomedN.value = true;
    return true;
  }

  void _unmountZoom() {
    _zoomHold?.cancel();
    _zoomHold = null;
    _zoomTransform.value = Matrix4.identity();
    _zoomRect = null;
    _zoomClosing = false;
    _zoomedN.value = false;
  }

  /// Close in place: glide back to scale 1, then unmount. The scroll
  /// offset never moved, so the reader lands on the identical spot.
  void _closeZoom() {
    if (!_zoomed || _zoomClosing) return;
    _zoomClosing = true;
    _animateZoom(_zoomTransform, Matrix4.identity(), onDone: _unmountZoom);
  }

  /// Double-tap in vertical mode: glide to 2.5x around the tap.
  void _openZoom(int index, {Offset? focal}) {
    if (_zoomed) {
      _closeZoom();
      return;
    }
    if (!_mountZoom(index)) return;
    final rect = _zoomRect!;
    final size = MediaQuery.of(context).size;
    final point = focal ?? Offset(size.width / 2, size.height / 2);
    final local = Offset(
      (point.dx - rect.left).clamp(0.0, rect.width),
      (point.dy - rect.top).clamp(0.0, rect.height),
    );
    const scale = 2.5;
    _animateZoom(
      _zoomTransform,
      _zoomMatrix(
        scale,
        _clampZoomTranslation(
          scale,
          Offset(-local.dx * (scale - 1), -local.dy * (scale - 1)),
        ),
      ),
    );
  }

  Offset get _focalPoint {
    final points = _pointerPositions.values.toList();
    if (points.isEmpty) return Offset.zero;
    var sum = Offset.zero;
    for (final point in points) {
      sum += point;
    }
    return sum / points.length.toDouble();
  }

  double get _pointerDistance {
    final points = _pointerPositions.values.toList();
    if (points.length < 2) return 1;
    return math.max(1.0, (points[0] - points[1]).distance);
  }

  void _beginPinch() {
    _zoomAnim.stop();
    _pinchStartDist = _pointerDistance;
    _pinchStartScale = _zoomScale;
    final rect = _zoomRect!;
    final focalLocal = _focalPoint - rect.topLeft;
    // Content point under the fingers: it stays under them for the
    // whole pinch (focal-point in-place zoom, no drift).
    _pinchAnchor = (focalLocal - _zoomTranslation) / _pinchStartScale;
    _panStartPos = null;
    _focalSamples.clear();
  }

  void _zoomPointerDown(PointerDownEvent e) {
    _stagePointers.add(e.pointer);
    _pointerPositions[e.pointer] = e.position;
    if (_stagePointers.length >= 2) {
      if (!_zoomed) {
        // Second finger: mount at identity under the fingers and
        // let THIS pinch drive the scale from 1 — no preset jump,
        // no gesture hand-off to a viewer that missed the touch.
        if (_pageCount == 0 || !_scroll.hasClients) return;
        final focal = _focalPoint;
        final at = _layout().positionAt(_scroll.offset + focal.dy);
        if (!_mountZoom(at.page)) return;
      }
      _beginPinch();
    } else if (_zoomed && !_zoomClosing) {
      _zoomAnim.stop();
      _panStartPos = e.position;
      _panStartTranslation = _zoomTranslation;
      _focalSamples
        ..clear()
        ..add((e.timeStamp, e.position));
    }
  }

  void _zoomPointerMove(PointerMoveEvent e) {
    if (!_pointerPositions.containsKey(e.pointer)) return;
    _pointerPositions[e.pointer] = e.position;
    if (!_zoomed || _zoomRect == null) return;
    if (_stagePointers.length >= 2) {
      final raw = _pinchStartScale * _pointerDistance / _pinchStartDist;
      // Rubber-band past the limits instead of a hard stop.
      final scale = raw < 1
          ? 1 - (1 - raw) * 0.35
          : raw > 4
          ? 4 + (raw - 4) * 0.25
          : raw;
      final focalLocal = _focalPoint - _zoomRect!.topLeft;
      final translation = _clampZoomTranslation(
        scale,
        focalLocal - _pinchAnchor * scale,
      );
      _zoomTransform.value = _zoomMatrix(scale, translation);
      _focalSamples.add((e.timeStamp, _focalPoint));
    } else if (_panStartPos != null) {
      final scale = _zoomScale;
      final translation = _clampZoomTranslation(
        scale,
        _panStartTranslation + (e.position - _panStartPos!),
      );
      _zoomTransform.value = _zoomMatrix(scale, translation);
      _focalSamples.add((e.timeStamp, e.position));
    }
    if (_focalSamples.length > 12) _focalSamples.removeAt(0);
  }

  void _zoomPointerUp(PointerEvent e) {
    final wasPinching = _stagePointers.length >= 2;
    _stagePointers.remove(e.pointer);
    _pointerPositions.remove(e.pointer);
    if (!_zoomed) return;
    if (_stagePointers.length == 1) {
      // Pinch -> one finger: hand over to pan without a jump.
      _panStartPos = _pointerPositions.values.first;
      _panStartTranslation = _zoomTranslation;
      _focalSamples.clear();
      return;
    }
    if (_stagePointers.isNotEmpty) return;
    _panStartPos = null;
    if (_zoomClosing) return;
    final scale = _zoomScale;
    if (scale <= 1.05) {
      _closeZoom();
      return;
    }
    if (scale > 4) {
      // Settle the rubber-band overshoot back to the limit.
      final rect = _zoomRect!;
      final centre = Offset(rect.width / 2, rect.height / 2);
      final anchor = (centre - _zoomTranslation) / scale;
      _animateZoom(
        _zoomTransform,
        _zoomMatrix(4, _clampZoomTranslation(4, centre - anchor * 4)),
      );
      return;
    }
    // Pan/pinch inertia: glide with the fingers' release velocity,
    // clamped to the page bounds.
    final velocity = _focalVelocity();
    if (velocity.distance > 60) {
      final target = _clampZoomTranslation(
        scale,
        _zoomTranslation + velocity * 0.22,
      );
      if ((target - _zoomTranslation).distance > 1) {
        _animateZoom(
          _zoomTransform,
          _zoomMatrix(scale, target),
          duration: const Duration(milliseconds: 420),
        );
      }
    }
    if (wasPinching) _focalSamples.clear();
  }

  Offset _focalVelocity() {
    if (_focalSamples.length < 2) return Offset.zero;
    final last = _focalSamples.last;
    var first = _focalSamples.first;
    for (final sample in _focalSamples) {
      if (last.$1 - sample.$1 <= const Duration(milliseconds: 120)) {
        first = sample;
        break;
      }
    }
    final dt = (last.$1 - first.$1).inMicroseconds / 1e6;
    if (dt <= 0) return Offset.zero;
    return (last.$2 - first.$2) / dt;
  }

  Widget _zoomOverlay() {
    final rect = _zoomRect;
    if (rect == null) return const SizedBox.shrink();
    final aspects = _reservedAspects();
    final page = _zoomPage.clamp(0, _pageCount - 1);
    return Positioned.fill(
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _closeZoom();
        },
        child: Stack(
          children: [
            // Transparent: the chapter stays visible around the
            // zoomed page; tapping outside it closes in place.
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _closeZoom,
                child: const ColoredBox(color: Color(0x00000000)),
              ),
            ),
            Positioned.fromRect(
              rect: rect,
              child: Listener(
                onPointerDown: _zoomPointerDown,
                onPointerMove: _zoomPointerMove,
                onPointerUp: _zoomPointerUp,
                onPointerCancel: _zoomPointerUp,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onDoubleTap: _doubleTapZoom ? _closeZoom : null,
                  // Transform-only: the page rasterises once into
                  // its boundary layer (same decoded bitmap as the
                  // page beneath — same provider and decode width,
                  // no fade, no re-decode) and pinch/pan only move
                  // that texture. The child is cached across matrix
                  // writes, so it never rebuilds mid-gesture.
                  child: ValueListenableBuilder<Matrix4>(
                    valueListenable: _zoomTransform,
                    child: RepaintBoundary(
                      child: _pageImage(
                        page,
                        aspect: aspects[page],
                        fade: false,
                      ),
                    ),
                    builder: (_, matrix, child) => Transform(
                      transform: matrix,
                      filterQuality: FilterQuality.medium,
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: MediaQuery.of(context).padding.top + 10,
              left: 14,
              // Its own glass surface with a drawn icon inside, like
              // the rest of the chrome.
              child: _glass(
                radius: 23,
                child: _iconButton(
                  'x',
                  label: 'إغلاق التكبير',
                  onTap: _closeZoom,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toastView(String text) {
    return Positioned(
      top: MediaQuery.paddingOf(context).top + _readerHeaderClearance + 8,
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

  /// Reader sheets ride the shared [AnivioSheetLayer] (scrim, drag,
  /// keyboard lift, chrome gate, glass) instead of a hand-rolled
  /// backdrop + drag + keyboard stack. The body paints no second
  /// surface over Apple's glass: native glass active = transparent
  /// body on the layer's dark-tinted surface; drawn glass / glass
  /// off keep the sheet fill exactly as before.
  Widget _sheetView() {
    final title = switch (_sheet) {
      'bookmarks' => 'العلامات المرجعية',
      'actions' => 'إجراءات الفصل',
      _ => 'إعدادات القارئ',
    };
    final sub = switch (_sheet) {
      'bookmarks' => _bookmarks.isEmpty ? '' : '${_bookmarks.length}',
      _ => '',
    };
    final media = MediaQuery.of(context);
    return AnivioSheetLayer(
      onDismiss: () => _openSheet(''),
      scrimColor: const Color(0x8C000000),
      forceDark: true,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.86),
        child: ValueListenableBuilder<bool>(
          valueListenable: liquidGlassN,
          builder: (context, glassOn, child) => Container(
            decoration: BoxDecoration(
              color: glassOn && nativeGlassActive
                  ? const Color(0x00000000)
                  : anivioSheetFill(_C.sheetBg),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(30),
              ),
              border: glassOn && nativeGlassActive
                  ? null
                  : const Border(top: BorderSide(color: Color(0x1FFFFFFF))),
            ),
            child: child,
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
                    // Animated dismissal through the layer, like a
                    // scrim tap or a drag — not an instant vanish.
                    Builder(
                      builder: (sheetContext) => _iconButton(
                        'x',
                        label: 'إغلاق',
                        onTap: () async {
                          if (!await anivioCloseSheet(sheetContext)) {
                            _openSheet('');
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
                  child: TweenAnimationBuilder<double>(
                    key: ValueKey(_sheet),
                    tween: Tween(begin: 0, end: 1),
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                    builder: (context, t, child) => nativeGlassActive
                        ? child!
                        : Opacity(
                            opacity: t,
                            child: Transform.translate(
                              offset: Offset(0, (1 - t) * 14),
                              child: child,
                            ),
                          ),
                    child: switch (_sheet) {
                      'bookmarks' => _bookmarksBody(),
                      'actions' => _actionsBody(),
                      _ => _settingsBody(),
                    },
                  ),
                ),
              ),
            ],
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
    unawaited(chapterBookmarks.load(_chapterWorkKey));
    final readNumbers = _readEventNumbers();
    final dlStates = chapterDownloadStates(
      _downloads,
      _title,
      mediaId: _mediaId,
    );
    Widget rowAt(int i) {
      final index = _chapters.length - 1 - i;
      final chapter = _chapters[index];
      return _chapterRow(
        chapter,
        index,
        readNumbers,
        dlStates[num.tryParse(chapter.number)] ?? ChapterDownloadState.none,
      );
    }

    // One lazy list at every length, fixed 46px rows (itemExtent:
    // no per-row measuring, exact initial offset, cheap flings on
    // 1000-chapter lists). Short lists shrink-wrap so the panel
    // keeps its preview sizing; the controller exists only while
    // the dropdown is open (see _openDropdown).
    return ListView.builder(
      controller: _chaptersScroll,
      padding: const EdgeInsets.all(8),
      itemExtent: 46,
      shrinkWrap: _chapters.length <= 20,
      itemCount: _chapters.length,
      itemBuilder: (context, i) => rowAt(i),
    );
  }

  /// One floating-list row — preview .popChap exactly: 46px,
  /// padding 11/12, radius 14, 7px dot, 14/600 label
  /// «الفصل N - العنوان», current row crimson .20 with accent dot
  /// and a 19px check at the end, pressed row white .10. Read
  /// chapters keep their state as a dimmed label/dot (preview
  /// sheet .isRead colour); downloaded/bookmarked keep a small
  /// muted glyph so no state is lost. In multi-select the dot
  /// slot becomes the selection check.
  Widget _chapterRow(
    Chapter c,
    int index,
    Set<num> readNumbers,
    ChapterDownloadState dlState,
  ) {
    final current = index == _chapterIndex;
    final n = num.tryParse(c.number);
    // Read means actually read (dated event / marked this session),
    // never merely "before the current chapter".
    final read =
        !current &&
        n != null &&
        (readNumbers.contains(n) || _markedRead.contains(c.id));
    final selecting = _chapterSelection.active;
    final selected = selecting && _chapterSelection.contains(c);
    final bookmarked =
        n != null && chapterBookmarks.isBookmarked(_chapterWorkKey, n);
    final title = c.displayTitle;
    // Preview label form; a bare «Chapter N» title would only
    // repeat the number, so it is not appended.
    final label =
        title.isEmpty ||
            title.toLowerCase() == 'chapter ${c.number}'.toLowerCase()
        ? 'الفصل ${c.number}'
        : 'الفصل ${c.number} - $title';
    return GestureDetector(
      key: ValueKey('chapter${c.number}'),
      onLongPress: () => setState(() {
        if (selecting) {
          _chapterSelection.toggle(c);
        } else {
          _chapterSelection.start(c);
        }
      }),
      // Pressed highlight via notifier: only rows repaint, never
      // the whole reader behind the dropdown.
      onTapDown: (_) => _pressedChapterN.value = c.id,
      onTapUp: (_) => _pressedChapterN.value = null,
      onTapCancel: () => _pressedChapterN.value = null,
      onTap: selecting
          ? () => setState(() => _chapterSelection.toggle(c))
          : () {
              setState(_closeDropdownState);
              unawaited(_openChapter(index));
            },
      behavior: HitTestBehavior.opaque,
      child: Semantics(
        button: true,
        selected: selecting ? selected : null,
        label: selecting
            ? (selected
                  ? 'إلغاء تحديد الفصل ${c.number}'
                  : 'تحديد الفصل ${c.number}')
            : 'الفصل ${c.number}${current ? '، الحالي' : ''}'
                  '${read ? '، مقروء' : ''}',
        child: ValueListenableBuilder<String?>(
          valueListenable: _pressedChapterN,
          builder: (context, pressedId, child) => Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: pressedId == c.id
                  ? const Color(0x1AFFFFFF)
                  : current
                  ? const Color(0x33E11D48)
                  : selected
                  ? const Color(0x24E11D48)
                  : null,
              borderRadius: BorderRadius.circular(14),
            ),
            child: child,
          ),
          child: Row(
            children: [
              if (selecting)
                ChapterSelectCheck(selected: selected)
              else
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: current
                        ? const Color(0xFFFB7185)
                        : read
                        ? const Color(0x40FFFFFF)
                        : const Color(0x73FFFFFF),
                  ),
                ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: read
                        ? const Color(0xFF9D98A3)
                        : const Color(0xFFF5F3F4),
                  ),
                ),
              ),
              if (bookmarked) ...[
                const SizedBox(width: 8),
                const AnivioIcon(
                  'bookmark',
                  size: 14,
                  color: Color(0xFFFDA4AF),
                ),
              ],
              if (dlState != ChapterDownloadState.none) ...[
                const SizedBox(width: 8),
                AnivioIcon(
                  'download',
                  size: 14,
                  color: switch (dlState) {
                    ChapterDownloadState.completed => const Color(0xFF6EE7B7),
                    ChapterDownloadState.failed => const Color(0xFFFDA4AF),
                    _ => const Color(0xFFFCD34D),
                  },
                ),
              ],
              if (!selecting && current) ...[
                const SizedBox(width: 11),
                const AnivioIcon(
                  'check',
                  size: 19,
                  color: Color(0xFFFB7185),
                  strokeWidth: 3,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ------------------------------------------------ chapter multi-select

  void _selectRebuild() {
    if (mounted && _dropdown == 'chapters') setState(() {});
  }

  String get _chapterWorkKey =>
      chapterBookmarkWorkKey(mediaId: _mediaId, title: _title);

  List<Chapter> get _selectedChapters =>
      _chapterSelection.selectedIn(_chapters);

  List<num> get _selectedNumbers => [
    for (final c in _selectedChapters) ?num.tryParse(c.number),
  ];

  int get _selectedDownloadedCount => _selectedNumbers
      .where(
        (n) =>
            chapterDownloadState(_downloads, _title, n, mediaId: _mediaId) ==
            ChapterDownloadState.completed,
      )
      .length;

  bool get _selectedAllBookmarked {
    final numbers = _selectedNumbers;
    return numbers.isNotEmpty &&
        numbers.every((n) => chapterBookmarks.isBookmarked(_chapterWorkKey, n));
  }

  Widget _chapterSelectionBar() {
    return ChapterSelectionBar(
      onGlass: true,
      count: _chapterSelection.count,
      downloadedCount: _selectedDownloadedCount,
      allBookmarked: _selectedAllBookmarked,
      onClose: () => setState(() => _chapterSelection.exit()),
      onSelectAll: () => setState(() => _chapterSelection.selectAll(_chapters)),
      onRange: () => setState(() => _selectSheet = 'range'),
      onInvert: () => setState(() => _chapterSelection.invert(_chapters)),
      onUnreadOnly: () => setState(
        () => _chapterSelection.selectUnread(
          _chapters,
          _mediaId == null ? const {} : historyStore.readOf(_mediaId!),
        ),
      ),
      onMarkRead: () => _bulkMarkRead(true),
      onMarkUnread: () => _bulkMarkRead(false),
      onDownload: _bulkDownload,
      onBookmark: _bulkBookmark,
      onDeleteDownloads: () => setState(() => _selectSheet = 'deleteDownloads'),
    );
  }

  Widget _selectSheetView() {
    return Positioned.fill(
      child: switch (_selectSheet) {
        'range' => ChapterRangeSheet(
          onRange: (from, to) =>
              _chapterSelection.selectRange(_chapters, from, to),
          onClose: () => setState(() => _selectSheet = ''),
        ),
        'queue' => BulkDownloadQueueSheet(
          engine: _downloads,
          title: _title,
          mediaId: _mediaId,
          downloader: _bulkDownloader,
          onClose: () => setState(() => _selectSheet = ''),
        ),
        _ => ChapterDeleteDownloadsSheet(
          count: _selectedDownloadedCount,
          onConfirmed: _bulkDeleteDownloads,
          onClose: () => setState(() => _selectSheet = ''),
        ),
      },
    );
  }

  void _showUndoToast(String message, Future<void> Function() undo) {
    _undoToastTimer?.cancel();
    setState(() => _undoToast = (message: message, undo: undo));
    _undoToastTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _undoToast = null);
    });
  }

  Widget _undoToastView() {
    final toast = _undoToast!;
    final media = MediaQuery.of(context);
    return Positioned(
      left: 18,
      right: 18,
      bottom: media.padding.bottom + 92,
      child: Center(
        child: ChapterUndoToast(
          message: toast.message,
          onUndo: () {
            _undoToastTimer?.cancel();
            setState(() => _undoToast = null);
            unawaited(toast.undo());
          },
        ),
      ),
    );
  }

  Future<void> _bulkMarkRead(bool seen) async {
    final id = _mediaId;
    final numbers = _selectedNumbers;
    if (id == null || numbers.isEmpty) {
      _showToast('تعليم الفصول يحتاج عملاً معروفاً');
      return;
    }
    final undo = await historyStore.setReadBulk(
      id,
      numbers,
      seen,
      title: _title,
    );
    if (!mounted) return;
    _showUndoToast(
      seen
          ? 'تعليم ${numbers.length} فصل كمقروء'
          : 'إلغاء تعليم ${numbers.length} فصل كمقروء',
      () => historyStore.undoReadBulk(undo),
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
    _showUndoToast(
      bookmarked
          ? 'أُضيفت علامة إلى ${numbers.length} فصل'
          : 'أُزيلت العلامة من ${numbers.length} فصل',
      () => chapterBookmarks.restore(_chapterWorkKey, numbers, before),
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
      engine: _downloads,
      title: _title,
      poster: widget.args?.cover ?? '',
      mediaId: _mediaId,
      chapters: chapters,
      fetchPages: (c) =>
          widget.pagesLoader?.call(c) ??
          mangaRepo.pages(c.id, title: _title, chapterNumber: c.number),
    );
    if (!mounted) return;
    _showToast(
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
        _downloads,
        _title,
        n,
        mediaId: _mediaId,
      );
      if (item != null && _downloads.completed.contains(item)) {
        _downloads.deleteCompleted(item.id);
        deleted++;
      }
    }
    setState(() => _selectSheet = '');
    _showToast('انحذفت تنزيلات $deleted فصل من جهازك');
  }

  DownloadItem? _chapterDownloadIn(List<DownloadItem> items) {
    for (final item in items) {
      if (downloadMatches(
        item,
        DownloadKind.chapter,
        _title,
        _chapterNumber,
        mediaId: _mediaId,
      )) {
        return item;
      }
    }
    return null;
  }

  void _markCurrentRead() {
    final key = _chapter?.id ?? '$_chapterNumber';
    _markedRead.add(key);
    try {
      recordProgress(
        Media(_title, widget.args?.cover ?? '', id: _mediaId, manga: true),
        manga: true,
        position: '$_chapterNumber',
        chapterId: _chapter?.id,
        completed: true,
      );
    } catch (_) {}
    _showToast('تعليم الفصل $_chapterNumber كمقروء');
    setState(() {});
  }

  /// ⋯ sheet — actions ON this chapter (approved preview). Reading
  /// settings live in the gear sheet only; nothing here changes how
  /// the reader behaves.
  Widget _actionsBody() {
    final completed = _downloads.completedFor(
      DownloadKind.chapter,
      _title,
      _chapterNumber,
      mediaId: _mediaId,
    );
    final active = _chapterDownloadIn(_downloads.active);
    final queued = _chapterDownloadIn(_downloads.queued);
    final read =
        _markedRead.contains(_chapter?.id ?? '$_chapterNumber') ||
        _readEventNumbers().contains(_chapterNumber);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _downloadActionRow(
          completed: completed,
          active: active,
          queued: queued,
        ),
        if (completed != null) ...[
          const SizedBox(height: 10),
          HoldConfirmButton(
            key: const ValueKey('readerDeleteDownload'),
            label: 'حذف تنزيل الفصل',
            onConfirmed: () {
              _downloads.deleteCompleted(completed.id);
              _showToast('انحذف تنزيل الفصل $_chapterNumber');
              setState(() {});
            },
          ),
        ],
        _actionRow(
          'share-2',
          'مشاركة',
          'نسخ عنوان الفصل',
          key: const ValueKey('readerShare'),
          onTap: _shareChapter,
        ),
        _actionRow(
          read ? 'check' : 'eye',
          read ? 'الفصل مقروء' : 'تعليم كمقروء',
          'الفصل $_chapterNumber',
          key: const ValueKey('readerMarkRead'),
          onTap: _markCurrentRead,
        ),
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
    );
  }

  /// First action in ⋯, crimson (approved preview): download this
  /// chapter, with live progress while it runs and the downloaded
  /// state once it is on the device.
  Widget _downloadActionRow({
    required DownloadItem? completed,
    required DownloadItem? active,
    required DownloadItem? queued,
  }) {
    final running = active ?? queued;
    final pct = running == null
        ? null
        : (running.progress * 100).floor().clamp(0, 100);
    final title = completed != null
        ? 'منزّل — جاهز دون اتصال'
        : active != null
        ? 'جارٍ تنزيل الفصل… $pct%'
        : queued != null
        ? 'في طابور التنزيل'
        : 'تنزيل الفصل';
    final sub = completed != null
        ? 'الفصل $_chapterNumber على جهازك'
        : running != null && running.pagesTotal > 0
        ? '${running.pagesDone} من ${running.pagesTotal} صفحة'
        : 'الفصل $_chapterNumber';
    return GestureDetector(
      key: const ValueKey('readerDownloadRow'),
      onTap: completed != null
          ? () => _showToast('الفصل منزّل على جهازك')
          : running != null
          ? () {
              if (active != null) {
                _downloads.cancel(active.id);
              } else {
                _downloads.removeFromQueue(queued!.id);
              }
              _showToast('توقف تنزيل الفصل $_chapterNumber');
              setState(() {});
            }
          : _downloadChapter,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: _C.glassLine)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(
                  width: 44,
                  height: 44,
                  child: Center(
                    child: AnivioIcon(
                      completed != null ? 'check' : 'download',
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
                if (running != null)
                  const AnivioIcon('x', size: 18, color: _C.muted),
              ],
            ),
            if (running != null) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: running.progress.clamp(0.0, 1.0),
                  minHeight: 5,
                  backgroundColor: const Color(0x29FFFFFF),
                  valueColor: const AlwaysStoppedAnimation<Color>(_C.crimson),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _settingsBody() {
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
              _pinTitleSettings(_titleSettings.copyWith(rtl: _rtl));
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
          'مناطق اللمس — عمودي',
          _seg(
            [
              ('default', 'افتراضي', null),
              ('reverse', 'معكوس', null),
              ('off', 'إيقاف', null),
            ],
            _tapZonesVertical,
            (v) {
              setState(() => _tapZonesVertical = v);
              _prefs?.setString('reader_tap_zones_vertical', v);
              _pinTitleSettings(_titleSettings.copyWith(tapZonesVertical: v));
            },
          ),
        ),
        _group(
          'hand',
          'مناطق اللمس — صفحات',
          _seg(
            [
              ('default', 'افتراضي', null),
              ('reverse', 'معكوس', null),
              ('off', 'إيقاف', null),
            ],
            _tapZonesPaged,
            (v) {
              setState(() => _tapZonesPaged = v);
              _prefs?.setString('reader_tap_zones_paged', v);
              _pinTitleSettings(_titleSettings.copyWith(tapZonesPaged: v));
            },
          ),
        ),
        _group('sun', 'خلفية القارئ', _swatches()),
        _group(
          'side-margins',
          'الحشو الجانبي',
          Row(
            children: [
              Expanded(
                child: _valueSlider(_sidePadding / 20, (t) {
                  setState(() => _sidePadding = (t * 20).roundToDouble());
                  _prefs?.setDouble('reader_side_padding', _sidePadding);
                  _pinTitleSettings(
                    _titleSettings.copyWith(sidePadding: _sidePadding),
                  );
                }, sliderKey: const ValueKey('readerSidePaddingSlider')),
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
          'rows-3',
          'فجوة الصفحات — عمودي',
          _gapRow(
            _gapVertical,
            sliderKey: const ValueKey('readerGapVerticalSlider'),
            valueKey: const ValueKey('readerGapVerticalValue'),
            onChanged: (v) {
              setState(() => _gapVertical = v);
              _prefs?.setDouble('reader_gap_vertical', v);
              _pinTitleSettings(_titleSettings.copyWith(gapVertical: v));
            },
          ),
        ),
        _group(
          'book-open',
          'فجوة الصفحات — صفحات',
          _gapRow(
            _gapPaged,
            sliderKey: const ValueKey('readerGapPagedSlider'),
            valueKey: const ValueKey('readerGapPagedValue'),
            onChanged: (v) {
              setState(() => _gapPaged = v);
              _prefs?.setDouble('reader_gap_paged', v);
              _pinTitleSettings(_titleSettings.copyWith(gapPaged: v));
            },
          ),
        ),
        _group(
          'image',
          'جودة الصور',
          _seg(
            [
              (readerQualitySaver, 'توفير', null),
              (readerQualityHigh, 'عالية', null),
              (readerQualityMax, 'قصوى', null),
            ],
            _quality,
            (v) {
              setState(() => _quality = v);
              _prefs?.setString('reader_quality', v);
              _prefetched.clear();
              _prefetch(_page - 1);
            },
          ),
        ),
        _group(
          'crop',
          'قص حدود الصورة',
          _toggleRow('يزيل الإطارات حول الصفحة تلقائيًا', _borderCrop, (v) {
            // Cropped aspects differ: the frozen median refreezes.
            _frozenMedianAspect = null;
            setState(() => _borderCrop = v);
            _prefs?.setBool('reader_border_crop', v);
            _pinTitleSettings(_titleSettings.copyWith(borderCrop: v));
            if (v) _learnWindow(_page - 1);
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
          _toggleRow('تشغيل التمرير التلقائي', _autoEnabled, (v) {
            if (v != _autoEnabled) _setAutoEnabled(v);
          }),
        ),
        if (!_titleSettings.isEmpty)
          _group(
            'eraser',
            'هذا العمل',
            _actionRow(
              'eraser',
              'إعدادات هذا العمل',
              'إرجاعها للإعدادات العامة',
              key: const ValueKey('readerResetTitleSettings'),
              onTap: _resetTitleSettings,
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
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: _C.glassLine)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              height: 44,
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
  Widget _gapRow(
    double gap, {
    required Key sliderKey,
    required Key valueKey,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        Expanded(
          child: _valueSlider(
            gap / 32,
            (t) => onChanged((t * 32).roundToDouble()),
            sliderKey: sliderKey,
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 44,
          child: Text(
            '${gap.round()}',
            key: valueKey,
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
    );
  }

  /// Forget this title's pinned settings; globals (and auto mode
  /// next open) take over again.
  void _resetTitleSettings() {
    _titleSettings = const ReaderTitleSettings();
    _prefs?.remove(_titleKey);
    // Apply the global defaults right now, not just next open.
    final p = _prefs;
    if (p != null) {
      final legacyZones = p.getString('reader_tap_zones') ?? 'default';
      setState(() {
        _rtl = p.getBool('reader_rtl') ?? true;
        _tapZonesVertical =
            p.getString('reader_tap_zones_vertical') ?? legacyZones;
        _tapZonesPaged = p.getString('reader_tap_zones_paged') ?? legacyZones;
        _sidePadding = (p.getDouble('reader_side_padding') ?? 0).clamp(0, 20);
        _borderCrop = p.getBool('reader_border_crop') ?? false;
        _frozenMedianAspect = null;
        _gapVertical = (p.getDouble('reader_gap_vertical') ?? 0).clamp(0, 32);
        _gapPaged = (p.getDouble('reader_gap_paged') ?? 0).clamp(0, 32);
      });
      final globalVertical = p.getBool('reader_vertical') ?? true;
      if (globalVertical != _vertical) _toggleMode();
      // _toggleMode pins the mode per title; a reset must not.
      _titleSettings = const ReaderTitleSettings();
      _prefs?.remove(_titleKey);
    }
    _showToast('رجعت إعدادات هذا العمل للعامة');
  }

  Widget _valueSlider(
    double t,
    ValueChanged<double> onChanged, {
    Key? sliderKey,
  }) {
    if (nativeGlassActive) {
      return SizedBox(
        key: sliderKey,
        height: 44,
        child: NativeGlassSlider(
          value: t.clamp(0.0, 1.0),
          // Reader sheet is always dark; pin the slider's style and
          // its visible maximum track (see NativeGlassControls).
          dark: true,
          onChanged: onChanged,
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        void pick(double dx) {
          if (box.maxWidth <= 0) return;
          onChanged((1 - dx / box.maxWidth).clamp(0.0, 1.0));
        }

        return GestureDetector(
          key: sliderKey,
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => pick(d.localPosition.dx),
          onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
          // Fill from the reading-start edge (right in RTL sheet).
          // Same 44px reserve as the native slider, so the row
          // height never shifts with Liquid Glass on/off.
          child: _ReaderSliderTrack(t: t, rtl: true, height: 44),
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
    // Apple's native segmented lens when glass is on (was drawn).
    return GlassSegmented(
      labels: [for (final it in items) it.$2],
      selected: items.indexWhere((it) => it.$1 == value).clamp(0, items.length - 1),
      onPick: (i) => onPick(items[i].$1),
      height: 44,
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
          // One reserved size (Apple's 51x44) in every state —
          // native, drawn, placeholder — so the row never shifts
          // when the platform switch mounts.
          SizedBox(
            width: 51,
            height: 44,
            child: AnivioAppleSwitch(
              value: on,
              onChanged: onPick,
              semanticLabel: title,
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
              child: Center(
                child: AnivioIcon('bookmark', size: 26, color: _C.faint),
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
                _offsetFraction = 0;
                _scroll.jumpTo(
                  _layout()
                      .offsetOf(p - 1)
                      .clamp(0.0, _scroll.position.maxScrollExtent),
                );
              }
            },
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: _C.glassLine)),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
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

/// One reader-chrome icon button: a drawn icon (Apple SF Symbol on
/// iOS) inside the chrome's single glass surface. Press feedback is
/// local state, so a tap never rebuilds the reader. Swipe-open from
/// the button's own side (approved preview): drag/fling down on ⋯
/// opens chapter actions, up on the gear opens reading settings;
/// tap still opens the same sheet.
class _ReaderChromeIconButton extends StatefulWidget {
  const _ReaderChromeIconButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.on = false,
    this.dimmed = false,
    this.badge = 0,
    this.onSwipeDown,
    this.onSwipeUp,
  });

  final String icon;

  /// Meaningful accessibility name, never the icon's file name.
  final String label;
  final VoidCallback? onTap;
  final bool on;
  final bool dimmed;
  final int badge;
  final VoidCallback? onSwipeDown;
  final VoidCallback? onSwipeUp;

  @override
  State<_ReaderChromeIconButton> createState() =>
      _ReaderChromeIconButtonState();
}

class _ReaderChromeIconButtonState extends State<_ReaderChromeIconButton> {
  bool _pressed = false;
  double _dragDy = 0;

  bool get _hasSwipe => widget.onSwipeDown != null || widget.onSwipeUp != null;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.label,
      selected: widget.on ? true : null,
      child: GestureDetector(
        onTap: widget.onTap,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onVerticalDragStart: _hasSwipe ? (_) => _dragDy = 0 : null,
        onVerticalDragUpdate: _hasSwipe ? (d) => _dragDy += d.delta.dy : null,
        onVerticalDragEnd: _hasSwipe
            ? (d) {
                final v = d.primaryVelocity ?? 0;
                if ((_dragDy > 24 || v > 300) && widget.onSwipeDown != null) {
                  widget.onSwipeDown!();
                } else if ((_dragDy < -24 || v < -300) &&
                    widget.onSwipeUp != null) {
                  widget.onSwipeUp!();
                }
              }
            : null,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 46,
          height: 46,
          child: Stack(
            children: [
              Center(
                child: AnimatedScale(
                  scale: _pressed ? 0.88 : 1,
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOutCubic,
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      // Selected state stays readable inside the one
                      // surface (was the native button's crimson
                      // glass); unselected is bare icon on glass.
                      color: widget.on
                          ? const Color(0x40E11D48)
                          : const Color(0x00000000),
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: AnivioIcon(
                        widget.icon,
                        size: 22,
                        color: widget.dimmed
                            ? _C.faint
                            : widget.on
                            ? _C.crimson2
                            : _C.iconBtn,
                        filled: widget.on && widget.icon == 'bookmark',
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.badge > 0)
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
                        '${widget.badge}',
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
      ),
    );
  }
}

/// Drawn slider track shared by the page slider and the settings
/// value sliders: unfilled track white at 0.35 alpha (was 0.16 —
/// invisible on the dark chrome), crimson fill from the
/// reading-start edge, and the 22px thumb clamped inside the track
/// at both ends (was half-clipped past the edge at t=0/t=1).
class _ReaderSliderTrack extends StatelessWidget {
  const _ReaderSliderTrack({
    required this.t,
    required this.rtl,
    this.height = 36,
  });

  /// 0..1 from the reading-start edge.
  final double t;

  /// Reading-start edge is the right in RTL, the left in LTR.
  final bool rtl;
  final double height;

  static const double _thumb = 22;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth.isFinite ? box.maxWidth : 0.0;
        final clampedT = math.min(math.max(t, 0.0), 1.0);
        // Thumb centre travels between the two inset ends, so the
        // whole thumb always stays inside the track.
        final travel = math.max(0.0, width - _thumb);
        final centre = rtl
            ? width - _thumb / 2 - clampedT * travel
            : _thumb / 2 + clampedT * travel;
        final thumbLeft = math.min(
          math.max(centre - _thumb / 2, 0.0),
          math.max(0.0, width - _thumb),
        );
        final fillWidth = rtl ? width - centre : centre;
        return SizedBox(
          height: height,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                height: 6,
                decoration: BoxDecoration(
                  // 0x59 = 0.35 alpha, the visibility floor.
                  color: const Color(0x59FFFFFF),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
              Positioned(
                left: rtl ? null : 0,
                right: rtl ? 0 : null,
                width: math.min(math.max(fillWidth, 0.0), width),
                child: Container(
                  height: 6,
                  decoration: BoxDecoration(
                    color: _C.crimson,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              Positioned(
                left: thumbLeft,
                child: Container(
                  width: _thumb,
                  height: _thumb,
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFFFF),
                    shape: BoxShape.circle,
                    border: Border.all(color: _C.crimson, width: 3),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
