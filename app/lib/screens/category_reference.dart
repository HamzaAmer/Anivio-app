// Home category page: the full, endless list behind one home
// section's «المزيد» (رائج الآن، الأعلى تقييمًا، أحدث الحلقات,
// الأكثر شعبية, and the same sections on the مانغا/مانهوا/أفلام
// chips). It used to land on Search; now «المزيد» opens the section
// itself, continued.
//
// Design: the approved system only — crimson #E11D48 on #050505
// (AnivioColour), Thmanyah Sans, the home section head's plain icon
// (no-cards), the search screen's 44px round back button, the
// discover/season three-column poster grid (gap 13) built from the
// shared PosterCard, SakuraLoading, and SakuraRefresh pull-to-
// refresh. The floating capsule and Mia are shell chrome over this
// pushed route, exactly as on discover/search.
//
// Data: the same AniList query the home row uses, carried in
// [HomeCategoryArgs] and paged through [BrowseSource] (browse, or
// aired for أحدث الحلقات) until the source truly runs out: a
// catalog page shorter than the page size is the end; the airing
// schedule ends on an empty page (its adult filter can shorten a
// page without ending it, as in EpisodeFeed). Pages dedupe by work
// (episodes by work+episode), a page that dedupes to nothing keeps
// fetching the next one instead of stranding the list, and a failed
// page is a retry footer — never a silent end.
import 'dart:async';

import '../glass/native_glass.dart' show GlassCircleButton;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/app_state.dart' show anilistSource;
import '../data/models.dart';
import '../data/sources/anilist_source.dart' show BrowseSource;
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';
import '../design/sakura_refresh.dart';
import 'nav_args.dart';
import 'real_data_widgets.dart';

class ReferenceCategoryScreen extends StatefulWidget {
  const ReferenceCategoryScreen({
    super.key,
    required this.args,
    this.onBack,
    this.onOpenDetails,
    this.onOpenPlayer,
    this.source,
  });

  /// The section this page continues (title, icon, catalog query).
  final HomeCategoryArgs args;

  /// The round back button returns to home.
  final VoidCallback? onBack;

  /// Poster tap opens that work's details (catalog sections).
  final OpenDetails? onOpenDetails;

  /// Aired-episode card tap opens that episode in the player,
  /// exactly as the home أحدث الحلقات row does.
  final OpenPlayer? onOpenPlayer;

  /// Catalog browsing. Null uses the shared AniList source; tests
  /// inject a fake.
  final BrowseSource? source;

  @override
  State<ReferenceCategoryScreen> createState() =>
      _ReferenceCategoryScreenState();
}

class _ReferenceCategoryScreenState extends State<ReferenceCategoryScreen> {
  /// One catalog page: ten grid rows, so deep scrolling stays a
  /// request every few screens instead of one per row (AniList
  /// rate limits are the real ceiling here).
  static const int _per = 30;

  /// A page that deduped to nothing (the sorted list shifted under
  /// the paging) advances to the next page inside the same load,
  /// capped so a source repeating one page cannot spin requests.
  static const int _maxEmptyPages = 5;

  BrowseSource get _source => widget.source ?? anilistSource;
  HomeCategoryArgs get _args => widget.args;
  bool get _aired => _args.aired;

  final ScrollController _scroll = ScrollController();

  // Growable and appended in place, with persistent identity sets:
  // rebuilding the set and copying the whole list on every page made
  // endless scrolling quadratic in the accumulated count.
  final List<Media> _works = [];
  final List<AiredEpisode> _episodes = [];
  final Set<String> _workIds = {};
  final Set<String> _episodeIds = {};
  int get _count => _aired ? _episodes.length : _works.length;

  int _page = 0;
  bool _busy = false;
  bool _ended = false;

  /// First page failed with nothing to show (full error panel).
  bool _failed = false;
  bool _offline = false;

  /// A later page failed; the loaded grid stays, footer retries.
  bool _moreFailed = false;

  /// Invalidates an in-flight page load when a refresh supersedes it.
  int _gen = 0;

  /// Chained loads while the user sits at the bottom (a fresh page
  /// that still leaves the bottom in reach asks for one more),
  /// capped like home's endless tails and reset on scrolling away.
  int _autoLoads = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    unawaited(_loadFirst());
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  bool get _nearBottom {
    if (!_scroll.hasClients) return false;
    final pos = _scroll.position;
    return pos.pixels >= pos.maxScrollExtent - 800;
  }

  void _onScroll() {
    if (!_nearBottom) {
      _autoLoads = 0;
      return;
    }
    unawaited(_loadMore());
  }

  /// One raw page from the source, plus whether it is the true end.
  Future<({List<Media> works, List<AiredEpisode> episodes, bool ended})>
  _fetchPage(int page) async {
    if (_aired) {
      final episodes = await _source.aired(page: page, per: _per);
      return (
        works: const <Media>[],
        episodes: episodes,
        ended: episodes.isEmpty,
      );
    }
    final works = await _source.browse(
      sort: _args.sort,
      type: _args.type,
      country: _args.country,
      genre: _args.genre,
      format: _args.format,
      page: page,
      per: _per,
    );
    return (
      works: works,
      episodes: const <AiredEpisode>[],
      ended: works.length < _per,
    );
  }

  /// Appends one raw page, deduped against everything shown (and
  /// within the page); returns how many rows were actually new.
  int _append(List<Media> works, List<AiredEpisode> episodes) {
    var fresh = 0;
    if (_aired) {
      for (final e in episodes) {
        if (_episodeIds.add('${e.media.id ?? e.media.name}:${e.episode}')) {
          _episodes.add(e);
          fresh++;
        }
      }
      return fresh;
    }
    for (final m in works) {
      if (_workIds.add('${m.id ?? m.name}')) {
        _works.add(m);
        fresh++;
      }
    }
    return fresh;
  }

  /// Replaces the list with one raw page (first load / refresh),
  /// deduped within the page.
  void _replace(List<Media> works, List<AiredEpisode> episodes) {
    _works.clear();
    _episodes.clear();
    _workIds.clear();
    _episodeIds.clear();
    _append(works, episodes);
  }

  Future<void> _loadFirst() async {
    final gen = ++_gen;
    setState(() {
      _busy = true;
      _failed = false;
      _offline = false;
      _moreFailed = false;
    });
    try {
      final page = await _fetchPage(1);
      if (!mounted || gen != _gen) return;
      setState(() {
        _replace(page.works, page.episodes);
        _page = 1;
        _ended = page.ended;
      });
      _maybeChain();
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _failed = true;
        _offline = rdIsOffline(e);
      });
    } finally {
      if (mounted && gen == _gen) setState(() => _busy = false);
    }
  }

  /// Pull-to-refresh: page 1 refetches while the current grid stays
  /// on screen; only a landed page replaces it. Returns whether
  /// fresh data landed, for the sakura toast.
  Future<bool> _refresh() async {
    final gen = ++_gen;
    setState(() => _busy = true);
    try {
      final page = await _fetchPage(1);
      if (!mounted || gen != _gen) return false;
      setState(() {
        _replace(page.works, page.episodes);
        _page = 1;
        _ended = page.ended;
        _failed = false;
        _offline = false;
        _moreFailed = false;
        _autoLoads = 0;
      });
      return true;
    } catch (_) {
      return false;
    } finally {
      if (mounted && gen == _gen) setState(() => _busy = false);
    }
  }

  Future<void> _loadMore() async {
    if (_busy || _ended || _failed || _moreFailed || _count == 0) return;
    final gen = _gen;
    setState(() => _busy = true);
    try {
      var fresh = 0;
      for (var attempt = 0; attempt < _maxEmptyPages && fresh == 0; attempt++) {
        final page = await _fetchPage(_page + 1);
        if (!mounted || gen != _gen) return;
        _page++;
        _ended = page.ended;
        fresh = _append(page.works, page.episodes);
        if (_ended) break;
      }
      if (mounted) setState(() {});
      _maybeChain();
    } catch (_) {
      if (mounted && gen == _gen) setState(() => _moreFailed = true);
    } finally {
      if (mounted && gen == _gen) setState(() => _busy = false);
    }
  }

  /// A landed page that still leaves the bottom in reach (short
  /// grid, tall screen) asks for the next one without waiting for a
  /// scroll that may have nowhere to go.
  void _maybeChain() {
    if (!mounted || _ended || _moreFailed || _count == 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _busy || _ended || _moreFailed) return;
      if (_nearBottom && _autoLoads < 3) {
        _autoLoads++;
        unawaited(_loadMore());
      }
    });
  }

  void _retryMore() {
    setState(() => _moreFailed = false);
    unawaited(_loadMore());
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: SafeArea(
          bottom: false,
          child: SakuraRefresh(
            onRefresh: _refresh,
            child: CustomScrollView(
              controller: _scroll,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 0),
                  sliver: SliverToBoxAdapter(child: _head()),
                ),
                ..._bodySlivers(context),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 108),
                  sliver: SliverToBoxAdapter(child: _footer()),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _bodySlivers(BuildContext context) {
    if (_failed && _count == 0) {
      return [
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          sliver: SliverToBoxAdapter(
            child: StatePanel.error(
              onRetry: () => unawaited(_loadFirst()),
              offline: _offline,
            ),
          ),
        ),
      ];
    }
    if (_count == 0 && _busy) {
      return const [
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: 18),
          sliver: SliverToBoxAdapter(
            child: SakuraLoading(
              size: 76,
              minHeight: 420,
              label: 'جارٍ التحميل…',
            ),
          ),
        ),
      ];
    }
    if (_count == 0) {
      return const [
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: 18),
          sliver: SliverToBoxAdapter(
            child: StatePanel(
              icon: 'search-x',
              title: 'لا أعمال هنا بعد',
              body: 'المصدر ما رجّع شيء لهذا التصنيف توا.',
            ),
          ),
        ),
      ];
    }
    // Three-column poster grid, gap 13 (discover/season), lazily
    // built so scrolling hundreds of works never builds them all.
    final width = MediaQuery.sizeOf(context).width;
    final cellW = (width - 36 - 26) / 3;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    // PosterCard: 2:3 cover, then title (14/1.15) and line (12/1.1)
    // under a 6px gap; aired cards add the episode line (11.5).
    final cellH =
        cellW * 1.5 +
        6 +
        (14 * 1.15 + 12 * 1.1) * textScale +
        (_aired ? 2 + 11.5 * 1.35 * textScale : 0) +
        2;
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        sliver: SliverGrid.builder(
          itemCount: _count,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 13,
            mainAxisSpacing: 13,
            mainAxisExtent: cellH,
          ),
          itemBuilder: (_, i) => _aired
              ? _episodeCard(_episodes[i], cellW)
              : _workCard(_works[i], cellW),
        ),
      ),
    ];
  }

  Widget _workCard(Media work, double cellW) {
    return PosterCard(
      media: work,
      width: cellW,
      onTap: widget.onOpenDetails == null
          ? null
          : () => widget.onOpenDetails!(DetailsArgs.fromMedia(work)),
    );
  }

  /// One aired episode: the home row's card and its
  /// «الحلقة N · من …» line, opening that episode in the player.
  Widget _episodeCard(AiredEpisode aired, double cellW) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        PosterCard(
          media: aired.media,
          width: cellW,
          onTap: widget.onOpenPlayer == null
              ? null
              : () => widget.onOpenPlayer!(
                  PlayerArgs(
                    mediaId: aired.media.id,
                    title: aired.media.name,
                    episode: aired.episode,
                    cover: aired.media.cover,
                    altTitles: aired.media.altTitles,
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 2, right: 2),
          child: Text(
            'الحلقة ${aired.episode} · ${relativeTimeAr(aired.at)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s11_5,
              fontWeight: FontWeight.w700,
              color: AnivioColour.accent2,
            ),
          ),
        ),
      ],
    );
  }

  /// Loading / retry / truly-ended row under the grid, in the home
  /// endless tails' own words.
  Widget _footer() {
    if (_count == 0) return const SizedBox.shrink();
    if (_moreFailed) {
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: StatePanel.error(onRetry: _retryMore),
      );
    }
    if (_busy) {
      return const Padding(
        padding: EdgeInsets.only(top: 24),
        child: Center(
          child: SakuraLoading.inline(size: 24, label: 'جارٍ تحميل المزيد…'),
        ),
      );
    }
    if (_ended) {
      return Padding(
        padding: const EdgeInsets.only(top: 24),
        child: Text(
          _aired ? 'وصلت لآخر الحلقات المتاحة' : 'وصلت لآخر الأعمال المتاحة',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s13_5,
            fontWeight: FontWeight.w700,
            color: AnivioColour.muted,
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  /// Back circle (the search topbar's 44px button circle), then the
  /// home section head itself, unboxed (no-cards): the section's plain
  /// accent2 icon, its title, and the chip it came from under it.
  Widget _head() {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          GlassCircleButton(
            onTap: widget.onBack,
            symbol: 'chevron.right',
            label: 'رجوع',
            fallback: AnivioPressable(
              key: const ValueKey('category-back'),
              onTap: widget.onBack,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: rdSurface,
                  shape: BoxShape.circle,
                  border: Border.all(color: rdSurfaceBorder),
                ),
                child: Center(
                  child: AnivioIcon(
                    'chevron-right',
                    size: 20,
                    color: AnivioColour.ink,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 34,
            height: 34,
            child: Center(
              child: AnivioIcon(
                _args.icon,
                size: 18,
                color: AnivioColour.accent2,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _args.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s19,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                if (_args.subtitle != null)
                  Text(
                    _args.subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s13,
                      color: AnivioColour.muted,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
