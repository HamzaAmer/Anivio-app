/// أول ٣٠ ثانية مع ميا — first-30-seconds onboarding.
///
/// Shown once per account after sign-in for a new/empty library
/// (route `miafirst`, chrome hidden like onboarding). It does not
/// fight the pre-login install walkthrough (`firstrun`), the splash
/// or the mandatory sign-in gate: it only opens on the tabs, signed
/// in, so «أضفه لمكتبتي» is a real per-account library add.
/// Recommendation is one real catalog work matching the picked
/// genres, excluding known works; nothing is invented when the
/// catalog is unreachable.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/app_state.dart' show catalog;
import '../data/assistant_name.dart';
import '../data/mia_daily.dart';
import '../data/models.dart' show Media;
import '../data/my_list.dart' show ListEntry, myList;
import '../data/prefs.dart' show Prefs;
import '../design/anivio_design_system.dart' show AnivioPrimaryButton;
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/mia_character.dart';
import 'nav_args.dart';
import 'rewards_widgets.dart'
    show rewardInk, rewardLine, rewardMuted, rewardText;

const Color _crimson = Color(0xFFE11D48);
const Color _crimsonSoft = Color(0xFFFB4D6D);

const List<String> miaFirstGenres = [
  'أكشن',
  'مغامرات',
  'دراما',
  'كوميديا',
  'خيال',
  'رومانسي',
  'غموض',
  'شريحة حياة',
];

const List<String> miaFirstKnownWorks = [
  'One Piece',
  'Attack on Titan',
  'Demon Slayer',
  'Jujutsu Kaisen',
  'Solo Leveling',
  'Naruto',
];

/// Step-1 gate: at least three genres before continuing.
bool miaFirstGenresReady(int picked) => picked >= 3;

class ReferenceMiaFirstScreen extends StatefulWidget {
  const ReferenceMiaFirstScreen({
    super.key,
    this.onDone,
    this.onOpenPlayer,
    this.onExplore,
    this.catalogOverride,
  });

  /// Leaves to the tabs (marks the flow seen for this account).
  final VoidCallback? onDone;
  final void Function(PlayerArgs)? onOpenPlayer;
  final VoidCallback? onExplore;

  /// Test seam for the recommendation catalog.
  final List<Media>? catalogOverride;

  @override
  State<ReferenceMiaFirstScreen> createState() =>
      _ReferenceMiaFirstScreenState();
}

class _ReferenceMiaFirstScreenState extends State<ReferenceMiaFirstScreen> {
  int _step = 1;
  final Set<String> _genres = {};
  final Set<String> _known = {};
  bool _added = false;

  List<Media> get _catalogWorks {
    if (widget.catalogOverride != null) return widget.catalogOverride!;
    final snapshot = catalog.value.snapshot;
    return [...?snapshot?.trending, ...?snapshot?.popular];
  }

  Media? get _recommendation => pickCatalogRecommendation(
    _catalogWorks,
    genresAr: _genres.toList(),
    excludeTitles: _known,
    excludeIds: {for (final e in myList.entries) e.id},
    date: DateTime.now(),
  );

  void _finish() {
    unawaited(MiaDailyRepository.instance.markFirst30Seen());
    widget.onDone?.call();
  }

  void _back() {
    if (_step > 1) {
      setState(() => _step--);
    } else {
      _finish();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 40),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  AnivioPressable(
                    onTap: _back,
                    behavior: HitTestBehavior.opaque,
                    semanticLabel: 'رجوع',
                    child: SizedBox(
                      width: 42,
                      height: 42,
                      child: Center(
                        child: AnivioIcon(
                          'chevron-right',
                          size: 19,
                          color: rewardInk,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Row(
                      children: [
                        for (var i = 1; i <= 3; i++) ...[
                          Expanded(
                            child: Container(
                              height: 4,
                              decoration: BoxDecoration(
                                color: i <= _step ? _crimson : rewardLine,
                                borderRadius: BorderRadius.circular(999),
                              ),
                            ),
                          ),
                          if (i < 3) const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'أقل من ٣٠ ثانية وتبدأ تتفرج',
                textAlign: TextAlign.center,
                style: rewardText(12.5, FontWeight.w700, rewardMuted),
              ),
              const SizedBox(height: 20),
              switch (_step) {
                1 => _stepGenres(),
                2 => _stepKnown(),
                _ => _stepDoor(),
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _ghost(String label, VoidCallback? onTap) => AnivioPressable(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: rewardText(14, FontWeight.w700, rewardMuted),
      ),
    ),
  );

  Widget _stepGenres() {
    final ready = miaFirstGenresReady(_genres.length);
    final left = 3 - _genres.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: MiaCharacter(size: 150)),
        const SizedBox(height: 16),
        ValueListenableBuilder<String>(
          valueListenable: assistantName,
          builder: (context, name, _) => Text(
            'أنا $name 🌸 شن تحب تتفرج؟',
            textAlign: TextAlign.center,
            style: rewardText(22, FontWeight.w900, rewardInk, h: 1.35),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'اختار ثلاثة على الأقل، والباقي عليّا',
          textAlign: TextAlign.center,
          style: rewardText(14, FontWeight.w500, rewardMuted),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          alignment: WrapAlignment.center,
          children: [
            for (final genre in miaFirstGenres)
              AnivioPressable(
                onTap: () => setState(() {
                  _genres.contains(genre)
                      ? _genres.remove(genre)
                      : _genres.add(genre);
                }),
                behavior: HitTestBehavior.opaque,
                semanticLabel: genre,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: _genres.contains(genre)
                        ? _crimson.withValues(alpha: 0.16)
                        : null,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _genres.contains(genre) ? _crimson : rewardLine,
                      width: _genres.contains(genre) ? 1.6 : 1,
                    ),
                  ),
                  child: Text(
                    genre,
                    style: rewardText(
                      15,
                      FontWeight.w800,
                      _genres.contains(genre) ? _crimsonSoft : rewardInk,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 26),
        AnivioPrimaryButton(
          label: ready ? 'كمّل' : 'اختار $left بعد',
          onTap: ready
              ? () {
                  unawaited(Prefs.saveFavoriteGenres(_genres.toList()));
                  setState(() => _step = 2);
                }
              : null,
        ),
        _ghost('تخطّي — ورّيني أي شيء حلو', () => setState(() => _step = 3)),
      ],
    );
  }

  Widget _stepKnown() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'وشن شفت أو قريت قبل؟',
          textAlign: TextAlign.center,
          style: rewardText(22, FontWeight.w900, rewardInk, h: 1.35),
        ),
        const SizedBox(height: 6),
        Text(
          'المس اللي تعرفه، باش ما نرشحلكش شيء كمّلته',
          textAlign: TextAlign.center,
          style: rewardText(14, FontWeight.w500, rewardMuted),
        ),
        const SizedBox(height: 22),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 0.68,
          children: [for (final title in miaFirstKnownWorks) _knownTile(title)],
        ),
        const SizedBox(height: 24),
        AnivioPrimaryButton(
          label: 'افتح أول باب',
          onTap: () => setState(() => _step = 3),
        ),
        _ghost('ما شفت شيء — أنا جديد بالكامل', () {
          setState(() {
            _known.clear();
            _step = 3;
          });
        }),
      ],
    );
  }

  Widget _knownTile(String title) {
    final selected = _known.contains(title);
    // Poster only when the real catalog carries this work; otherwise
    // an honest title tile — no invented artwork.
    Media? match;
    for (final m in _catalogWorks) {
      if (m.name == title) {
        match = m;
        break;
      }
    }
    return AnivioPressable(
      onTap: () => setState(() {
        selected ? _known.remove(title) : _known.add(title);
      }),
      behavior: HitTestBehavior.opaque,
      semanticLabel: title,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? _crimson : rewardLine,
            width: selected ? 2 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (match != null && match.cover.isNotEmpty)
              Image.network(
                match.cover,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.all(8),
                color: const Color(0xB3050505),
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'Inter',
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
            if (selected)
              PositionedDirectional(
                top: 8,
                end: 8,
                child: Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: _crimson,
                    shape: BoxShape.circle,
                  ),
                  child: AnivioIcon(
                    'check',
                    size: 15,
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stepDoor() {
    final media = _recommendation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '🌸 🌸 🌸',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 20),
        ),
        const SizedBox(height: 10),
        Center(
          child: MiaCharacter(size: 120, state: MiaCharacterState.success),
        ),
        const SizedBox(height: 16),
        Text(
          'أول باب ليك انفتح 🌸',
          textAlign: TextAlign.center,
          style: rewardText(22, FontWeight.w900, rewardInk, h: 1.35),
        ),
        const SizedBox(height: 6),
        Text(
          'اخترت لك هذا على ذوقك — ولو ما عجبكش، باب بكرة غيره',
          textAlign: TextAlign.center,
          style: rewardText(14, FontWeight.w500, rewardMuted, h: 1.5),
        ),
        const SizedBox(height: 22),
        if (media == null) ...[
          Text(
            'ما قدرتش نوصل للكتالوج توا باش نختار لك عمل حقيقي، وما نبيش نخترع لك اسم 🌸',
            textAlign: TextAlign.center,
            style: rewardText(15, FontWeight.w700, rewardInk, h: 1.55),
          ),
          const SizedBox(height: 18),
          AnivioPrimaryButton(
            label: 'استكشف الأعمال',
            onTap: () {
              _finish();
              widget.onExplore?.call();
            },
          ),
        ] else ...[
          if (media.cover.isNotEmpty)
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: Image.network(
                  media.cover,
                  width: 150,
                  height: 212,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          const SizedBox(height: 14),
          Text(
            media.name,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Inter',
              fontSize: 19,
              fontWeight: FontWeight.w800,
              height: 1.3,
            ).copyWith(color: rewardInk),
          ),
          const SizedBox(height: 8),
          Text(
            _whyLine(media),
            textAlign: TextAlign.center,
            style: rewardText(13.5, FontWeight.w500, rewardMuted, h: 1.55),
          ),
          const SizedBox(height: 14),
          Text(
            'سلسلتك بدت: اليوم 1 — وكل يوم باب جديد يستنى',
            textAlign: TextAlign.center,
            style: rewardText(13.5, FontWeight.w800, _crimsonSoft),
          ),
          const SizedBox(height: 22),
          AnivioPrimaryButton(
            label: 'ابدأ الحلقة الأولى',
            onTap: () {
              _finish();
              widget.onOpenPlayer?.call(
                PlayerArgs(
                  mediaId: media.id,
                  title: media.name,
                  episode: 1,
                  cover: media.cover,
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          AnivioPressable(
            onTap: _added
                ? null
                : () async {
                    final id = media.id;
                    if (id != null) {
                      await myList.set(
                        ListEntry(
                          id: id,
                          manga: media.manga,
                          title: media.name,
                          cover: media.cover,
                          status: 'planned',
                          genres: media.genres,
                          totalUnits: media.episodes,
                        ),
                      );
                    }
                    if (mounted) setState(() => _added = true);
                    _finish();
                  },
            behavior: HitTestBehavior.opaque,
            child: Container(
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: rewardLine),
              ),
              child: Text(
                _added ? 'انضاف لمكتبتك 🌸' : 'أضفه لمكتبتي وكمّل تصفح',
                style: rewardText(15, FontWeight.w800, rewardInk),
              ),
            ),
          ),
        ],
      ],
    );
  }

  String _whyLine(Media media) {
    final matched = [
      for (final g in _genres)
        if (miaDoorGenreEn[g] != null &&
            media.genres.contains(miaDoorGenreEn[g]))
          g,
    ];
    if (matched.isNotEmpty) {
      return 'لأنك اخترت ${matched.join(' و')} — هذا من أقوى ما في الكتالوج على ذوقك.';
    }
    return 'جرّب أول حلقة — لو شدّتك كمّل، ولو لا باب بكرة غيره.';
  }
}
