// Discover, rebuilt from the design reference.
//
// Reference: docs/anivio-full-redesign-preview.html, <section data-screen="discover">
// (rendered target: out/renders/402x874/discover.png).
// Tokens: app/lib/design/anivio_tokens.dart. Every colour, radius, size and
// weight below comes from it, except values the reference states in CSS and the
// extractor does not carry, each marked "from the reference CSS".
//
// Scope: the discover section only. The floating bottom navigation and the AI
// FAB are siblings of the sections in the reference, so they are shell chrome
// and are not built here; the section's own bottom padding (108) is kept.
//
// Data: real AniList browsing/search through [BrowseSource]. With no genre
// chosen, the grid is personalised by the library's most common genre when
// one is known and otherwise honestly labelled most popular.
//
// Icons: the reference draws Lucide icons injected at runtime. The app's own
// icon set (assets/hero) is used instead, which is the app's existing
// convention; it is not the reference's Lucide path data. The rating star is
// drawn, because Thmanyah Sans has no U+2605 and the reference's own star is a filled
// Lucide icon rather than a glyph.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField;

import '../data/app_state.dart' show anilistSource;
import '../data/models.dart';
import '../data/my_list.dart';
import '../data/sources/anilist_source.dart' show BrowseSource;
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_material.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_design_system.dart';
import 'nav_args.dart';
import 'real_data_widgets.dart';

class ReferenceDiscoverScreen extends StatefulWidget {
  const ReferenceDiscoverScreen({
    super.key,
    this.onOpenAi,
    this.onOpenSearch,
    this.onOpenDetails,
    this.source,
  });

  /// Catalog browsing/search. Null uses the shared AniList source;
  /// tests inject a fake.
  final BrowseSource? source;

  /// The header's AI mini button opens the AI assistant.
  final VoidCallback? onOpenAi;

  /// The header's search button opens the full search screen. (The
  /// searchbar below filters this screen's own list, as the reference
  /// does; the standalone search screen needs its own entry.)
  final VoidCallback? onOpenSearch;

  /// Poster tap opens that work's details.
  final OpenDetails? onOpenDetails;

  @override
  State<ReferenceDiscoverScreen> createState() =>
      _ReferenceDiscoverScreenState();
}

class _ReferenceDiscoverScreenState extends State<ReferenceDiscoverScreen> {
  static const _chips = [
    'الكل',
    'أكشن',
    'خيال',
    'دراما',
    'كوميديا',
    'رعب',
    'رومانسي',
  ];

  final TextEditingController _query = TextEditingController();
  int _chip = 0;
  Timer? _debounce;
  int _gen = 0;

  BrowseSource get _source => widget.source ?? anilistSource;

  /// Null while loading; [_failed] is the error/offline state.
  List<Media>? _works;
  bool _failed = false;
  bool _offline = false;

  /// The genre the default view is personalised by (most common genre
  /// in the library), or null when the library says nothing yet — then
  /// the default is simply most popular and the heading says so.
  String? get _tasteGenre {
    final counts = <String, int>{};
    for (final e in myList.entries) {
      for (final g in e.genres) {
        counts[g] = (counts[g] ?? 0) + 1;
      }
    }
    if (counts.isEmpty) return null;
    return counts.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _query.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    setState(() {
      _works = null;
      _failed = false;
    });
    final q = _query.text.trim();
    final genre = _chip == 0 ? null : genreApi(_chips[_chip]);
    try {
      final List<Media> items;
      if (q.isNotEmpty) {
        final found = await _source.search(q);
        items = [
          for (final m in found)
            if (genre == null || m.genres.contains(genre)) m,
        ];
      } else if (genre != null) {
        items = await _source.browse(genre: genre, per: 24);
      } else if (_tasteGenre != null) {
        items = await _source.browse(genre: _tasteGenre, per: 24);
      } else {
        items = await _source.browse(sort: 'POPULARITY_DESC', per: 24);
      }
      if (!mounted || gen != _gen) return;
      setState(() => _works = items);
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _failed = true;
        _offline = rdIsOffline(e);
      });
    }
  }

  /// The reference's title rule: search results win over the genre heading.
  String get _title {
    final q = _query.text.trim();
    if (q.isNotEmpty) return 'نتائج البحث';
    if (_chip != 0) return 'تصنيف: ${_chips[_chip]}';
    return _tasteGenre == null ? 'الأكثر شعبية' : 'اقتراحات ليك';
  }

  @override
  Widget build(BuildContext context) {
    final works = _works;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: SafeArea(
          bottom: false,
          child: SingleChildScrollView(
            // .screen: padding 10px 18px 108px
            padding: const EdgeInsets.only(
              top: 10,
              left: 18,
              right: 18,
              bottom: 108,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _appHead(),
                _searchbar(),
                _chipsRow(),
                _sectionHead(_title),
                if (_failed)
                  StatePanel.error(onRetry: _load, offline: _offline)
                else if (works == null)
                  _gridSkeleton()
                else if (works.isEmpty)
                  _noResults()
                else
                  _posterGrid(works),
                _contManga(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _gridSkeleton() {
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 13.0;
        final w = (box.maxWidth - gap * 2) / 3;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < 6; i++)
              SizedBox(
                width: w,
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AspectRatio(
                      aspectRatio: 2 / 2.9,
                      child: SkeletonBox(height: 160, radius: 18),
                    ),
                    SizedBox(height: 9),
                    SkeletonBox(height: 12),
                    SizedBox(height: 6),
                    SkeletonBox(height: 10, width: 50),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  /// .app-head: the later rules win - glass-soft, radius 22, padding 10/12,
  /// margin 8 0 16; name 18 w900, hi 13 muted; .ai-mini-btn 48 circle on the
  /// crimson glass with a 23px white sparkles icon.
  Widget _appHead() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: AnivioSurface(
        spec: AnivioMaterial.panel,
        radius: BorderRadius.circular(AnivioRadius.card),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'اكتشف',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s18,
                      fontWeight: FontWeight.w900,
                      height: 1.35,
                      color: AnivioColour.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'ابحث وصفِّ حسب ذوقك',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            // .ai-mini-btn: crimson glass at the panel's saturate/brightness,
            // with the reference's deep inset glow at the bottom.
            AnivioPressable(
              onTap: widget.onOpenAi,
              child: AnivioSurface(
                spec: AnivioMaterial.aiMini,
                radius: const BorderRadius.all(Radius.circular(24)),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Center(
                    child: AnivioIcon(
                      'sparkles',
                      size: 23,
                      color: anivioTone(0xFFFFFFFF),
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

  /// .searchbar: glass-soft, radius 999, padding-inline 19, min-height 52,
  /// gap 10, colour muted; input 15 ink, placeholder faint, LTR-free but the
  /// field is right-aligned by the RTL direction.
  Widget _searchbar() {
    return AnivioSurface(
      spec: AnivioMaterial.panel,
      radius: const BorderRadius.all(Radius.circular(999)),
      padding: const EdgeInsets.symmetric(horizontal: 19),
      child: Row(
        children: [
          AnivioIcon('search', size: 20, color: AnivioColour.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 50),
              alignment: Alignment.centerRight,
              child: TextField(
                controller: _query,
                textDirection: TextDirection.rtl,
                textAlign: TextAlign.right,
                cursorColor: AnivioColour.accent2,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s15,
                  color: AnivioColour.ink,
                ),
                decoration: InputDecoration(
                  isDense: true,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: 'ابحث باسم العمل بالإنجليزي…',
                  hintStyle: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s15,
                    color: AnivioColour.faint,
                  ),
                ),
                onChanged: (_) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 450), _load);
                  setState(() {});
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .chips: wrap, gap 8, margin 16 0. .chip is glass-soft by the later rule;
  /// .chip.on is accent with an accent border and white text.
  Widget _chipsRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (var i = 0; i < _chips.length; i++)
            AnivioPressable(
              onTap: () {
                setState(() => _chip = i);
                _load();
              },
              child: AnivioSurface(
                spec: i == _chip ? AnivioMaterial.chipOn : AnivioMaterial.panel,
                radius: const BorderRadius.all(Radius.circular(999)),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SizedBox(
                  height: 38,
                  child: Center(
                    widthFactor: 1,
                    child: Text(
                      _chips[i],
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s13_5,
                        fontWeight: FontWeight.w800,
                        color: i == _chip
                            ? anivioTone(0xFFFFFFFF)
                            : anivioTone(0xFFD9D4DC),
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

  /// .sec-head: margin 24 0 14; h3 19 w900. Discover's head has no icon and no
  /// trailing control.
  Widget _sectionHead(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 14),
      child: Text(
        title,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: AnivioType.s19,
          fontWeight: FontWeight.w900,
          color: AnivioColour.ink,
        ),
      ),
    );
  }

  /// .poster-grid: three columns, gap 13.
  Widget _posterGrid(List<Media> works) {
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 13.0;
        final w = (box.maxWidth - gap * 2) / 3;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final work in works) SizedBox(width: w, child: _poster(work)),
          ],
        );
      },
    );
  }

  /// .poster: .ph radius 17, aspect 2/2.9, line border, cover image, and a
  /// .rate pill at top 8 inset-inline-start 8; h4 14 w800, p faint 12.
  Widget _poster(Media work) {
    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: work.id == null
            ? null
            : () => showPosterStatusSheet(context, work),
        child: AnivioPressable(
      onTap: widget.onOpenDetails == null
          ? null
          : () => widget.onOpenDetails!(DetailsArgs.fromMedia(work)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          AspectRatio(
            aspectRatio: 2 / 2.9,
            // .poster .ph: radius 18, a rgba(255,255,255,.24) border, the two inner
            // strokes and a 0 20 46 shadow over the cover.
            child: AnivioSurface(
              spec: AnivioMaterial.frame,
              radius: BorderRadius.circular(AnivioRadius.row),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CoverImage(work.cover, decodeWidth: 140),
                  if (work.meta.isNotEmpty)
                    Positioned(
                      top: 8,
                      right: 8,
                      // .rate: the reference's 122deg wash, blur 10, saturate 1.6,
                      // brightness 1.08, padding 3/8, 11.5 w800, an 11px gold star.
                      child: AnivioSurface(
                        spec: AnivioMaterial.rate,
                        radius: const BorderRadius.all(Radius.circular(999)),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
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
                              work.meta,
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
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 9, left: 2, right: 2),
            child: Text(
              work.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: AnivioType.s14,
                fontWeight: FontWeight.w800,
                height: 1.35,
                color: AnivioColour.ink,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, right: 2),
            child: Text(
              posterLine(work),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s12,
                color: AnivioColour.faint,
              ),
            ),
          ),
        ],
        ),
        ),
      ),
    );
  }

  /// #noResults: .hint, faint 13, centred, padding 34 0, shown only when the
  /// reference's filter returns nothing.
  Widget _noResults() {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: 34),
      child: Text(
        'ما لقينا شيء بهذا الاسم — جرّب كلمة ثانية',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: AnivioType.s13,
          color: AnivioColour.faint,
        ),
      ),
    );
  }

  /// .cont-manga: 135deg crimson wash, rgba(225,29,72,.45) border, radius 22
  /// (the later --r-card rule), padding 17, margin-top 18; h4 16 w900, p
  /// #e6cdd4 13.5/1.75, then the primary button at its natural width.
  Widget _contManga() {
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      // .cont-manga: the crimson wash layered over the panel material, with its
      // own rgba(251,113,133,.38) border.
      child: AnivioSurface(
        spec: AnivioMaterial.contManga,
        radius: BorderRadius.circular(AnivioRadius.card),
        padding: const EdgeInsets.all(17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'مش عارف شن تشاهد؟',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s16,
                fontWeight: FontWeight.w900,
                color: AnivioColour.ink,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              'قول للمساعد الذكي مزاجك الليلة، وهو يقترح عليك عمل يناسبك من مكتبتك وذوقك.',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s13_5,
                height: 1.75,
                color: anivioTone(0xFFE6CDD4),
              ),
            ),
            const SizedBox(height: 13),
            // .btn.primary with flex:none: accent, radius 15, padding 13/20,
            // min-height 50, 15 w900.
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AnivioPressable(
                onTap: widget.onOpenAi,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 50),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 13,
                  ),
                  decoration: BoxDecoration(
                    color: AnivioColour.accent,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: Text(
                    'اسأل المساعد',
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
          ],
        ),
      ),
    );
  }
}
