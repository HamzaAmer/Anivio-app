// Library, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main, 192fd79), <section
// data-screen="library">, rendered at 402x874. Tokens:
// app/lib/design/anivio_tokens.dart. Icons: app/lib/design/anivio_icons.dart.
//
// Data: the real on-device library, last-episode map, reading positions
// and dated history. Empty/filtered states are honest; no rows are seeded.
//
// No colour gradients: the row progress fill is flat crimson, the chip and pill
// fills are the reference's flat states.
//
// Scope: the library section only. The bottom navigation is shell chrome in the
// reference, so it is not built here; the section keeps its own bottom padding.
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/app_state.dart'
    show anilistSource, lastEpisode, lastSyncAt, tabRetapTick;
import '../data/account_scope.dart';
import '../data/history_store.dart';
import '../data/my_list.dart';
import '../data/reading_progress.dart';
import '../data/streak_reminder.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_design_system.dart';
import '../design/sakura_refresh.dart';
import 'nav_args.dart';
import 'real_data_widgets.dart';

class ReferenceLibraryScreen extends StatefulWidget {
  const ReferenceLibraryScreen({
    super.key,
    this.onOpenSync,
    this.onOpenDetails,
    this.onOpenPlayer,
    this.onOpenReader,
  });

  /// Continue button on a watching row: player on the last episode.
  final OpenPlayer? onOpenPlayer;

  /// Continue button on a reading row: reader on the last chapter.
  final OpenReader? onOpenReader;

  /// The header's sync button opens Accounts & Sync.
  final VoidCallback? onOpenSync;

  /// Row tap opens that work's details.
  final OpenDetails? onOpenDetails;

  @override
  State<ReferenceLibraryScreen> createState() => _ReferenceLibraryScreenState();
}

class _ReferenceLibraryScreenState extends State<ReferenceLibraryScreen> {
  final ScrollController _scroll = ScrollController();
  String _filter = 'all';
  final Map<int, ReadingPosition?> _readPos = {};

  /// Account the [_readPos] cache belongs to (see home).
  int _readPosScope = AccountScope.revision;

  /// Rows whose progress-bar reveal already played. With lazy
  /// rows a row scrolled far away is disposed and rebuilt on
  /// return; without this its 900ms fill would replay every
  /// time. Remembered rows draw the finished bar directly —
  /// same final visual, no replay.
  final Set<String> _revealedProgress = {};

  @override
  void initState() {
    super.initState();
    myList.addListener(_rebuild);
    lastEpisode.addListener(_rebuild);
    historyStore.addListener(_rebuild);
    tabRetapTick.addListener(_onTabRetap);
    _loadReadPositions();
    // Rows stored without a poster get one from AniList by id and
    // keep it (persisted); placeholder only when none exists.
    myList.backfillCovers(anilistSource.coversByIds);
    // Keep the streak reminder schedule in sync; permission is
    // requested only from Settings when the user opts in.
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => StreakReminder.instance.refresh(),
    );
  }

  void _onTabRetap() {
    if (tabRetapTick.value.tab != 3 || !_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    tabRetapTick.removeListener(_onTabRetap);
    _scroll.dispose();
    myList.removeListener(_rebuild);
    lastEpisode.removeListener(_rebuild);
    historyStore.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() {
    if (mounted) {
      setState(() {});
      _loadReadPositions();
      // Entries added while the library is open (import finishing,
      // sync merge) get their posters backfilled too; the store
      // guards against concurrent runs and persists the result.
      myList.backfillCovers(anilistSource.coversByIds);
    }
  }

  Future<void> _loadReadPositions({bool force = false}) async {
    if (_readPosScope != AccountScope.revision) {
      _readPosScope = AccountScope.revision;
      _readPos.clear();
      force = true;
    }
    var changed = false;
    for (final e in myList.entries.where((e) => e.manga)) {
      if (!force && _readPos.containsKey(e.id)) continue;
      _readPos[e.id] = await readingProgress.load(e.id);
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  /// Design filter → library statuses it keeps.
  bool _matches(ListEntry e) => switch (_filter) {
    'all' => true,
    'watching' => e.status == 'watching',
    'reading' => e.status == 'reading',
    'done' => e.status == 'completed',
    'plan' => e.status == 'planned',
    'onhold' => e.status == 'onhold',
    'dropped' => e.status == 'dropped',
    _ => true,
  };

  // Newest first: reversing before filtering yields the same
  // order as filtering then reversing, in one list allocation.
  List<ListEntry> get _shown =>
      myList.entries.reversed.where(_matches).toList();

  /// Episodes watched across the library: exactly the watched sets
  /// (completed/eye-marked/imported episodes). The resume pointer
  /// never counts — a half-watched episode is not watched.
  int get _episodesWatched {
    var total = 0;
    final ids = <int>{
      ...lastEpisode.value.keys,
      for (final e in myList.entries)
        if (!e.manga) e.id,
    };
    for (final id in ids) {
      // seenEpisodeCount's exact rule (watched minus explicit
      // unmarks) without allocating a difference set per title.
      for (final ep in historyStore.watchedOf(id)) {
        if (!historyStore.isUnwatched(id, ep)) total++;
      }
    }
    return total;
  }

  @override
  Widget build(BuildContext context) {
    // Filtered rows and both stat counts are computed once per
    // build and handed down; nothing reloads or rescans per row.
    final shown = _shown;
    final episodesWatched = _episodesWatched;
    final streakDays = historyStore.streakDays();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: SakuraRefresh(
          onRefresh: () async {
            await _loadReadPositions(force: true);
            await myList.backfillCovers(anilistSource.coversByIds);
            return true;
          },
          // Slivers, not SingleChildScrollView+Column: the column
          // built every library row (and its cover) up front.
          // Header/stats/chips are the same widgets in the same
          // order; rows build lazily near the viewport. The old
          // 8 top / 122 bottom scroll padding is kept as sliver
          // padding + the closing spacer.
          child: CustomScrollView(
            controller: _scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _head(),
                      _stats(episodesWatched, streakDays),
                      _chips(),
                      if (myList.count == 0)
                        const StatePanel(
                          icon: 'library',
                          title: 'مكتبتك فاضية بعد',
                        )
                      else if (shown.isEmpty)
                        const StatePanel(
                          icon: 'search-x',
                          title: 'لا أعمال في هذا القسم',
                        ),
                    ],
                  ),
                ),
              ),
              if (shown.isNotEmpty)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  sliver: SliverList.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, i) => KeyedSubtree(
                      key: ValueKey('${shown[i].manga}:${shown[i].id}'),
                      child: _row(shown[i]),
                    ),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 122)),
            ],
          ),
        ),
      ),
    );
  }

  /// .app-head: the name, the line under it and the sync button.
  Widget _head() {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: anivioTone(0xFF141418),
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: anivioTone(0xFF26262E)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'مكتبتي',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  lastSyncAt.value == null
                      ? 'كل ما تتابع وتقرأ في مكان واحد'
                      : 'آخر مزامنة ${relativeTimeAr(lastSyncAt.value!)}',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    height: 1.5,
                    color: AnivioColour.muted,
                  ),
                ),
              ],
            ),
          ),
          AnivioPressable(
            semanticLabel: 'الحسابات والمزامنة',
            onTap: widget.onOpenSync,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: anivioTone(0xFF141418),
                shape: BoxShape.circle,
                border: Border.all(color: anivioTone(0xFF26262E)),
              ),
              child: Center(
                child: AnivioIcon(
                  'rotate-cw',
                  size: 21,
                  color: anivioWhiteInDark,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .stat-row: three stat cards at radius 18.
  Widget _stats(int episodesWatched, int streakDays) {
    final stats = [
      ('${myList.count}', 'عمل في مكتبتي'),
      ('$episodesWatched', 'حلقة شاهدتها'),
      ('${historyStore.chaptersRead}', 'فصل قرأته'),
      ('$streakDays', 'يوم متتالي'),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        children: [
          for (var i = 0; i < stats.length; i++) ...[
            if (i > 0) const SizedBox(width: 11),
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 15,
                ),
                decoration: BoxDecoration(
                  color: anivioTone(0xFF141418),
                  borderRadius: BorderRadius.circular(AnivioRadius.row),
                  border: Border.all(color: anivioTone(0xFF26262E)),
                ),
                child: Column(
                  children: [
                    Text(
                      stats[i].$1,
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: AnivioColour.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      stats[i].$2,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AnivioColour.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// .chips: the five filters, the active one flat accent.
  Widget _chips() {
    const filters = [
      ('all', 'الكل'),
      ('watching', 'أشاهد الآن'),
      ('reading', 'أقرأ الآن'),
      ('done', 'مكتمل'),
      ('plan', 'أشاهدها لاحقاً'),
      ('onhold', 'متوقف مؤقتاً'),
      ('dropped', 'تركته'),
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final f in filters)
            AnivioPressable(
              onTap: () => setState(() => _filter = f.$1),
              semanticLabel: f.$2,
              selected: _filter == f.$1,
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: _filter == f.$1
                      ? AnivioColour.accent
                      : AnivioColour.panel2,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _filter == f.$1
                        ? AnivioColour.accent
                        : AnivioColour.line,
                  ),
                ),
                child: Align(
                  alignment: AlignmentDirectional.center,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: Text(
                    f.$2,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: _filter == f.$1
                          ? anivioTone(0xFFFFFFFF)
                          : anivioTone(0xFFD9D4DC),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// The row progress fill: the 900ms reveal the first time the
  /// row is seen, the finished bar (identical final visual)
  /// after that, so lazy-row disposal never replays it.
  Widget _progressFill(ListEntry item, double progress) {
    Widget fill(double t) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: FractionallySizedBox(
        widthFactor: (progress * t).clamp(0.0, 1.0),
        child: Container(
          decoration: BoxDecoration(
            color: AnivioColour.accent,
            borderRadius: BorderRadius.circular(99),
          ),
        ),
      ),
    );
    final key = '${item.manga}:${item.id}';
    if (_revealedProgress.contains(key)) return fill(1);
    return AnivioReveal(
      fade: false,
      from: Offset.zero,
      duration: const Duration(milliseconds: 900),
      builder: (context, t) {
        // Recording completion only; no setState, the bar is
        // already drawing its final frame.
        if (t >= 1) _revealedProgress.add(key);
        return fill(t);
      },
    );
  }

  /// .lib-row: the cover at 52x72, the title, its line and the progress bar.
  Widget _row(ListEntry item) {
    final ep = lastEpisode.value[item.id];
    final pos = _readPos[item.id];
    final String meta;
    final double? progress;
    if (item.status == 'completed') {
      meta = item.manga
          ? 'أكملت القراءة'
          : (item.totalUnits == null
                ? 'أكملت المشاهدة'
                : '${item.totalUnits} حلقة · مكتمل');
      progress = 1;
    } else if (item.manga) {
      final chapter = pos?.chapterNumber;
      meta = chapter == null
          ? statusAr(item.status, manga: true)
          : 'الفصل $chapter${item.totalUnits == null ? '' : ' من ${item.totalUnits}'}';
      progress = pos?.scrollFraction;
    } else {
      meta = ep == null
          ? statusAr(item.status, manga: false)
          : 'الحلقة $ep${item.totalUnits == null ? '' : ' من ${item.totalUnits}'}';
      progress = (ep != null && item.totalUnits != null && item.totalUnits! > 0)
          ? (ep / item.totalUnits!).clamp(0.0, 1.0)
          : null;
    }
    final canContinue = item.status == 'watching' || item.status == 'reading';
    return AnivioPressable(
      onTap: widget.onOpenDetails == null
          ? null
          : () => widget.onOpenDetails!(
              DetailsArgs(
                id: item.id,
                title: item.title,
                manga: item.manga,
                cover: item.cover,
              ),
            ),
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(bottom: 11),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: anivioTone(0xFF141418),
          borderRadius: BorderRadius.circular(19),
          border: Border.all(color: anivioTone(0xFF26262E)),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Container(
                width: 52,
                height: 78, // true 2:3 poster (was 72: cropped top/bottom)
                decoration: BoxDecoration(
                  border: Border.all(color: anivioTone(0x29FFFFFF)),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: CoverImage(item.cover, decodeWidth: 120),
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: AnivioColour.muted,
                    ),
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      height: 5,
                      decoration: BoxDecoration(
                        color: anivioTone(0x26FFFFFF),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: _progressFill(item, progress),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: item.status == 'completed'
                    ? anivioTone(0x2434D399)
                    : AnivioColour.accent_soft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                statusAr(item.status, manga: item.manga),
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: item.status == 'completed'
                      ? AnivioColour.ok
                      : AnivioColour.accent2,
                ),
              ),
            ),
            if (canContinue) ...[
              const SizedBox(width: 9),
              AnivioPressable(
                onTap: item.manga
                    ? (widget.onOpenReader == null
                          ? null
                          : () => widget.onOpenReader!(
                              ReaderArgs(
                                mediaId: item.id,
                                title: item.title,
                                cover: item.cover,
                                chapter:
                                    num.tryParse(pos?.chapterNumber ?? '') ?? 1,
                                chapterId: pos?.chapterId,
                              ),
                            ))
                    : (widget.onOpenPlayer == null
                          ? null
                          : () => widget.onOpenPlayer!(
                              PlayerArgs(
                                mediaId: item.id,
                                title: item.title,
                                episode: ep ?? 1,
                                cover: item.cover,
                              ),
                            )),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    color: AnivioColour.accent,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: AnivioIcon(
                      item.manga ? 'book-open' : 'play',
                      size: 17,
                      color: anivioTone(0xFFFFFFFF),
                      filled: true,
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
}
