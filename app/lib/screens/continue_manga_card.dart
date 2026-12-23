import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../data/app_state.dart';
import '../design/sakura_loading.dart';
import '../data/continuation.dart';
import '../l10n/strings.dart';
import '../theme/app_theme.dart';
import 'nav_args.dart';

/// "Continue the story in the manga" section (unboxed, no-cards),
/// shown when an anime is finished:
/// on the detail page for completed titles, and in the player when the last
/// episode ends. It never invents a chapter: a chapter is shown only from a
/// verified source (Mangainfo), as a clearly-labelled estimate the user
/// confirms, or picked by the user from the chapters that actually exist.
/// When there is no source manga to continue from (original anime) the card
/// hides itself. [onAfterOpen] runs after the reader (or manga page) is
/// opened — the player uses it to close itself.
class ContinueMangaCard extends StatefulWidget {
  const ContinueMangaCard({
    super.key,
    required this.anime,
    this.onAfterOpen,
    this.onDismiss,
    this.onOpenReader,
    this.onOpenDetails,
    this.service,
    this.chaptersLoader,
  });
  final Media anime;
  final VoidCallback? onAfterOpen;
  final VoidCallback? onDismiss;

  /// Shell navigation (reader/details routes).
  final OpenReader? onOpenReader;
  final OpenDetails? onOpenDetails;

  /// Test seams.
  final ContinuationService? service;
  final Future<List<Chapter>> Function(String title)? chaptersLoader;
  @override
  State<ContinueMangaCard> createState() => _ContinueMangaCardState();
}

class _ContinueMangaCardState extends State<ContinueMangaCard> {
  ContinuationOffer? _offer;
  bool _loading = true;
  String? _picked;
  bool _showPicker = false;
  List<Chapter>? _chapters;
  bool _chaptersError = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final offer = await (widget.service ?? continuationService).offerFor(
        widget.anime,
      );
      if (mounted) setState(() => _offer = offer);
    } catch (_) {
      // Lookup failed (e.g. AniList unreachable): hide, never fake an offer.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  ContinuationOffer? get _o => _offer;

  /// The chapter the primary button opens: the user's pick, else the chapter
  /// they confirmed before, else the offered chapter (null when unknown).
  String? get _effective =>
      _picked ?? _o?.rememberedChapter ?? _o?.startChapter;

  bool get _isRemembered => _picked == null && _o?.rememberedChapter != null;

  Future<void> _open(String chapter) async {
    final offer = _o;
    final id = widget.anime.id;
    if (offer == null) return;
    if (id != null) {
      await (widget.service ?? continuationService).rememberChoice(id, chapter);
    }
    if (widget.onOpenReader == null) return;
    widget.onOpenReader!(
      ReaderArgs(
        mediaId: offer.source.id,
        title: offer.source.title,
        chapter: num.tryParse(chapter) ?? 1,
        cover: widget.anime.cover,
      ),
    );
    widget.onAfterOpen?.call();
  }

  void _openMangaPage() {
    if (_o == null) return;
    if (widget.onOpenDetails == null) return;
    widget.onOpenDetails!(
      DetailsArgs(
        id: _o!.source.id,
        title: _o!.source.title,
        manga: true,
        cover: widget.anime.cover,
      ),
    );
    widget.onAfterOpen?.call();
  }

  Future<void> _togglePicker() async {
    if (_showPicker) {
      setState(() => _showPicker = false);
      return;
    }
    setState(() => _showPicker = true);
    await _loadChapters();
  }

  Future<void> _loadChapters() async {
    if (_chapters != null) return;
    setState(() => _chaptersError = false);
    try {
      // Arabic chapters only: the merged repository list can carry
      // English chapters for gaps, and those are never offered.
      final ch = widget.chaptersLoader != null
          ? await widget.chaptersLoader!(_o!.source.title)
          : await arabicSource.chapters(_o!.source.title);
      if (mounted) setState(() => _chapters = ch);
    } catch (_) {
      if (mounted) setState(() => _chaptersError = true);
    }
  }

  String _titleKey(SourceKind kind) {
    if (kind == SourceKind.manhwa) return 'contTitleManhwa';
    if (kind == SourceKind.lightNovel) return 'contTitleNovel';
    return 'contTitle';
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFFFFFFF) : AppColors.lightInk;
    final sub = ink.withValues(alpha: .65);
    if (_loading) {
      return _shell(
        ink: ink,
        child: SakuraLoading.inline(size: 26, label: s.t('contLoading')),
      );
    }
    final offer = _o;
    if (offer == null) return const SizedBox.shrink();
    final eff = _effective;
    final verified = offer.confidence == ContinuationConfidence.verified;
    final estimate = offer.confidence == ContinuationConfidence.estimate;
    final unknown = offer.confidence == ContinuationConfidence.unknown;

    return _shell(
      ink: ink,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  s.t(_titleKey(offer.source.kind)),
                  style: TextStyle(
                    color: ink,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (estimate)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.crimson),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    s.t('contEstimate'),
                    style: const TextStyle(
                      color: AppColors.crimsonLight,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (offer.overtook)
            Text(
              s.t('contOvertookNote'),
              style: TextStyle(color: sub, fontSize: 14, height: 1.5),
            )
          else if (verified && eff != null)
            Text(
              '${s.t('contStart')} $eff'
              '${offer.volume != null ? ' · ${s.t('contVolume')} ${offer.volume}' : ''}',
              style: TextStyle(
                color: ink,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.5,
              ),
            )
          else if (estimate && eff != null)
            Text(
              '${s.t('contStart')} $eff — ${s.t('contEstimateNote')}',
              style: TextStyle(
                color: ink,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                height: 1.5,
              ),
            )
          else if (unknown)
            Text(
              s.t('contUnknown'),
              style: TextStyle(color: sub, fontSize: 14, height: 1.5),
            ),
          if (_isRemembered)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '${s.t('contRemembered')}: ${s.t('chapter')} $eff',
                style: TextStyle(color: sub, fontSize: 13),
              ),
            ),
          const SizedBox(height: 14),
          _primaryButton(s, offer, eff),
          if ((estimate || unknown) && eff != null) ...[
            const SizedBox(height: 10),
            _ghostBtn(s.t('contChange'), ink, _togglePicker),
          ],
          if (_showPicker) ...[
            const SizedBox(height: 14),
            _picker(s, ink, sub),
          ],
        ],
      ),
    );
  }

  /// The main action for the offered state. Unknown with no chapter yet
  /// opens the picker; everything else opens the reader at the chapter.
  Widget _primaryButton(Strings s, ContinuationOffer offer, String? eff) {
    if (offer.overtook) {
      return _primaryBtn(s.t('contStartFirst'), () => _open('1'));
    }
    if (offer.confidence == ContinuationConfidence.unknown && eff == null) {
      return _primaryBtn(s.t('contPickChapter'), _togglePicker);
    }
    if (eff == null) return _primaryBtn(s.t('contPickChapter'), _togglePicker);
    if (offer.confidence == ContinuationConfidence.verified) {
      return _primaryBtn(s.t('contStartReading'), () => _open(eff));
    }
    return _primaryBtn('${s.t('contStart')} $eff', () => _open(eff));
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
          color: Color(0xFFFFFFFF),
          fontWeight: FontWeight.w700,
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
              color: ink,
              fontWeight: FontWeight.w700,
              fontSize: 15,
            ),
          ),
        ),
      );

  Widget _picker(Strings s, Color ink, Color sub) {
    if (_chaptersError) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.t('contChaptersError'),
            style: TextStyle(color: sub, fontSize: 14),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: () {
              setState(() {
                _chapters = null;
                _chaptersError = false;
              });
              _loadChapters();
            },
            child: Text(
              s.t('retry'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.crimsonLight,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      );
    }
    final ch = _chapters;
    if (ch == null) {
      return SakuraLoading.inline(size: 24, label: s.t('loadingCh'));
    }
    if (ch.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.t('noChapters'),
            style: TextStyle(color: sub, fontSize: 14, height: 1.5),
          ),
          const SizedBox(height: 10),
          GestureDetector(
            onTap: _openMangaPage,
            child: Text(
              s.t('contOpenManga'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.crimsonLight,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      );
    }
    // No-cards: chapter rows on the background, hairline separators.
    return Container(
      constraints: const BoxConstraints(maxHeight: 220),
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 6),
        itemCount: ch.length,
        itemBuilder: (_, i) {
          final c = ch[i];
          final selected =
              _picked == c.number ||
              (_picked == null && _effective == c.number);
          return GestureDetector(
            key: Key('contCh${c.number}'),
            onTap: () => setState(() => _picked = c.number),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
              decoration: BoxDecoration(
                color: selected
                    ? const Color(0x26E11D48)
                    : const Color(0x00000000),
                border: i == ch.length - 1
                    ? null
                    : Border(
                        bottom: BorderSide(color: ink.withValues(alpha: .12)),
                      ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${s.t('chapter')} ${c.number}',
                      style: TextStyle(
                        color: ink,
                        fontSize: 15,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                  if (selected)
                    const Text(
                      '✓',
                      style: TextStyle(
                        color: AppColors.crimson,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// No-cards shell: a plain section on the background between
  /// hairlines — no fill, no border box, no radius.
  Widget _shell({required Color ink, required Widget child}) {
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
            child: child,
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
}
