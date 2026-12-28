import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, MaterialType, Theme, showGeneralDialog;

import '../data/app_state.dart';
import '../data/continuation.dart';
import '../data/history_store.dart' show historyStore;
import '../design/anivio_design_system.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../l10n/strings.dart';
import '../theme/app_theme.dart';
import 'nav_args.dart';

/// Anime ⇄ manga/manhwa continuation, exactly as Hamza approved the
/// preview (2026-12-28): one clear button — «أكمل من المانغا» /
/// «أكمل من المانهوا» after a finished season, «شاهد من هنا» at a
/// verified chapter breakpoint — a confirmation sheet showing the
/// real mapping pair and the mark-previous toggle, then straight
/// into the reader / player. When the mapping is not certain the
/// whole section is hidden: no estimate, no picker, nothing faked.
/// Placements: details page, player when the last episode ends,
/// reader at the end of a chapter.
class ContinueMangaCard extends StatelessWidget {
  const ContinueMangaCard({
    super.key,
    required this.anime,
    this.onAfterOpen,
    this.onDismiss,
    this.onOpenReader,
    this.onOpenDetails,
    this.service,
    this.chaptersLoader,
    this.forceDark = false,
  });
  final Media anime;
  final VoidCallback? onAfterOpen;
  final VoidCallback? onDismiss;
  final OpenReader? onOpenReader;
  final OpenDetails? onOpenDetails;
  final ContinuationService? service;
  final Future<List<Chapter>> Function(String title)? chaptersLoader;

  /// Player/reader sit on an always-dark stage in both themes.
  final bool forceDark;

  @override
  Widget build(BuildContext context) => _ContinuationSection(
    load: () => (service ?? continuationService).offerFor(anime),
    cover: anime.cover,
    animeId: anime.id,
    onAfterOpen: onAfterOpen,
    onDismiss: onDismiss,
    onOpenReader: onOpenReader,
    chaptersLoader: chaptersLoader,
    service: service,
    forceDark: forceDark,
  );
}

/// Reverse direction: manga/manhwa → anime («شاهد من هنا»), shown
/// only when [lastReadChapter] is a verified breakpoint.
class ContinueAnimeCard extends StatelessWidget {
  const ContinueAnimeCard({
    super.key,
    required this.manga,
    required this.lastReadChapter,
    this.onAfterOpen,
    this.onDismiss,
    this.onOpenPlayer,
    this.service,
    this.forceDark = false,
  });
  final Media manga;
  final num lastReadChapter;
  final VoidCallback? onAfterOpen;
  final VoidCallback? onDismiss;
  final OpenPlayer? onOpenPlayer;
  final ContinuationService? service;
  final bool forceDark;

  @override
  Widget build(BuildContext context) => _ContinuationSection(
    load: () => (service ?? continuationService).offerForManga(
      manga,
      lastReadChapter: lastReadChapter,
    ),
    cover: manga.cover,
    onAfterOpen: onAfterOpen,
    onDismiss: onDismiss,
    onOpenPlayer: onOpenPlayer,
    service: service,
    forceDark: forceDark,
  );
}

class _ContinuationSection extends StatefulWidget {
  const _ContinuationSection({
    required this.load,
    required this.cover,
    this.animeId,
    this.onAfterOpen,
    this.onDismiss,
    this.onOpenReader,
    this.onOpenPlayer,
    this.chaptersLoader,
    this.service,
    this.forceDark = false,
  });
  final Future<ContinuationOffer?> Function() load;
  final String cover;
  final int? animeId;
  final VoidCallback? onAfterOpen;
  final VoidCallback? onDismiss;
  final OpenReader? onOpenReader;
  final OpenPlayer? onOpenPlayer;
  final Future<List<Chapter>> Function(String title)? chaptersLoader;
  final ContinuationService? service;
  final bool forceDark;
  @override
  State<_ContinuationSection> createState() => _ContinuationSectionState();
}

class _ContinuationSectionState extends State<_ContinuationSection> {
  ContinuationOffer? _offer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final offer = await widget.load();
      // Uncertain mapping never reaches the UI, even if a service
      // seam hands one back: verified only, exactly as previewed.
      if (mounted &&
          offer != null &&
          offer.confidence == ContinuationConfidence.verified) {
        setState(() => _offer = offer);
      }
    } catch (_) {
      // Lookup failed: hidden, never a faked offer.
    }
  }

  bool get _toManga => _offer!.direction == ContinuationDirection.animeToManga;

  String _buttonLabel(Strings s) {
    if (!_toManga) return s.t('contWatchFromHere');
    return switch (_offer!.source.kind) {
      SourceKind.manhwa => s.t('contTitleManhwa'),
      SourceKind.lightNovel => s.t('contTitleNovel'),
      SourceKind.manga => s.t('contTitle'),
    };
  }

  String _mappingLine(Strings s) {
    final o = _offer!;
    if (_toManga) {
      final ep = o.fromEpisode;
      final ch = o.startChapter;
      if (ep != null && ch != null) {
        return '${s.t('contEpisode')} $ep ← ${s.t('contChapter')} $ch';
      }
      return '${s.t('contStart')} $ch';
    }
    return '${s.t('contChapter')} ${_num(o.fromChapter)} ← '
        '${s.t('contEpisode')} ${o.toEpisode}';
  }

  static String _num(num? n) =>
      n == null ? '' : (n == n.truncate() ? '${n.toInt()}' : '$n');

  Future<void> _confirmSheet() async {
    final s = Strings.of(context);
    final offer = _offer!;
    var markPrevious = false;
    var busy = false;
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierLabel: s.t('contCancel'),
      barrierColor: const Color(0x00000000),
      transitionDuration: Duration.zero,
      transitionBuilder: (_, _, _, child) => child,
      pageBuilder: (sheetContext, _, _) => Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle.merge(
          style: const TextStyle(decoration: TextDecoration.none),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: AnivioSheetLayer(
              onDismiss: () => Navigator.of(sheetContext).pop(),
              scrimColor: anivioTone(0x99000000),
              child: Builder(
                builder: (sheetInner) => PopScope(
                  canPop: false,
                  onPopInvokedWithResult: (didPop, _) {
                    if (!didPop) anivioCloseSheet(sheetInner);
                  },
                  child: Container(
                    margin: EdgeInsets.fromLTRB(
                      14,
                      0,
                      14,
                      14 + MediaQuery.paddingOf(sheetContext).bottom,
                    ),
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
                    decoration: BoxDecoration(
                      color: anivioSheetFill(anivioTone(0xFF141418)),
                      borderRadius: BorderRadius.circular(AnivioRadius.sheet),
                      border: Border.all(color: anivioTone(0xFF26262E)),
                    ),
                    child: StatefulBuilder(
                      builder: (context, setSheet) => Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            _buttonLabel(s),
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: AnivioColour.ink,
                            ),
                          ),
                          const SizedBox(height: 14),
                          // The real mapping pair, exactly as previewed.
                          Wrap(
                            alignment: WrapAlignment.center,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _pairPill(
                                _toManga
                                    ? '${s.t('contEpisode')} ${offer.fromEpisode ?? ''}'
                                    : '${s.t('contChapter')} ${_num(offer.fromChapter)}',
                              ),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 10),
                                child: AnivioIcon(
                                  'arrow-left',
                                  size: 20,
                                  color: AppColors.crimson,
                                ),
                              ),
                              _pairPill(
                                _toManga
                                    ? '${s.t('contChapter')} ${offer.startChapter ?? ''}'
                                    : '${s.t('contEpisode')} ${offer.toEpisode ?? ''}',
                                primary: true,
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _toManga
                                ? s.t('contMappingAnime')
                                : s.t('contMappingManga'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 13.5,
                              height: 1.6,
                              fontWeight: FontWeight.w600,
                              color: AnivioColour.muted,
                            ),
                          ),
                          if (offer.seasonLabel != null &&
                              offer.seasonLabel!.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              offer.seasonLabel!,
                              textAlign: TextAlign.center,
                              textDirection: TextDirection.ltr,
                              style: TextStyle(
                                fontFamily: AnivioType.latinFace,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: AnivioColour.muted,
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _toManga
                                      ? s.t('contMarkPreviousChapters')
                                      : s.t('contMarkPreviousEpisodes'),
                                  style: TextStyle(
                                    fontFamily: AnivioType.arabicFace,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: AnivioColour.ink,
                                  ),
                                ),
                              ),
                              AnivioAppleSwitch(
                                value: markPrevious,
                                semanticLabel: _toManga
                                    ? s.t('contMarkPreviousChapters')
                                    : s.t('contMarkPreviousEpisodes'),
                                onChanged: busy
                                    ? null
                                    : (v) => setSheet(() => markPrevious = v),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          _primaryBtn(
                            s.t('contConfirm'),
                            busy
                                ? null
                                : () async {
                                    setSheet(() => busy = true);
                                    await _open(markPrevious);
                                    if (sheetInner.mounted) {
                                      await anivioCloseSheet(sheetInner);
                                    }
                                  },
                          ),
                          const SizedBox(height: 10),
                          _ghostBtn(
                            s.t('contCancel'),
                            AnivioColour.ink,
                            () => anivioCloseSheet(sheetInner),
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
    );
  }

  Widget _pairPill(String label, {bool primary = false}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    decoration: BoxDecoration(
      color: primary
          ? AppColors.crimson
          : AnivioColour.ink.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      label,
      style: TextStyle(
        fontFamily: AnivioType.arabicFace,
        fontSize: 15,
        fontWeight: FontWeight.w900,
        color: primary ? const Color(0xFFFFFFFF) : AnivioColour.ink,
      ),
    ),
  );

  Future<void> _open(bool markPrevious) async {
    final offer = _offer!;
    if (_toManga) {
      final chapter = offer.startChapter;
      if (chapter == null) return;
      if (widget.animeId != null) {
        await (widget.service ?? continuationService).rememberChoice(
          widget.animeId!,
          chapter,
        );
      }
      if (markPrevious) await _markPreviousChapters(offer, chapter);
      widget.onOpenReader?.call(
        ReaderArgs(
          mediaId: offer.source.id,
          title: offer.source.title,
          chapter: num.tryParse(chapter) ?? 1,
          cover: widget.cover,
          country: offer.source.kind == SourceKind.manhwa ? 'KR' : 'JP',
        ),
      );
    } else {
      final adaptation = offer.adaptation;
      final episode = offer.toEpisode;
      if (adaptation == null || episode == null) return;
      if (markPrevious && episode > 1) {
        await historyStore.setWatchedBulk(
          adaptation.id,
          [for (var e = 1; e < episode; e++) e],
          true,
          title: adaptation.title,
        );
      }
      widget.onOpenPlayer?.call(
        PlayerArgs(
          mediaId: adaptation.id,
          title: adaptation.title,
          episode: episode,
          cover: adaptation.cover ?? widget.cover,
        ),
      );
    }
    widget.onAfterOpen?.call();
  }

  /// Marks only chapters that actually exist in the Arabic list
  /// before the start chapter — never an invented 1..N range.
  Future<void> _markPreviousChapters(
    ContinuationOffer offer,
    String startChapter,
  ) async {
    final start = num.tryParse(startChapter);
    if (start == null || start <= 1) return;
    try {
      final chapters = widget.chaptersLoader != null
          ? await widget.chaptersLoader!(offer.source.title)
          : await arabicSource.chapters(offer.source.title);
      final previous = <num>{
        for (final c in chapters)
          if ((num.tryParse(c.number) ?? double.infinity) < start)
            num.parse(c.number),
      };
      if (previous.isEmpty) return;
      await historyStore.setReadBulk(
        offer.source.id,
        previous,
        true,
        title: offer.source.title,
      );
    } catch (_) {
      // Marking failed (offline list): continuing still opens the
      // reader at the verified chapter; nothing is half-claimed.
    }
  }

  @override
  Widget build(BuildContext context) {
    final offer = _offer;
    if (offer == null) return const SizedBox.shrink();
    final s = Strings.of(context);
    final dark =
        widget.forceDark || Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFFFFFFF) : AppColors.lightInk;
    final sub = ink.withValues(alpha: .65);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: ink.withValues(alpha: .12)),
        ),
      ),
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(right: widget.onDismiss == null ? 0 : 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    AnivioIcon(
                      _toManga ? 'book-open' : 'play',
                      size: 20,
                      color: AppColors.crimson,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _buttonLabel(s),
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          color: ink,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  _mappingLine(s),
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    color: sub,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
                _primaryBtn(_buttonLabel(s), _confirmSheet),
              ],
            ),
          ),
          if (widget.onDismiss != null)
            PositionedDirectional(
              top: 0,
              end: 0,
              child: GestureDetector(
                onTap: widget.onDismiss,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Text(
                    '✕',
                    style: TextStyle(
                      color: ink.withValues(alpha: .6),
                      fontSize: 16,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _primaryBtn(String label, VoidCallback? onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      height: 46,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: onTap == null ? const Color(0x55E11D48) : AppColors.crimson,
        borderRadius: BorderRadius.circular(23),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontFamily: AnivioType.arabicFace,
          color: Color(0xFFFFFFFF),
          fontWeight: FontWeight.w900,
          fontSize: 15,
        ),
      ),
    ),
  );

  Widget _ghostBtn(String label, Color ink, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          height: 46,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: const Color(0x14808080),
            borderRadius: BorderRadius.circular(23),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              color: ink,
              fontWeight: FontWeight.w900,
              fontSize: 15,
            ),
          ),
        ),
      );
}
