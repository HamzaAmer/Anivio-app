// Reader v2 engine: the pure logic under the reader screen.
//
// True page dimensions (backend-provided when available, otherwise
// learned from the decoded image and cached per page URL), reserved
// aspect ratios so pages never jump while loading, in-page resume
// (page + offset fraction inside the page), content-aware border
// crop, per-mode page gap / tap zones, per-title auto mode and
// per-title settings, and decode-width / image-quality rules.
//
// Everything here is pure Dart so it is unit-tested without pumping
// the reader. The screen owns widgets, gestures and persistence;
// this file owns the math and the decisions.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

/// Fallback page aspect (width / height) before any page of the
/// chapter has been measured: a typical manga page. Manhwa strips
/// correct this from the first decoded page (median of known pages).
const readerFallbackAspect = 600 / 880;

/// Per-side border-crop fractions of the page (0 = no crop).
class PageCrop {
  const PageCrop({
    this.left = 0,
    this.top = 0,
    this.right = 0,
    this.bottom = 0,
  });

  final double left, top, right, bottom;

  bool get isEmpty => left == 0 && top == 0 && right == 0 && bottom == 0;

  /// Aspect of the visible (cropped) page given the raw aspect.
  double croppedAspect(double rawAspect) =>
      rawAspect * (1 - left - right) / (1 - top - bottom);

  @override
  bool operator ==(Object other) =>
      other is PageCrop &&
      left == other.left &&
      top == other.top &&
      right == other.right &&
      bottom == other.bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'PageCrop($left, $top, $right, $bottom)';
}

/// Content-aware border detection over a small RGBA sample of the
/// page. A row/column counts as border when (nearly) every pixel is
/// near-uniform paper: near-white or near-black, matching the family
/// of the corner it grows from. Scanning stops at the first content
/// row/column, so artwork that touches the edge is never eaten, and
/// each side is capped at [maxFraction] so a mostly-blank page can
/// never crop itself away. A page with no uniform frame returns
/// [PageCrop] empty — unlike the old fixed 4.5% scale, content is
/// never cut just because crop is on.
PageCrop detectBorderCrop(
  Uint8List rgba,
  int width,
  int height, {
  double maxFraction = 0.12,
}) {
  if (width < 8 || height < 8 || rgba.length < width * height * 4) {
    return const PageCrop();
  }

  // -1 near-black, 1 near-white, 0 anything else (content).
  int family(int x, int y) {
    final i = (y * width + x) * 4;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final lo = math.min(r, math.min(g, b));
    final hi = math.max(r, math.max(g, b));
    if (hi - lo > 24) return 0; // coloured: content, not paper
    if (lo >= 238) return 1;
    if (hi <= 18) return -1;
    return 0;
  }

  // A line is border when >=98% of its pixels share one paper family.
  bool lineIsBorder(int length, int Function(int) at) {
    var white = 0, black = 0;
    for (var i = 0; i < length; i++) {
      final f = at(i);
      if (f == 1) white++;
      if (f == -1) black++;
    }
    final need = (length * 0.98).ceil();
    return white >= need || black >= need;
  }

  final maxX = (width * maxFraction).floor();
  final maxY = (height * maxFraction).floor();

  var top = 0;
  while (top < maxY && lineIsBorder(width, (x) => family(x, top))) {
    top++;
  }
  var bottom = 0;
  while (bottom < maxY &&
      lineIsBorder(width, (x) => family(x, height - 1 - bottom))) {
    bottom++;
  }
  var left = 0;
  while (left < maxX && lineIsBorder(height, (y) => family(left, y))) {
    left++;
  }
  var right = 0;
  while (right < maxX &&
      lineIsBorder(height, (y) => family(width - 1 - right, y))) {
    right++;
  }

  // A uniformly blank sample (failed decode, blank page) would eat
  // the caps on every side: that is not a frame, crop nothing.
  if (top >= maxY && bottom >= maxY && left >= maxX && right >= maxX) {
    return const PageCrop();
  }
  return PageCrop(
    left: left / width,
    top: top / height,
    right: right / width,
    bottom: bottom / height,
  );
}

/// Median of the known page aspects, or null when none are known.
double? medianAspect(Iterable<double> aspects) {
  final known = [
    for (final a in aspects)
      if (a > 0 && a.isFinite) a,
  ]..sort();
  if (known.isEmpty) return null;
  final mid = known.length ~/ 2;
  return known.length.isOdd ? known[mid] : (known[mid - 1] + known[mid]) / 2;
}

/// The aspect to reserve for a page whose true size is not known yet:
/// the chapter's own median (pages of one chapter share a shape), so
/// a manhwa strip reserves strip-shaped space from page two onward.
double reservedAspect({
  double? own,
  Iterable<double> chapterAspects = const [],
}) => own ?? medianAspect(chapterAspects) ?? readerFallbackAspect;

/// Deterministic vertical layout of a chapter: with every page's
/// aspect reserved up front, each page's offset/height is known
/// before it loads, which is what makes in-page resume (page +
/// fraction inside the page), exact slider seeks and an honest
/// current-page derivation possible instead of scroll-fraction
/// guessing.
class ReaderLayout {
  ReaderLayout({
    required List<double> aspects,
    required this.contentWidth,
    this.gap = 0,
    this.header = 0,
  }) : aspects = List.unmodifiable(aspects);

  /// Visible aspect (width/height) per page, crop already applied.
  final List<double> aspects;
  final double contentWidth;

  /// Vertical gap between pages, in logical pixels.
  final double gap;

  /// Spacer above page 1 (chrome clearance).
  final double header;

  int get pageCount => aspects.length;

  double pageHeight(int index) =>
      contentWidth / aspects[index.clamp(0, pageCount - 1)];

  /// Scroll offset of the top of [index] (0-based).
  double offsetOf(int index) {
    var y = header;
    for (var i = 0; i < index && i < pageCount; i++) {
      y += pageHeight(i) + gap;
    }
    return y;
  }

  /// Scroll offset for [fraction] (0..1) inside page [index].
  double offsetFor(int index, double fraction) =>
      offsetOf(index) + pageHeight(index) * fraction.clamp(0.0, 1.0);

  double get totalHeight => pageCount == 0
      ? header
      : offsetOf(pageCount - 1) + pageHeight(pageCount - 1);

  /// Where a scroll [offset] sits: the page whose body contains it
  /// (gaps belong to the page above) and the fraction through that
  /// page. Offsets in the header read as page 1 at fraction 0.
  ({int page, double fraction}) positionAt(double offset) {
    if (pageCount == 0) return (page: 0, fraction: 0);
    var y = header;
    for (var i = 0; i < pageCount; i++) {
      final h = pageHeight(i);
      if (offset < y + h + gap || i == pageCount - 1) {
        return (page: i, fraction: ((offset - y) / h).clamp(0.0, 1.0));
      }
      y += h + gap;
    }
    return (page: pageCount - 1, fraction: 1);
  }
}

/// Image-quality choices. Real decode widths, never labels over the
/// same bitmap: saver decodes below the screen (data/battery, the
/// user's explicit trade), high decodes at the full physical width,
/// max decodes at twice it so pinch zoom stays sharp.
const readerQualitySaver = 'saver';
const readerQualityHigh = 'high';
const readerQualityMax = 'max';

/// Decode width for a page. High/max never cap below the screen's
/// physical width (the old 1200/1600 caps softened wide phones).
/// Very tall strips are held to 1.25x even on max: a 1:8 strip at
/// 2x physical width is a >100MB bitmap for no visible gain.
int readerDecodeWidth({
  required double physicalWidth,
  required String quality,
  double? aspect,
}) {
  var factor = switch (quality) {
    readerQualitySaver => 0.6,
    readerQualityMax => 2.0,
    _ => 1.0,
  };
  if (aspect != null && aspect < 0.4 && factor > 1.25) factor = 1.25;
  return (physicalWidth * factor).round().clamp(240, 4096);
}

/// Per-title auto mode. Long-strip works (manhwa/manhua: KR/CN/TW)
/// read vertical; Japanese manga reads paged RTL. When the origin is
/// unknown, the pages themselves decide: a median aspect under 0.55
/// is a strip, around 0.7 is a manga page. Returns null when nothing
/// decides yet (caller keeps the global default).
bool? readerAutoVertical({
  String? country,
  String? format,
  Iterable<double> aspects = const [],
}) {
  switch (country?.toUpperCase()) {
    case 'KR':
    case 'CN':
    case 'TW':
      return true;
    case 'JP':
      return false;
  }
  final median = medianAspect(aspects);
  if (median != null) return median < 0.55;
  return null;
}

/// What a stage tap means. Tap zones are configured per mode
/// (vertical / paged separately): 'default', 'reverse', or 'off'
/// (side taps do nothing; scrolling/swiping still turns pages).
/// The centre third always toggles the chrome.
enum ReaderTapAction { forward, back, chrome, none }

ReaderTapAction readerTapAction({
  required double x,
  required double width,
  required bool rtl,
  required String zones,
}) {
  if (width <= 0) return ReaderTapAction.none;
  if (x > width / 3 && x < width * 2 / 3) return ReaderTapAction.chrome;
  if (zones == 'off') return ReaderTapAction.none;
  final forwardOnLeft = rtl != (zones == 'reverse');
  final forward = forwardOnLeft ? x < width / 2 : x > width / 2;
  return forward ? ReaderTapAction.forward : ReaderTapAction.back;
}

/// One learned page: true pixel size and (once analysed) its border
/// crop. Cached per page URL so revisits reserve the exact aspect
/// with zero layout jump, and crop never re-analyses.
class LearnedPage {
  const LearnedPage({required this.width, required this.height, this.crop});

  final int width, height;

  /// Null = not analysed yet; [PageCrop] empty = analysed, no frame.
  final PageCrop? crop;

  double get aspect => width / height;

  LearnedPage withCrop(PageCrop crop) =>
      LearnedPage(width: width, height: height, crop: crop);
}

/// Bounded, serialisable cache of [LearnedPage] by URL. Insertion
/// order is recency: re-learning a page refreshes it, and overflow
/// evicts the oldest entries.
class PageDimensionCache {
  PageDimensionCache({this.capacity = 600});

  final int capacity;
  final Map<String, LearnedPage> _pages = {};

  LearnedPage? operator [](String url) => _pages[url];
  int get length => _pages.length;

  void learn(String url, LearnedPage page) {
    _pages.remove(url);
    _pages[url] = page;
    while (_pages.length > capacity) {
      _pages.remove(_pages.keys.first);
    }
  }

  /// Compact JSON: url -> [w, h] or [w, h, l, t, r, b] (crop
  /// fractions x1000, -1 = analysed with no frame on that side set
  /// only via the 6-element form).
  String encode() => jsonEncode({
    for (final e in _pages.entries)
      e.key: [
        e.value.width,
        e.value.height,
        if (e.value.crop != null) ...[
          (e.value.crop!.left * 1000).round(),
          (e.value.crop!.top * 1000).round(),
          (e.value.crop!.right * 1000).round(),
          (e.value.crop!.bottom * 1000).round(),
        ],
      ],
  });

  static PageDimensionCache decode(String? raw, {int capacity = 600}) {
    final cache = PageDimensionCache(capacity: capacity);
    if (raw == null || raw.isEmpty) return cache;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      for (final e in map.entries) {
        final v = e.value as List;
        if (v.length < 2) continue;
        final w = (v[0] as num).toInt(), h = (v[1] as num).toInt();
        if (w <= 0 || h <= 0) continue;
        cache.learn(
          e.key,
          LearnedPage(
            width: w,
            height: h,
            crop: v.length >= 6
                ? PageCrop(
                    left: (v[2] as num) / 1000,
                    top: (v[3] as num) / 1000,
                    right: (v[4] as num) / 1000,
                    bottom: (v[5] as num) / 1000,
                  )
                : null,
          ),
        );
      }
    } catch (_) {
      // A corrupt cache is just an empty cache: pages re-learn.
      return PageDimensionCache(capacity: capacity);
    }
    return cache;
  }
}

/// Settings remembered per title, overriding the global defaults.
/// Every field is nullable: null means "follow the global default",
/// so a title only pins what the user actually changed while reading
/// it (mode is pinned by auto-detect too, once decided).
class ReaderTitleSettings {
  const ReaderTitleSettings({
    this.vertical,
    this.rtl,
    this.gapVertical,
    this.gapPaged,
    this.tapZonesVertical,
    this.tapZonesPaged,
    this.borderCrop,
    this.sidePadding,
  });

  final bool? vertical;
  final bool? rtl;
  final double? gapVertical;
  final double? gapPaged;
  final String? tapZonesVertical;
  final String? tapZonesPaged;
  final bool? borderCrop;
  final double? sidePadding;

  bool get isEmpty =>
      vertical == null &&
      rtl == null &&
      gapVertical == null &&
      gapPaged == null &&
      tapZonesVertical == null &&
      tapZonesPaged == null &&
      borderCrop == null &&
      sidePadding == null;

  ReaderTitleSettings copyWith({
    bool? vertical,
    bool? rtl,
    double? gapVertical,
    double? gapPaged,
    String? tapZonesVertical,
    String? tapZonesPaged,
    bool? borderCrop,
    double? sidePadding,
  }) => ReaderTitleSettings(
    vertical: vertical ?? this.vertical,
    rtl: rtl ?? this.rtl,
    gapVertical: gapVertical ?? this.gapVertical,
    gapPaged: gapPaged ?? this.gapPaged,
    tapZonesVertical: tapZonesVertical ?? this.tapZonesVertical,
    tapZonesPaged: tapZonesPaged ?? this.tapZonesPaged,
    borderCrop: borderCrop ?? this.borderCrop,
    sidePadding: sidePadding ?? this.sidePadding,
  );

  String encode() => jsonEncode({
    if (vertical != null) 'v': vertical,
    if (rtl != null) 'rtl': rtl,
    if (gapVertical != null) 'gv': gapVertical,
    if (gapPaged != null) 'gp': gapPaged,
    if (tapZonesVertical != null) 'tzv': tapZonesVertical,
    if (tapZonesPaged != null) 'tzp': tapZonesPaged,
    if (borderCrop != null) 'crop': borderCrop,
    if (sidePadding != null) 'pad': sidePadding,
  });

  static ReaderTitleSettings decode(String? raw) {
    if (raw == null || raw.isEmpty) return const ReaderTitleSettings();
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return ReaderTitleSettings(
        vertical: m['v'] as bool?,
        rtl: m['rtl'] as bool?,
        gapVertical: (m['gv'] as num?)?.toDouble(),
        gapPaged: (m['gp'] as num?)?.toDouble(),
        tapZonesVertical: m['tzv'] as String?,
        tapZonesPaged: m['tzp'] as String?,
        borderCrop: m['crop'] as bool?,
        sidePadding: (m['pad'] as num?)?.toDouble(),
      );
    } catch (_) {
      return const ReaderTitleSettings();
    }
  }
}
