import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' show CircularProgressIndicator;
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart'
    show TextField, InputDecoration, LinearProgressIndicator;

import '../data/app_state.dart';
import '../design/anivio_sheet.dart';
import '../data/continuation.dart';
import '../data/progress_marking.dart';
import '../data/reading_progress.dart';
import '../data/typed_models.dart';
import '../l10n/strings.dart';
import '../theme/app_theme.dart';

/// Reader: vertical page strip with top bar and a bottom chapter bar.
///
/// Redesign (feature/reader-redesign): pages read as paper cards on a
/// near-black ground instead of a flat black strip; each page shows its own
/// load progress and a retry button when it fails; a crimson progress line
/// and a live "page X of Y" counter track reading; tapping a page hides the
/// chrome for immersive reading; the chapter ends with a card offering the
/// next chapter / chapter list instead of a bare credit line.
class ReaderScreen extends StatefulWidget {
  const ReaderScreen({
    super.key,
    required this.m,
    required this.onBack,
    this.startChapter,
  });
  final Media m;
  final VoidCallback onBack;

  /// Chapter number to open at (anime → manga continuation). When set it
  /// wins over the saved reading position; otherwise the reader resumes
  /// where the user stopped, as before.
  final String? startChapter;
  @override
  State<ReaderScreen> createState() => _ReaderScreenState();
}

/// Chapter number the next reader opens at, set by the continuation card.
/// The reader consumes (and clears) it on load, so the shell needs no change.
final readerStartChapter = ValueNotifier<String?>(null);

class _ReaderScreenState extends State<ReaderScreen> {
  Media get m => widget.m;
  VoidCallback get onBack => widget.onBack;
  List<Chapter>? _ch; // null while loading
  int _i = 0;
  List<ChapterPage>? _pages; // null while loading a chapter
  String _lang = 'ar'; // language the loaded chapters are actually in
  // Chapters per language of the loaded list ('ar'/'en'); more than one
  // key means the list merges languages (see _lang == 'mixed').
  Map<String, int> _langCounts = const {};
  // Picker language filter: 'all', 'ar' or 'en'. Only shown when mixed.
  String _chLang = 'all';
  final _scroll = ScrollController();
  double _resume = 0; // saved scroll fraction to restore once pages are shown
  // Chapter picker state (additive; the picker only reads [_ch] and calls [_open]).
  bool _picker = false;
  String _pickerQuery = '';
  int _chRange = -1; // -1 = all, else first chapter number of the 50-range
  final _chSearch = TextEditingController();
  // Redesign state: immersive chrome + live reading progress. Kept in
  // ValueNotifiers so scroll updates repaint only the progress line and the
  // page counter, not the whole page strip.
  bool _chrome = true;
  final _progress = ValueNotifier<double>(0);
  final Set<String> _markedRead = {};
  final _page = ValueNotifier<int>(1);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _save();
    _chSearch.dispose();
    _scroll.dispose();
    _progress.dispose();
    _page.dispose();
    super.dispose();
  }

  DateTime _lastSave = DateTime(2000);
  void _saveSoon() {
    if (DateTime.now().difference(_lastSave) > const Duration(seconds: 2))
      _save();
  }

  void _save() {
    final id = m.id, ch = _ch;
    if (id == null ||
        ch == null ||
        ch.isEmpty ||
        _pages == null ||
        !_scroll.hasClients)
      return;
    _lastSave = DateTime.now();
    final max = _scroll.position.maxScrollExtent;
    readingProgress.save(
      id,
      ReadingPosition(
        ch[_i].id,
        ch[_i].number,
        max <= 0 ? 0 : _scroll.offset / max,
      ),
    );
  }

  /// Scroll listener: throttled save + live progress / current-page updates.
  void _onScroll() {
    _saveSoon();
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    final max = pos.maxScrollExtent;
    final f = max <= 0 ? 0.0 : (pos.pixels / max).clamp(0.0, 1.0);
    if ((f - _progress.value).abs() > 0.005) _progress.value = f;
    // Mark exactly this chapter read at 90% scrolled; opening or
    // half-reading it marks nothing (see progress_marking.dart).
    final ch = _ch;
    if (ch != null && ch.isNotEmpty && f >= chapterCompletionThreshold) {
      if (_markedRead.add(ch[_i].id)) {
        recordProgress(
          m,
          manga: true,
          position: ch[_i].number,
          chapterId: ch[_i].id,
          completed: true,
        );
      }
    }
    final total = _pages?.length ?? 0;
    if (total > 0) {
      final p = (f * total).floor().clamp(0, total - 1) + 1;
      if (_page.value != p) _page.value = p;
    }
  }

  bool _err = false;

  Future<void> _load() async {
    try {
      final ch = await mangaRepo.chaptersFor(m.name);
      if (!mounted) return;
      final lang = mangaRepo.lastChaptersLang;
      setState(() {
        _ch = ch;
        _lang = lang;
        _langCounts = mangaRepo.lastChapterLangCounts;
        _chLang = 'all';
      });
      if (ch.isEmpty) return;
      var start = 0;
      final id = m.id;
      // Continuation deep-link (from the detail card or the player): open at
      // the offered chapter. It wins over the saved position; the notifier
      // is consumed once so a later open resumes normally.
      final requested = widget.startChapter ?? readerStartChapter.value;
      readerStartChapter.value = null;
      if (requested != null) {
        start = resolveStartChapter(ch, requested);
      } else {
        final saved = id == null ? null : await readingProgress.load(id);
        if (saved != null) {
          final k = ch.indexWhere((c) => c.id == saved.chapterId);
          if (k >= 0) {
            start = k;
            _resume = saved.scrollFraction;
          }
        }
      }
      _open(start);
    } catch (_) {
      if (mounted) setState(() => _err = true);
    }
  }

  Future<void> _open(int i, {bool keepResume = false}) async {
    if (!keepResume && _pages != null) {
      _save();
      _resume = 0;
    }
    setState(() {
      _i = i;
      _pages = null;
      _progress.value = 0;
      _page.value = 1;
    });
    // A fresh chapter starts at the top; without this the strip keeps the
    // previous chapter's scroll offset once the new pages load.
    if (!keepResume) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    recordProgress(
      m,
      manga: true,
      position: _ch![i].number,
      chapterId: _ch![i].id,
    );
    try {
      final p = await mangaRepo.pages(_ch![i].id);
      if (mounted && _i == i) {
        setState(() => _pages = p);
        final f = _resume;
        _resume = 0;
        if (f > 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _scroll.hasClients)
              _scroll.jumpTo(_scroll.position.maxScrollExtent * f);
          });
        }
      }
    } catch (_) {
      if (mounted && _i == i) setState(() => _pages = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    const white = Color(0xFFFFFFFF);
    final hasPages =
        _ch != null && _ch!.isNotEmpty && _pages != null && _pages!.isNotEmpty;
    return ColoredBox(
      color: AppColors.darkBg,
      child: Stack(
        children: [
          GestureDetector(
            onTap: () => setState(() => _chrome = !_chrome),
            behavior: HitTestBehavior.translucent,
            child: ListView(
              controller: _scroll,
              padding: EdgeInsets.fromLTRB(
                0,
                MediaQuery.paddingOf(context).top + 72,
                0,
                132,
              ),
              children: _err
                  ? [
                      _ErrorBlock(
                        text: s.t('chError'),
                        actionLabel: s.t('retry'),
                        onAction: () {
                          setState(() => _err = false);
                          _load();
                        },
                      ),
                    ]
                  : _ch == null
                  ? [_LoadingBlock(text: s.t('loadingCh'))]
                  : _ch!.isEmpty
                  ? [_Note(s.t('noChapters'))]
                  : _pages == null
                  ? [_LoadingBlock(text: s.t('loadingPages'))]
                  : _pages!.isEmpty
                  ? [
                      _ErrorBlock(
                        text: s.t('chError'),
                        actionLabel: s.t('retryChapter'),
                        onAction: () => _open(_i, keepResume: true),
                      ),
                    ]
                  : [
                      if (_lang == 'en') _langNote(s),
                      if (_lang == 'mixed') _langNote(s, mixed: true),
                      for (var pi = 0; pi < _pages!.length; pi++)
                        _ReaderPage(
                          u: _pages![pi],
                          index: pi,
                          total: _pages!.length,
                          s: s,
                        ),
                      _EndCard(
                        s: s,
                        chapterNumber: _ch![_i].number,
                        hasNext: _i + 1 < _ch!.length,
                        onNext: () => _open(_i + 1),
                        onList: () => setState(() => _picker = true),
                      ),
                      if (s.t('credit').isNotEmpty) _Note(s.t('credit')),
                    ],
            ),
          ),
          // Reading progress: a crimson line pinned to the top edge. It stays
          // visible even when the chrome is hidden, so progress is never lost.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SizedBox(
              height: 3 + MediaQuery.paddingOf(context).top,
              child: Align(
                alignment: AlignmentDirectional.bottomStart,
                child: ValueListenableBuilder<double>(
                  valueListenable: _progress,
                  builder: (_, f, __) => FractionallySizedBox(
                    widthFactor: f.clamp(0.0, 1.0),
                    child: Container(height: 3, color: AppColors.crimson),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AnimatedOpacity(
              opacity: _chrome ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !_chrome,
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    MediaQuery.paddingOf(context).top + 8,
                    16,
                    12,
                  ),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF050505), Color(0x00050505)],
                    ),
                  ),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: onBack,
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: const BoxDecoration(
                            color: Color(0x33FFFFFF),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: SvgPicture.asset(
                            rtl
                                ? 'assets/hero/chevron-right-o.svg'
                                : 'assets/hero/chevron-left-o.svg',
                            width: 20,
                            height: 20,
                            colorFilter: const ColorFilter.mode(
                              white,
                              BlendMode.srcIn,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              m.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            // "الفصل 12 · صفحة 3 / 41": the numbers stay left to
                            // right so the page counter never swaps.
                            ValueListenableBuilder<int>(
                              valueListenable: _page,
                              builder: (_, p, __) => Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      _ch != null && _ch!.isNotEmpty
                                          ? '${s.t('chapter')} ${_ch![_i].number}'
                                          : s.t('credit'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0x99FFFFFF),
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  if (hasPages) ...[
                                    Text(
                                      ' · ${s.t('page')} ',
                                      style: const TextStyle(
                                        color: Color(0x99FFFFFF),
                                        fontSize: 13,
                                      ),
                                    ),
                                    Directionality(
                                      textDirection: TextDirection.ltr,
                                      child: Text(
                                        '$p / ${_pages!.length}',
                                        style: const TextStyle(
                                          color: Color(0x99FFFFFF),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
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
          ),
          // Page strip from his prototype: "صفحة N / M", a progress bar and the
          // percentage, floating just above the chapter bar.
          if (hasPages)
            Positioned(
              left: 20,
              right: 20,
              bottom: 92 + MediaQuery.paddingOf(context).bottom,
              child: AnimatedOpacity(
                opacity: _chrome ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: IgnorePointer(
                  ignoring: !_chrome,
                  child: Container(
                    height: 40,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: const Color(0xE61C1C22),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0x1FFFFFFF)),
                    ),
                    child: Row(
                      children: [
                        Text(
                          s.t('page'),
                          style: const TextStyle(
                            color: white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 5),
                        // "3 / 41" stays left to right so the numbers never swap.
                        ValueListenableBuilder<int>(
                          valueListenable: _page,
                          builder: (_, p, __) => Directionality(
                            textDirection: TextDirection.ltr,
                            child: Text(
                              '$p / ${_pages!.length}',
                              style: const TextStyle(
                                color: white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ValueListenableBuilder<double>(
                            valueListenable: _progress,
                            builder: (_, f, __) => ClipRRect(
                              borderRadius: BorderRadius.circular(99),
                              child: LinearProgressIndicator(
                                value: f.clamp(0.0, 1.0),
                                minHeight: 4,
                                backgroundColor: const Color(0x33FFFFFF),
                                valueColor: const AlwaysStoppedAnimation(
                                  AppColors.crimson,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        ValueListenableBuilder<double>(
                          valueListenable: _progress,
                          builder: (_, f, __) => Text(
                            '${(f.clamp(0.0, 1.0) * 100).round()}%',
                            style: const TextStyle(
                              color: Color(0xB3FFFFFF),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: 20,
            right: 20,
            bottom: 28 + MediaQuery.paddingOf(context).bottom,
            child: AnimatedOpacity(
              opacity: _chrome ? 1 : 0,
              duration: const Duration(milliseconds: 200),
              child: IgnorePointer(
                ignoring: !_chrome,
                child: Container(
                  height: 56,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xE61C1C22),
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                  ),
                  child: Row(
                    children: [
                      _BarButton(
                        label: s.t('prevCh'),
                        icon: rtl
                            ? 'assets/hero/chevron-right-o.svg'
                            : 'assets/hero/chevron-left-o.svg',
                        enabled: _ch != null && _i > 0,
                        onTap: () => _open(_i - 1),
                      ),
                      const Spacer(),
                      if (_ch != null && _ch!.isNotEmpty)
                        GestureDetector(
                          onTap: () => setState(() => _picker = true),
                          child: Container(
                            height: 48,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: const Color(0x26FFFFFF),
                              borderRadius: BorderRadius.circular(24),
                            ),
                            child: Text(
                              '${s.t('chapter')} ${_ch![_i].number}',
                              style: const TextStyle(
                                color: white,
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ),
                      const Spacer(),
                      _BarButton(
                        label: s.t('next'),
                        icon: rtl
                            ? 'assets/hero/chevron-left-o.svg'
                            : 'assets/hero/chevron-right-o.svg',
                        filled: true,
                        enabled: _ch != null && _i + 1 < _ch!.length,
                        onTap: () => _open(_i + 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_picker && _ch != null) _chapterSheet(s),
        ],
      ),
    );
  }

  /// One-line note shown when the chapters on screen are in English because
  /// no Arabic translation exists for this title on the sources — or, when
  /// [mixed], when the list merges Arabic and English because neither
  /// language covers the whole series alone.
  Widget _langNote(Strings s, {bool mixed = false}) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
    child: Text(
      s.t(mixed ? 'chaptersMixed' : 'chaptersInEnglish'),
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: Color(0x99FFFFFF),
        fontSize: 13,
        height: 1.5,
      ),
    ),
  );

  /// Lowest and highest chapter numbers in [chapters], as whole numbers
  /// (floored/ceiled so a decimal chapter still lands in its range).
  /// Falls back to 1..1 for an empty or non-numeric list.
  static (int, int) _chapterNumberRange(List<Chapter> chapters) {
    var lo = double.infinity;
    var hi = double.negativeInfinity;
    for (final c in chapters) {
      final n = double.tryParse(c.number);
      if (n == null) continue;
      if (n < lo) lo = n;
      if (n > hi) hi = n;
    }
    if (lo.isInfinite || hi.isInfinite) return (1, 1);
    return (lo.floor(), hi.ceil());
  }

  /// Chapter picker overlay: search + range chips + chapter list, the same
  /// pattern as the player's episode sheet. Additive: it only reads [_ch]
  /// and jumps via [_open].
  Widget _chapterSheet(Strings s) {
    final q = _pickerQuery.trim();
    final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
    final all = [for (var k = 0; k < _ch!.length; k++) k];
    var filtered = q.isEmpty
        ? all
        : [
            for (final k in all)
              if (digits.isNotEmpty
                  ? _ch![k].number.contains(digits)
                  : _ch![k].title.contains(q))
                k,
          ];
    if (_chLang != 'all') {
      filtered = [
        for (final k in filtered)
          if (_ch![k].language == _chLang) k,
      ];
    }
    if (_chRange >= 0) {
      // Decimal chapters (e.g. 205.2) belong to the range their number
      // falls in; int.tryParse('205.2') is null, so the old int parse
      // dropped them from every range.
      filtered = [
        for (final k in filtered)
          if ((double.tryParse(_ch![k].number) ?? -1) >= _chRange &&
              (double.tryParse(_ch![k].number) ?? -1) < _chRange + 50)
            k,
      ];
    }
    final total = _ch!.length;
    // Range chips step through chapter NUMBERS, not list positions: the
    // old 1..total ranges were empty for titles whose chapters start late
    // (One Piece Arabic starts at 682), so every chip showed "no
    // chapters". Ranges start at the lowest chapter number present.
    final _minMax = _chapterNumberRange(_ch!);
    final minNum = _minMax.$1;
    final maxNum = _minMax.$2;
    final starts = <int>[];
    for (var st = minNum; st <= maxNum; st += 50) {
      starts.add(st);
    }
    const white = Color(0xFFFFFFFF);
    return AnivioSheetLayer(
      onDismiss: () => setState(() => _picker = false),
      scrimColor: const Color(0x99000000),
      child: Container(
        height: MediaQuery.sizeOf(context).height * .7,
        padding: EdgeInsets.fromLTRB(
          18,
          12,
          18,
          18 + MediaQuery.paddingOf(context).bottom,
        ),
        decoration: const BoxDecoration(
          color: Color(0xFF1C1C22),
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0x33FFFFFF),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${s.t('chapters')} · $total',
                    style: const TextStyle(
                      color: white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(() => _picker = false),
                  child: Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    child: const Text(
                      '✕',
                      style: TextStyle(color: white, fontSize: 20),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0x26FFFFFF),
                borderRadius: BorderRadius.circular(14),
              ),
              alignment: Alignment.center,
              child: TextField(
                controller: _chSearch,
                onChanged: (v) => setState(() => _pickerQuery = v),
                style: const TextStyle(color: white, fontSize: 15),
                cursorColor: AppColors.crimson,
                decoration: InputDecoration.collapsed(
                  hintText: s.t('searchChapters'),
                  hintStyle: const TextStyle(
                    color: Color(0x99FFFFFF),
                    fontSize: 15,
                  ),
                ),
              ),
            ),
            if (_langCounts.length > 1) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _rangeChip(
                    s.t('all'),
                    _chLang == 'all',
                    () => setState(() => _chLang = 'all'),
                  ),
                  if ((_langCounts['ar'] ?? 0) > 0)
                    _rangeChip(
                      '${s.t('langArabic')} · ${_langCounts['ar']}',
                      _chLang == 'ar',
                      () => setState(() => _chLang = 'ar'),
                    ),
                  if ((_langCounts['en'] ?? 0) > 0)
                    _rangeChip(
                      '${s.t('langEnglish')} · ${_langCounts['en']}',
                      _chLang == 'en',
                      () => setState(() => _chLang = 'en'),
                    ),
                ],
              ),
            ],
            if (starts.length > 1) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  // No separate "all" chip here: tapping the active range
                  // clears it (the language row above already has الكل).
                  for (final st in starts)
                    _rangeChip(
                      '$st–${st + 49 > maxNum ? maxNum : st + 49}',
                      _chRange == st,
                      () => setState(() => _chRange = _chRange == st ? -1 : st),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Text(
                        s.t('noChaptersFound'),
                        style: const TextStyle(
                          color: Color(0x99FFFFFF),
                          fontSize: 14,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (_, j) {
                        final k = filtered[j];
                        final cur = k == _i;
                        return GestureDetector(
                          onTap: () {
                            setState(() => _picker = false);
                            _open(k);
                          },
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: cur
                                  ? const Color(0x26E11D48)
                                  : const Color(0x14FFFFFF),
                              borderRadius: BorderRadius.circular(14),
                              border: cur
                                  ? Border.all(color: AppColors.crimson)
                                  : null,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: cur
                                        ? AppColors.crimson
                                        : const Color(0x26FFFFFF),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    _ch![k].number,
                                    style: const TextStyle(
                                      color: white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _ch![k].title.isEmpty
                                        ? '${s.t('chapter')} ${_ch![k].number}'
                                        : _ch![k].title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                // Language badge, only when the list mixes
                                // languages: it is the only thing telling the
                                // user which chapters are Arabic and which
                                // are English.
                                if (_langCounts.length > 1 &&
                                    _ch![k].language.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsetsDirectional.only(
                                      start: 8,
                                      end: 6,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0x26E11D48),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      _ch![k].language == 'ar'
                                          ? s.t('langArabic')
                                          : s.t('langEnglish'),
                                      style: const TextStyle(
                                        color: AppColors.crimsonLight,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                if (cur)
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
            ),
          ],
        ),
      ),
    );
  }

  Widget _rangeChip(String label, bool on, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? AppColors.crimson : const Color(0x26FFFFFF),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Color(0xFFFFFFFF),
              fontWeight: FontWeight.w700,
              fontSize: 13,
            ),
          ),
        ),
      );
}

/// Prev/next button in the bottom chapter bar: icon + label, crimson-filled
/// for the primary (next) action, dimmed when disabled.
class _BarButton extends StatelessWidget {
  const _BarButton({
    required this.label,
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.filled = false,
  });
  final String label;
  final String icon;
  final bool enabled;
  final VoidCallback onTap;
  final bool filled;
  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    final color = enabled ? white : const Color(0x55FFFFFF);
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Container(
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: filled
            ? BoxDecoration(
                color: AppColors.crimson,
                borderRadius: BorderRadius.circular(24),
              )
            : null,
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SvgPicture.asset(
              icon,
              width: 16,
              height: 16,
              colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(32),
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: const TextStyle(
        color: Color(0x99FFFFFF),
        fontSize: 14,
        height: 1.5,
      ),
    ),
  );
}

/// Full-width loading state: spinner + label, in the same card shape as a
/// page, so the strip doesn't flash a bare dark box while a chapter loads.
class _LoadingBlock extends StatelessWidget {
  const _LoadingBlock({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Container(
      height: 320,
      decoration: BoxDecoration(
        color: const Color(0xFF141419),
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(
            color: AppColors.crimson,
            strokeWidth: 2.5,
          ),
          const SizedBox(height: 16),
          Text(
            text,
            style: const TextStyle(color: Color(0x99FFFFFF), fontSize: 14),
          ),
        ],
      ),
    ),
  );
}

/// Full-width error state with a retry button: used when the chapter list
/// fails to load, and when a chapter's pages fail to load.
class _ErrorBlock extends StatelessWidget {
  const _ErrorBlock({
    required this.text,
    required this.actionLabel,
    required this.onAction,
  });
  final String text;
  final String actionLabel;
  final VoidCallback onAction;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    child: Container(
      height: 320,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF141419),
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: const BoxDecoration(
              color: Color(0x26E11D48),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: const Text(
              '!',
              style: TextStyle(
                color: AppColors.crimsonLight,
                fontSize: 28,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFFFFFFF),
              fontSize: 15,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: onAction,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.crimson,
                borderRadius: BorderRadius.circular(22),
              ),
              child: Text(
                actionLabel,
                style: const TextStyle(
                  color: Color(0xFFFFFFFF),
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// End-of-chapter card: confirms the chapter is finished and offers the
/// next chapter or the chapter list, instead of ending on a bare credit line.
class _EndCard extends StatelessWidget {
  const _EndCard({
    required this.s,
    required this.chapterNumber,
    required this.hasNext,
    required this.onNext,
    required this.onList,
  });
  final Strings s;
  final String chapterNumber;
  final bool hasNext;
  final VoidCallback onNext;
  final VoidCallback onList;
  @override
  Widget build(BuildContext context) {
    const white = Color(0xFFFFFFFF);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1C22),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x33E11D48)),
      ),
      child: Column(
        children: [
          const Text(
            '✓',
            style: TextStyle(
              color: AppColors.crimson,
              fontSize: 26,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${s.t('endOfChapter')} $chapterNumber',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              if (hasNext)
                Expanded(
                  child: GestureDetector(
                    onTap: onNext,
                    child: Container(
                      height: 48,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.crimson,
                        borderRadius: BorderRadius.circular(24),
                      ),
                      child: Text(
                        s.t('next'),
                        style: const TextStyle(
                          color: white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              if (hasNext) const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  onTap: onList,
                  child: Container(
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.crimson),
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Text(
                      s.t('chapterList'),
                      style: const TextStyle(
                        color: AppColors.crimsonLight,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One reader page, framed as a paper card on the dark ground: rounded
/// corners, a hairline border and a small gutter so pages read as pages.
/// Shows its own load progress (page N of M + percent) and a retry button
/// when it fails, instead of a bare dark box or an empty gap. Retrying
/// bumps [_nonce], which re-keys the image and reloads it.
class _ReaderPage extends StatefulWidget {
  const _ReaderPage({
    required this.u,
    required this.index,
    required this.total,
    required this.s,
  });
  final ChapterPage u;
  final int index, total;
  final Strings s;
  @override
  State<_ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<_ReaderPage> {
  int _nonce = 0;
  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final i = widget.index;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF141419),
            border: Border.all(color: const Color(0x14FFFFFF)),
          ),
          child: Image(
            image: ResizeImage(
              CachedNetworkImageProvider(
                widget.u.url,
                headers: widget.u.headers.isEmpty ? null : widget.u.headers,
              ),
              width: 1200,
            ),
            key: ValueKey('p$i-$_nonce'),
            fit: BoxFit.fitWidth,
            loadingBuilder: (_, c, p) {
              if (p == null) return c;
              final total = p.expectedTotalBytes;
              final frac = total == null || total <= 0
                  ? null
                  : p.cumulativeBytesLoaded / total;
              return AspectRatio(
                aspectRatio: 2 / 3,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(
                        color: AppColors.crimson,
                        strokeWidth: 2.5,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '${s.t('page')} ${i + 1} / ${widget.total}',
                        style: const TextStyle(
                          color: Color(0xFFFFFFFF),
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: 180,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: Stack(
                            children: [
                              Container(
                                height: 5,
                                color: const Color(0x26FFFFFF),
                              ),
                              FractionallySizedBox(
                                alignment: AlignmentDirectional.centerStart,
                                widthFactor: (frac ?? 0).clamp(0.0, 1.0),
                                child: Container(
                                  height: 5,
                                  color: AppColors.crimson,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (frac != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          '${(frac * 100).round()}%',
                          style: const TextStyle(
                            color: Color(0x99FFFFFF),
                            fontSize: 12,
                          ),
                        ),
                      ] else ...[
                        const SizedBox(height: 8),
                        Text(
                          s.t('loading'),
                          style: const TextStyle(
                            color: Color(0x99FFFFFF),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
            errorBuilder: (_, _, _) => AspectRatio(
              aspectRatio: 2 / 3,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 56,
                      height: 56,
                      decoration: const BoxDecoration(
                        color: Color(0x26E11D48),
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        '!',
                        style: TextStyle(
                          color: AppColors.crimsonLight,
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '${s.t('pageFailed')} (${s.t('page')} ${i + 1})',
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.t('otherPagesOk'),
                      style: const TextStyle(
                        color: Color(0x99FFFFFF),
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 16),
                    GestureDetector(
                      onTap: () => setState(() => _nonce++),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.crimson,
                          borderRadius: BorderRadius.circular(22),
                        ),
                        child: Text(
                          s.t('retry'),
                          style: const TextStyle(
                            color: Color(0xFFFFFFFF),
                            fontWeight: FontWeight.w700,
                            fontSize: 14,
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
    );
  }
}
