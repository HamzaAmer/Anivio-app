// Shared pieces for the Phase 3 real-data screens: network covers with
// an honest placeholder, the loading/empty/error/offline panel in the
// design system, the poster card the rows and grids share, and the
// Arabic labels for AniList's English genre/status vocabulary.
//
// Tokens and surfaces match the reference screens (#141418 panels,
// #26262e borders, radius 22/18/16, Thmanyah Sans, crimson accent). Animation
// is a simple fade only.
import 'package:cached_network_image/cached_network_image.dart';

import 'dart:async';
import 'dart:io' show File;
import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../data/api/api_client.dart' show ApiException;
import '../data/models.dart';
import '../data/history_store.dart' show historyStore;
import '../data/my_list.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_design_system.dart';

Color get rdSurface => anivioTone(0xFF141418);
Color get rdSurfaceBorder => anivioTone(0xFF26262E);
Color get rdPanel2 => anivioTone(0xFF17171C);

/// Whether [e] looks like "no connection" rather than a server answer:
/// a transport failure carries no HTTP status.
bool rdIsOffline(Object e) => e is ApiException && e.status == null;

/// A cover/poster image from wherever the data says: an https URL from
/// AniList/the backend, a bundled asset path, or ''/broken — which
/// renders the placeholder tile instead of a broken-image box.
///
/// Network covers go through CachedNetworkImage (disk + memory cache):
/// the old Image.network re-downloaded every poster on every rebuild
/// and showed the placeholder until the whole file landed, which read
/// as posters hanging. [decodeWidth] is the logical width the image is
/// shown at; decoding is capped near it (x device pixel ratio) so a
/// grid of large covers does not decode full-size bitmaps. A failed
/// load shows the placeholder with a retry tap.
class CoverImage extends StatefulWidget {
  const CoverImage(
    this.source, {
    super.key,
    this.alignment = Alignment.center,
    this.decodeWidth = 400,
    this.fit = BoxFit.cover,
  });
  final String source;
  final Alignment alignment;
  final BoxFit fit;

  /// Logical display width, for the decode cap. Heroes/banners pass a
  /// larger value; small thumbnails a smaller one.
  final double decodeWidth;

  @override
  State<CoverImage> createState() => _CoverImageState();
}

class _CoverImageState extends State<CoverImage> {
  int _retry = 0;
  Timer? _autoRetry;

  @override
  void dispose() {
    _autoRetry?.cancel();
    super.dispose();
  }

  /// A transient failure (CDN hiccup, connection drop) retries itself
  /// twice before settling on the placeholder; the tap retry remains.
  void _scheduleAutoRetry() {
    if (_retry >= 2 || _autoRetry != null) return;
    _autoRetry = Timer(const Duration(seconds: 2), () {
      _autoRetry = null;
      if (mounted) setState(() => _retry++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.source;
    if (source.startsWith('http')) {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final memWidth = (widget.decodeWidth * dpr).round().clamp(80, 1200);
      return CachedNetworkImage(
        // The retry counter in the key forces a fresh load attempt.
        key: ValueKey('$source#$_retry'),
        imageUrl: source,
        fit: widget.fit,
        alignment: widget.alignment,
        filterQuality: FilterQuality.medium,
        memCacheWidth: memWidth,
        fadeInDuration: const Duration(milliseconds: 280),
        useOldImageOnUrlChange: true,
        placeholder: (_, _) => const ColoredBox(color: Color(0xFF101013)),
        errorWidget: (_, _, _) {
          _scheduleAutoRetry();
          // No tap target of its own: a failed cover inside a card
          // must not steal the card's tap. Auto-retry still runs.
          return const IgnorePointer(child: _CoverFallback(retry: true));
        },
      );
    }
    if (source.startsWith('assets/')) {
      return Image.asset(
        source,
        fit: widget.fit,
        alignment: widget.alignment,
        cacheWidth: (widget.decodeWidth * 2).round(),
        errorBuilder: (_, _, _) => const _CoverFallback(),
      );
    }
    return const _CoverFallback();
  }
}

/// The one poster frame every grid/row shares: a true 2:3 aspect
/// with the artwork cover-filled edge to edge, centred. Source
/// covers are not 2:3 (AniList `large` is ~230x325, wider than the
/// frame), so `BoxFit.contain` left bands above/below the artwork —
/// white bands in light mode, where the panel behind it turns
/// white (Hamza, 2026-12-20). Cover-crop centred is the rule: the
/// frame is always full, and the small excess is trimmed evenly
/// from the sides instead of the artwork shrinking inside a band.
/// [overlay] (the rating pill) sits over the artwork.
class PosterImage extends StatelessWidget {
  const PosterImage(
    this.source, {
    super.key,
    this.decodeWidth = 160,
    this.radius = AnivioRadius.row,
    this.borderColor,
    this.overlay,
  });
  final String source;
  final double decodeWidth;
  final double radius;
  final Color? borderColor;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: borderColor == null ? null : Border.all(color: borderColor!),
        ),
        child: ClipRRect(
          // One pixel inside the border's radius so the artwork
          // never pokes past the border at the corners.
          borderRadius: BorderRadius.circular(
            borderColor == null ? radius : radius - 1,
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CoverImage(source, decodeWidth: decodeWidth),
              ?overlay,
            ],
          ),
        ),
      ),
    );
  }
}

/// Hero/backdrop artwork shown whole, never zoom-cropped onto one
/// character (user 2026-12-15: «خلفية الانمي دير صورة كاملة مش مكبرة
/// علي شي واحد»). The full artwork (wide banner when there is one,
/// else the portrait poster) sits contained in the frame over a
/// blurred, dimmed cover-fill of the same art, so the composition
/// and every face stay visible and the frame still reads full.
class HeroArtwork extends StatelessWidget {
  const HeroArtwork({
    super.key,
    this.banner,
    required this.cover,
    this.fill = false,
  });
  final String? banner;
  final String cover;

  /// Details hero: banner cover-fills the whole frame (contain left
  /// a blurred empty middle under a top strip — IPA #41). Home hero
  /// keeps the whole composition contained.
  final bool fill;

  @override
  Widget build(BuildContext context) {
    final art = (banner != null && banner!.isNotEmpty) ? banner! : cover;
    if (fill) {
      // Cover-fill already paints the whole frame: a blurred copy
      // of the same art underneath is pure cost, never visible.
      return CoverImage(art, fit: BoxFit.cover, decodeWidth: 800);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        // Backdrop: same art cover-filled, blurred and dimmed.
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: CoverImage(art, decodeWidth: 400),
        ),
        const ColoredBox(color: Color(0x66050505)),
        CoverImage(
          art,
          fit: fill ? BoxFit.cover : BoxFit.contain,
          alignment: fill ? Alignment.center : Alignment.topCenter,
          decodeWidth: 800,
        ),
      ],
    );
  }
}

class _CoverFallback extends StatelessWidget {
  const _CoverFallback({this.retry = false});
  final bool retry;
  @override
  Widget build(BuildContext context) => ColoredBox(
    color: rdPanel2,
    child: Center(
      child: AnivioIcon(
        retry ? 'rotate-cw' : 'image',
        size: 22,
        color: AnivioColour.faint,
      ),
    ),
  );
}

/// The avatar the user chose: custom URL, preset face, or the first
/// preset when nothing was ever chosen.
class AvatarImage extends StatelessWidget {
  const AvatarImage({super.key, this.index, this.url, this.revision = 0});
  final int? index;
  final String? url;
  final int revision;

  static String presetAsset(int i) =>
      'assets/avatar/a${i.clamp(0, 23).toString().padLeft(2, '0')}.webp';

  Widget _preset() => Image.asset(
    presetAsset(index ?? 0),
    fit: BoxFit.cover,
    // A broken preset asset must never throw into the tree.
    errorBuilder: (_, _, _) => Container(
      color: anivioTone(0xFF2A1218),
      child: Center(
        child: AnivioIcon('user', size: 20, color: AnivioColour.accent2),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    // Local cropped avatar (gallery / cropped link) kept on this
    // device until its bucket upload succeeds.
    if (url != null && url!.startsWith('file:')) {
      return Image.file(
        File(url!.substring(5)),
        key: ValueKey('$url#$revision'),
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _preset(),
      );
    }
    // Custom avatar URLs are https-only (a legacy http value
    // falls back to the preset instead of loading cleartext).
    if (url != null && url!.startsWith('https://')) {
      return CachedNetworkImage(
        imageUrl: url!,
        cacheKey: '$url#avatar$revision',
        fit: BoxFit.cover,
        memCacheWidth: 192,
        fadeInDuration: const Duration(milliseconds: 280),
        useOldImageOnUrlChange: true,
        placeholder: (_, _) => _preset(),
        errorWidget: (_, _, _) => _preset(),
      );
    }
    return _preset();
  }
}

// Loading states are the sakura flower everywhere (SakuraLoading in
// design/sakura_loading.dart); there is no skeleton block any more.

/// The honest state panel: empty, error (with retry), offline (with
/// retry) or a plain note. Same panel/border/radius as the screens.
class StatePanel extends StatelessWidget {
  const StatePanel({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.actionLabel,
    this.onAction,
  });
  final String icon;
  final String title;
  final String? body;
  final String? actionLabel;
  final VoidCallback? onAction;

  factory StatePanel.error({VoidCallback? onRetry, bool offline = false}) =>
      StatePanel(
        icon: offline ? 'wifi-off' : 'triangle-alert',
        title: offline ? 'ما فيش اتصال بالإنترنت' : 'ما قدرنا نجيب البيانات',
        body: offline
            ? 'تأكد من اتصالك وحاول مرة ثانية.'
            : 'صار خطأ من المصدر، حاول مرة ثانية بعد شوية.',
        actionLabel: onRetry == null ? null : 'حاول مرة ثانية',
        onAction: onRetry,
      );

  @override
  Widget build(BuildContext context) {
    // No-cards: state sits directly on the background, bare icon.
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 26),
      child: Column(
        children: [
          AnivioIcon(icon, size: 34, color: AnivioColour.accent2),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s16,
              fontWeight: FontWeight.w900,
              color: AnivioColour.ink,
            ),
          ),
          if (body != null) ...[
            const SizedBox(height: 6),
            Text(
              body!,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s13_5,
                height: 1.8,
                fontWeight: FontWeight.w500,
                color: AnivioColour.muted,
              ),
            ),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            AnivioPressable(
              onTap: onAction,
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 22),
                decoration: BoxDecoration(
                  color: AnivioColour.accent,
                  borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                ),
                child: Center(
                  widthFactor: 1,
                  child: Text(
                    actionLabel!,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s14_5,
                      fontWeight: FontWeight.w900,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// One poster in a row/grid: 2:3 cover, rating pill when the source
/// states a score, English title, and a genre · year line.
class PosterCard extends StatelessWidget {
  const PosterCard({
    super.key,
    required this.media,
    this.onTap,
    this.width,
    this.onLongPress,
  });
  final Media media;
  final VoidCallback? onTap;
  final double? width;

  /// Long-press action. Null uses the shared list-status sheet (the
  /// same statuses the details sheet offers) when the work has an id.
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final card = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        PosterImage(
          media.cover,
          decodeWidth: width ?? 160,
          borderColor: anivioTone(0x24FFFFFF),
          overlay: media.meta.isEmpty
              ? null
              : PositionedDirectional(
                  top: 8,
                  start: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: anivioTone(0xD1000000),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const AnivioIcon(
                          'star',
                          size: 11,
                          color: AnivioColour.gold,
                          filled: true,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          media.meta,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontFamily: AnivioType.latinFace,
                            fontSize: AnivioType.s11_5,
                            fontWeight: FontWeight.w800,
                            color: anivioTone(0xFFFFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
          child: Text(
            media.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.right,
            style: TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: AnivioType.s14,
              fontWeight: FontWeight.w800,
              height: 1.15,
              color: AnivioColour.ink,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 2, right: 2),
          child: Text(
            posterLine(media),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s12,
              height: 1.1,
              color: AnivioColour.faint,
            ),
          ),
        ),
      ],
    );
    final sized = width == null ? card : SizedBox(width: width, child: card);
    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress:
            onLongPress ??
            (media.id == null
                ? null
                : () => showPosterStatusSheet(context, media)),
        child: AnivioPressable(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: sized,
        ),
      ),
    );
  }
}

/// "أكشن · 2024" — first genre in Arabic plus the year, each only when
/// the source states it.
String posterLine(Media m) {
  final parts = <String>[
    if (m.genres.isNotEmpty) genreAr(m.genres.first),
    if (m.year != null) '${m.year}',
  ];
  return parts.join(' · ');
}

/// The full AniList genre list (18) with Arabic labels — one set
/// used by Season, Search, Home and first-run (device bug 27:
/// «التصنيفات شوي مش كل انواع التصنيفات قاعدة»).
const List<(String, String)> anivioGenres = [
  ('أكشن', 'Action'),
  ('مغامرات', 'Adventure'),
  ('كوميديا', 'Comedy'),
  ('دراما', 'Drama'),
  ('إيتشي', 'Ecchi'),
  ('خيال', 'Fantasy'),
  ('رعب', 'Horror'),
  ('فتيات ساحرات', 'Mahou Shoujo'),
  ('ميكا', 'Mecha'),
  ('موسيقى', 'Music'),
  ('غموض', 'Mystery'),
  ('نفسي', 'Psychological'),
  ('رومانسي', 'Romance'),
  ('خيال علمي', 'Sci-Fi'),
  ('شريحة من الحياة', 'Slice of Life'),
  ('رياضة', 'Sports'),
  ('خارق للطبيعة', 'Supernatural'),
  ('إثارة', 'Thriller'),
];

/// AniList genre name → Arabic label (the season/discover chip set).
String genreAr(String genre) => switch (genre) {
  'Action' => 'أكشن',
  'Adventure' => 'مغامرات',
  'Comedy' => 'كوميديا',
  'Drama' => 'دراما',
  'Fantasy' => 'خيال',
  'Horror' => 'رعب',
  'Mystery' => 'غموض',
  'Romance' => 'رومانسي',
  'Sci-Fi' => 'خيال علمي',
  'Slice of Life' => 'شريحة من الحياة',
  'Sports' => 'رياضة',
  'Supernatural' => 'خارق للطبيعة',
  'Thriller' => 'إثارة',
  'Psychological' => 'نفسي',
  'Mecha' => 'ميكا',
  'Music' => 'موسيقى',
  'Ecchi' => 'إيتشي',
  'Mahou Shoujo' => 'فتيات ساحرات',
  _ => genre,
};

/// AniList genre name for an Arabic chip label, or null for الكل.
String? genreApi(String arabic) => switch (arabic) {
  'أكشن' => 'Action',
  'مغامرات' => 'Adventure',
  'كوميديا' => 'Comedy',
  'دراما' => 'Drama',
  'خيال' => 'Fantasy',
  'رعب' => 'Horror',
  'غموض' => 'Mystery',
  'رومانسي' => 'Romance',
  'خيال علمي' => 'Sci-Fi',
  'شريحة من الحياة' => 'Slice of Life',
  'رياضة' => 'Sports',
  'خارق للطبيعة' => 'Supernatural',
  'إثارة' => 'Thriller',
  'إيتشي' => 'Ecchi',
  'فتيات ساحرات' => 'Mahou Shoujo',
  'ميكا' => 'Mecha',
  'موسيقى' => 'Music',
  'نفسي' => 'Psychological',
  _ => null,
};

/// "قبل 20 دقيقة" / "قبل ساعة" / "أمس" / a date, for post and
/// notification times.
String relativeTimeAr(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final diff = n.difference(at);
  if (diff.inMinutes < 1) return 'الآن';
  if (diff.inMinutes < 60) return 'قبل ${diff.inMinutes} دقيقة';
  if (diff.inHours < 24) {
    return diff.inHours == 1 ? 'قبل ساعة' : 'قبل ${diff.inHours} ساعات';
  }
  final today = DateTime(n.year, n.month, n.day);
  final day = DateTime(at.year, at.month, at.day);
  if (today.difference(day).inDays == 1) return 'أمس';
  if (diff.inDays < 7) return 'قبل ${diff.inDays} أيام';
  return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')}';
}

/// 267988 → "267,988".
String thousands(int n) {
  final s = n.abs().toString();
  final out = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) out.write(',');
    out.write(s[i]);
  }
  return out.toString();
}

/// Library status → Arabic pill label.
String statusAr(String status, {required bool manga}) => switch (status) {
  'watching' => 'أشاهد الآن',
  'reading' => 'أقرأ الآن',
  'completed' => 'مكتمل',
  'planned' => manga ? 'أقرأها لاحقاً' : 'أشاهدها لاحقاً',
  'onhold' => 'موقوف مؤقتًا',
  'dropped' => 'تركته',
  _ => status,
};

/// The list-status sheet a long-pressed poster opens: the same
/// statuses (and removal) as the details screen's status sheet, over
/// the same myList store. Existing entry facts (genres, totals) are
/// kept; only the status changes.
Future<void> showPosterStatusSheet(BuildContext context, Media media) {
  final id = media.id;
  if (id == null) return Future.value();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'إغلاق',
    barrierColor: anivioTone(0x99000000),
    transitionDuration: const Duration(milliseconds: 180),
    transitionBuilder: (_, animation, _, child) => AnivioTransitionNativeGate(
      animation: animation,
      child: FadeTransition(opacity: animation, child: child),
    ),
    pageBuilder: (sheetContext, _, _) {
      final current = myList.of(id)?.status;
      // A dialog route on the shell Navigator still renders under the
      // capsule and Mia; the gate hides that chrome while it is open.
      // The transparent Material is load-bearing: a dialog route has no
      // Material ancestor, so text fell back to the framework default
      // style — the yellow underline under every label in this sheet.
      return Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle.merge(
          style: const TextStyle(decoration: TextDecoration.none),
          child: AnivioSheetChromeGate(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Padding(
                // Dialog-route sheet, outside AnivioSheetLayer: lift
                // it above the keyboard the same way the layer does.
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
                ),
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: AnivioSheetDrag(
                    onDismiss: () => Navigator.of(sheetContext).pop(),
                    child: AnivioSheetKeyboardReveal(
                      child: Container(
                        margin: EdgeInsets.fromLTRB(
                          14,
                          0,
                          14,
                          14 + MediaQuery.paddingOf(sheetContext).bottom,
                        ),
                        constraints: BoxConstraints(
                          maxHeight:
                              (MediaQuery.sizeOf(sheetContext).height -
                                      MediaQuery.viewInsetsOf(sheetContext)
                                          .bottom -
                                      (MediaQuery.viewInsetsOf(sheetContext)
                                                  .bottom >
                                              0
                                          ? MediaQuery.viewPaddingOf(
                                                  sheetContext,
                                                ).top +
                                                12
                                          : 0))
                                  .clamp(0.0, 640.0),
                        ),
                        padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                        decoration: BoxDecoration(
                          color: anivioSheetFill(rdSurface),
                          borderRadius: BorderRadius.circular(
                            AnivioRadius.sheet,
                          ),
                          border: Border.all(color: rdSurfaceBorder),
                        ),
                        child: SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                media.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textDirection: TextDirection.ltr,
                                textAlign: TextAlign.right,
                                style: TextStyle(
                                  fontFamily: AnivioType.latinFace,
                                  fontSize: AnivioType.s16,
                                  fontWeight: FontWeight.w800,
                                  color: AnivioColour.ink,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'حالة العمل في مكتبتك',
                                style: TextStyle(
                                  fontFamily: AnivioType.arabicFace,
                                  fontSize: AnivioType.s13,
                                  fontWeight: FontWeight.w700,
                                  color: AnivioColour.muted,
                                ),
                              ),
                              const SizedBox(height: 14),
                              for (final status in MyList.statusesFor(
                                manga: media.manga,
                              )) ...[
                                AnivioPressable(
                                  onTap: () async {
                                    final existing = myList.of(id);
                                    await myList.set(
                                      ListEntry(
                                        id: id,
                                        manga: media.manga,
                                        manhwa: media.medium == 'manhwa',
                                        title: existing?.title ?? media.name,
                                        cover:
                                            existing?.cover.isNotEmpty == true
                                            ? existing!.cover
                                            : media.cover,
                                        status: status,
                                        genres:
                                            existing?.genres.isNotEmpty == true
                                            ? existing!.genres
                                            : media.genres,
                                        totalUnits:
                                            existing?.totalUnits ??
                                            (media.manga
                                                ? media.chapters
                                                : media.episodes),
                                      ),
                                    );
                                    if (sheetContext.mounted) {
                                      Navigator.of(sheetContext).pop();
                                    }
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: Container(
                                    constraints: const BoxConstraints(
                                      minHeight: 52,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                    ),
                                    decoration: BoxDecoration(
                                      color: current == status
                                          ? anivioTone(0x24E11D48)
                                          : rdPanel2,
                                      borderRadius: BorderRadius.circular(
                                        AnivioRadius.button,
                                      ),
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
                                            statusAr(
                                              status,
                                              manga: media.manga,
                                            ),
                                            style: TextStyle(
                                              fontFamily: AnivioType.arabicFace,
                                              fontSize: AnivioType.s15,
                                              fontWeight: FontWeight.w900,
                                              color: AnivioColour.ink,
                                            ),
                                          ),
                                        ),
                                        if (current == status)
                                          AnivioIcon(
                                            'check',
                                            size: 19,
                                            color: AnivioColour.accent2,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 9),
                              ],
                              if (current != null)
                                AnivioPressable(
                                  onTap: () async {
                                    await myList.remove(id);
                                    if (sheetContext.mounted) {
                                      Navigator.of(sheetContext).pop();
                                    }
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: Container(
                                    constraints: const BoxConstraints(
                                      minHeight: 52,
                                    ),
                                    decoration: BoxDecoration(
                                      color: rdPanel2,
                                      borderRadius: BorderRadius.circular(
                                        AnivioRadius.button,
                                      ),
                                      border: Border.all(
                                        color: rdSurfaceBorder,
                                      ),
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
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// The one current-account avatar, everywhere: More, account settings,
/// profile, community and comments all read this single source, and a
/// change rebuilds every visible copy immediately (no stale cache).
class CurrentAvatar extends StatelessWidget {
  const CurrentAvatar({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: historyStore,
    builder: (_, _) => AvatarImage(
      index: historyStore.avatarIndex,
      url: historyStore.avatarUrl,
      revision: historyStore.avatarRevision,
    ),
  );
}
