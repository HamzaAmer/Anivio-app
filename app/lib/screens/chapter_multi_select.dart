// Chapter multi-select UI (PR3, approved anivio-chapter-select-preview),
// shared by the details chapter list and the reader's chapter
// dropdown so both surfaces behave identically: long-press enters
// selection, taps toggle, the bar offers all / range / invert /
// unread-only plus bulk mark read/unread (with undo), bulk download
// through the real download engine (queue sheet with real progress
// and cancel), bulk chapter bookmarks, and bulk delete of downloaded
// chapters behind the existing Hold-to-confirm. Anivio identity:
// crimson #E11D48 on near-black #050505, Thmanyah Arabic RTL, no
// source name or URL anywhere, every count the real count.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputDecoration, Material, OutlineInputBorder, TextField;

import '../data/downloads/download_engine.dart';
import '../data/models.dart';
import '../data/typed_models.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_sheet.dart' show AnivioSheetGlass, anivioSheetFill;
import '../design/hold_confirm.dart';
import '../glass/native_glass.dart';

abstract final class _C {
  static const crimson = Color(0xFFE11D48);
  // Crimson text: the bright dark-mode tint washes on white.
  static Color get crimson2 =>
      anivioLightMode ? crimson : const Color(0xFFFB2C5D);
  // Theme-aware: light appearance gets a white surface with ink
  // text (the device bug was a black panel on the light theme);
  // dark keeps the approved near-black.
  static Color get bar =>
      anivioLightMode ? const Color(0xF7FFFFFF) : const Color(0xF20C0C10);
  static Color get line =>
      anivioLightMode ? const Color(0xFFE3D8DE) : const Color(0x24FFFFFF);
  static Color get chip =>
      anivioLightMode ? const Color(0xFFF3EEF1) : const Color(0x14FFFFFF);
  static Color get txt =>
      anivioLightMode ? const Color(0xFF15151B) : const Color(0xFFF5F5F7);
  static Color get muted =>
      anivioLightMode ? const Color(0xFF5D545F) : const Color(0xFFA1A1AA);
  static Color get faint =>
      anivioLightMode ? const Color(0xFF948C96) : const Color(0xFF71717A);
}

/// Where one chapter stands with the download engine.
enum ChapterDownloadState { none, queued, active, completed, failed }

/// The engine item for one chapter of this work, wherever it sits.
DownloadItem? chapterDownloadItem(
  DownloadEngine engine,
  String title,
  num chapter, {
  int? mediaId,
}) {
  for (final item in [
    ...engine.active,
    ...engine.queued,
    ...engine.completed,
  ]) {
    if (downloadMatches(
      item,
      DownloadKind.chapter,
      title,
      chapter,
      mediaId: mediaId,
    )) {
      return item;
    }
  }
  return null;
}

ChapterDownloadState chapterDownloadState(
  DownloadEngine engine,
  String title,
  num chapter, {
  int? mediaId,
}) {
  final item = chapterDownloadItem(engine, title, chapter, mediaId: mediaId);
  if (item == null) return ChapterDownloadState.none;
  if (engine.completed.contains(item)) return ChapterDownloadState.completed;
  if (engine.queued.contains(item)) return ChapterDownloadState.queued;
  return item.failed
      ? ChapterDownloadState.failed
      : ChapterDownloadState.active;
}

/// Download state per chapter number for one work, resolved in a
/// single pass over the engine lists — chapter rows read this map
/// instead of scanning every download per row (a 1200-chapter list
/// must not multiply by the downloads count on every build).
Map<num, ChapterDownloadState> chapterDownloadStates(
  DownloadEngine engine,
  String title, {
  int? mediaId,
}) {
  final states = <num, ChapterDownloadState>{};
  void collect(List<DownloadItem> items, ChapterDownloadState state) {
    for (final item in items) {
      if (item.kind != DownloadKind.chapter) continue;
      final sameWork = (mediaId != null && item.mediaId != null)
          ? item.mediaId == mediaId
          : item.title == title;
      if (sameWork) states[item.unit] = state;
    }
  }

  collect(engine.queued, ChapterDownloadState.queued);
  for (final item in engine.active) {
    collect([
      item,
    ], item.failed ? ChapterDownloadState.failed : ChapterDownloadState.active);
  }
  collect(engine.completed, ChapterDownloadState.completed);
  return states;
}

/// Outcome of one bulk-download run, for the honest toast line.
class BulkDownloadResult {
  const BulkDownloadResult({
    required this.queued,
    required this.already,
    required this.failed,
    required this.remaining,
  });

  /// Chapters newly queued (or failed ones retried).
  final int queued;

  /// Chapters already downloaded / queued / downloading — skipped,
  /// never re-fetched or double-queued.
  final int already;

  /// Chapters whose page list could not be fetched or came back
  /// empty — counted, never silently dropped.
  final int failed;

  /// Chapters never attempted because preparing was cancelled.
  final int remaining;
}

/// Feeds selected chapters into the real [DownloadEngine] one page
/// list at a time (the engine itself downloads its slots in
/// parallel; fetching hundreds of page lists at once would hammer
/// the backend for no gain). Preparing can be cancelled between
/// chapters; chapters already queued keep downloading in the engine
/// and are cancellable from the queue sheet.
class BulkChapterDownloader extends ChangeNotifier {
  bool _preparing = false;
  bool _cancelled = false;
  bool _disposed = false;
  int _total = 0;
  int _done = 0;

  bool get preparing => _preparing;
  int get total => _total;
  int get done => _done;

  void cancelPreparing() {
    if (_preparing) _cancelled = true;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    // Leaving the screen stops preparing more chapters; chapters
    // already queued keep downloading in the engine.
    _cancelled = true;
    _disposed = true;
    super.dispose();
  }

  Future<BulkDownloadResult> start({
    required DownloadEngine engine,
    required String title,
    required String poster,
    required int? mediaId,
    required List<Chapter> chapters,
    required Future<List<ChapterPage>> Function(Chapter chapter) fetchPages,
  }) async {
    _preparing = true;
    _cancelled = false;
    _total = chapters.length;
    _done = 0;
    _notify();
    var queued = 0;
    var already = 0;
    var failed = 0;
    outer:
    for (final chapter in chapters) {
      if (_cancelled) break;
      final number = num.tryParse(chapter.number);
      if (number == null) {
        failed++;
      } else {
        final state = chapterDownloadState(
          engine,
          title,
          number,
          mediaId: mediaId,
        );
        switch (state) {
          case ChapterDownloadState.completed:
          case ChapterDownloadState.queued:
          case ChapterDownloadState.active:
            already++;
          case ChapterDownloadState.failed:
            final item = chapterDownloadItem(
              engine,
              title,
              number,
              mediaId: mediaId,
            );
            if (item != null) {
              engine.resume(item.id);
              queued++;
            } else {
              failed++;
            }
          case ChapterDownloadState.none:
            try {
              final pages = await fetchPages(chapter);
              if (_cancelled) break outer;
              if (pages.isEmpty) {
                failed++;
              } else {
                final item = await engine.enqueueChapter(
                  mediaId: mediaId,
                  title: title,
                  poster: poster,
                  chapter: number,
                  pages: pages,
                );
                if (item == null) {
                  failed++;
                } else {
                  queued++;
                }
              }
            } catch (_) {
              failed++;
            }
        }
      }
      _done++;
      _notify();
    }
    _preparing = false;
    _notify();
    return BulkDownloadResult(
      queued: queued,
      already: already,
      failed: failed,
      remaining: _total - _done,
    );
  }
}

/// Where one episode stands with the download engine — the episode
/// twin of [chapterDownloadState], same enum, DownloadKind.episode.
DownloadItem? episodeDownloadItem(
  DownloadEngine engine,
  String title,
  int episode, {
  int? mediaId,
}) {
  for (final item in [
    ...engine.active,
    ...engine.queued,
    ...engine.completed,
  ]) {
    if (downloadMatches(
      item,
      DownloadKind.episode,
      title,
      episode,
      mediaId: mediaId,
    )) {
      return item;
    }
  }
  return null;
}

ChapterDownloadState episodeDownloadState(
  DownloadEngine engine,
  String title,
  int episode, {
  int? mediaId,
}) {
  final item = episodeDownloadItem(engine, title, episode, mediaId: mediaId);
  if (item == null) return ChapterDownloadState.none;
  if (engine.completed.contains(item)) return ChapterDownloadState.completed;
  if (engine.queued.contains(item)) return ChapterDownloadState.queued;
  return item.failed
      ? ChapterDownloadState.failed
      : ChapterDownloadState.active;
}

/// Single-pass episode download states for one work (row map).
Map<int, ChapterDownloadState> episodeDownloadStates(
  DownloadEngine engine,
  String title, {
  int? mediaId,
}) {
  final states = <int, ChapterDownloadState>{};
  void collect(List<DownloadItem> items, ChapterDownloadState state) {
    for (final item in items) {
      if (item.kind != DownloadKind.episode) continue;
      final sameWork = (mediaId != null && item.mediaId != null)
          ? item.mediaId == mediaId
          : item.title == title;
      if (sameWork) states[item.unit.toInt()] = state;
    }
  }

  collect(engine.queued, ChapterDownloadState.queued);
  for (final item in engine.active) {
    collect([
      item,
    ], item.failed ? ChapterDownloadState.failed : ChapterDownloadState.active);
  }
  collect(engine.completed, ChapterDownloadState.completed);
  return states;
}

/// One episode resolved for download: the exact enqueueEpisode
/// inputs. Null from the resolver = no Arabic-preserving copy could
/// be had — counted failed, never a raw file (Arabic-only rule).
typedef EpisodeDownloadRequest = ({
  String url,
  Map<String, String> headers,
  String? quality,
  bool hardsub,
  String? subtitleSrt,
  String? masterUrl,
});

/// Feeds selected episodes into the real [DownloadEngine] one
/// resolution at a time, in watch order — the episode twin of
/// [BulkChapterDownloader], same skip/retry/failure/cancel honesty.
class BulkEpisodeDownloader extends ChangeNotifier {
  bool _preparing = false;
  bool _cancelled = false;
  bool _disposed = false;
  int _total = 0;
  int _done = 0;

  bool get preparing => _preparing;
  int get total => _total;
  int get done => _done;

  void cancelPreparing() {
    if (_preparing) _cancelled = true;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _cancelled = true;
    _disposed = true;
    super.dispose();
  }

  Future<BulkDownloadResult> start({
    required DownloadEngine engine,
    required String title,
    required String poster,
    required int? mediaId,
    required List<int> episodes,
    required Future<EpisodeDownloadRequest?> Function(int episode) resolve,
  }) async {
    _preparing = true;
    _cancelled = false;
    _total = episodes.length;
    _done = 0;
    _notify();
    var queued = 0;
    var already = 0;
    var failed = 0;
    outer:
    for (final episode in episodes) {
      if (_cancelled) break;
      final state = episodeDownloadState(
        engine,
        title,
        episode,
        mediaId: mediaId,
      );
      switch (state) {
        case ChapterDownloadState.completed:
        case ChapterDownloadState.queued:
        case ChapterDownloadState.active:
          already++;
        case ChapterDownloadState.failed:
          final item = episodeDownloadItem(
            engine,
            title,
            episode,
            mediaId: mediaId,
          );
          if (item != null) {
            engine.resume(item.id);
            queued++;
          } else {
            failed++;
          }
        case ChapterDownloadState.none:
          try {
            final request = await resolve(episode);
            if (_cancelled) break outer;
            if (request == null) {
              failed++;
            } else {
              final item = await engine.enqueueEpisode(
                mediaId: mediaId,
                title: title,
                poster: poster,
                episode: episode,
                url: request.url,
                headers: request.headers,
                quality: request.quality,
                hardsub: request.hardsub,
                subtitleSrt: request.subtitleSrt,
                masterUrl: request.masterUrl,
              );
              if (item == null) {
                failed++;
              } else {
                queued++;
              }
            }
          } catch (_) {
            failed++;
          }
      }
      _done++;
      _notify();
    }
    _preparing = false;
    _notify();
    return BulkDownloadResult(
      queued: queued,
      already: already,
      failed: failed,
      remaining: _total - _done,
    );
  }
}

/// The selection check shown on a chapter row while selecting:
/// crimson filled circle with a check, or an empty ring.
class ChapterSelectCheck extends StatelessWidget {
  const ChapterSelectCheck({super.key, required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: selected ? _C.crimson : const Color(0x00000000),
        shape: BoxShape.circle,
        border: Border.all(
          color: selected ? _C.crimson : anivioTone(0x59FFFFFF),
          width: 1.6,
        ),
      ),
      child: selected
          ? const Center(
              child: AnivioIcon(
                'check',
                size: 16,
                color: Color(0xFFFFFFFF),
                strokeWidth: 3,
              ),
            )
          : null,
    );
  }
}

/// The floating selection bar: real pick count, the four selection
/// shortcuts, and the five bulk actions. An action with nothing to
/// act on is visibly dimmed and untappable — never a dead button.
class ChapterSelectionBar extends StatelessWidget {
  const ChapterSelectionBar({
    super.key,
    required this.count,
    required this.downloadedCount,
    required this.allBookmarked,
    required this.onClose,
    required this.onSelectAll,
    required this.onRange,
    required this.onInvert,
    required this.onUnreadOnly,
    required this.onMarkRead,
    required this.onMarkUnread,
    required this.onDownload,
    required this.onBookmark,
    required this.onDeleteDownloads,
    this.onGlass = false,
    this.unseenChipLabel = 'غير المقروء',
    this.seenActionLabel = 'مقروء',
    this.unseenActionLabel = 'غير مقروء',
  });

  final int count;

  /// Selected chapters already downloaded — the only ones the
  /// delete action can act on; shown in its label.
  final int downloadedCount;
  final bool allBookmarked;
  final VoidCallback onClose;
  final VoidCallback onSelectAll;
  final VoidCallback onRange;
  final VoidCallback onInvert;
  final VoidCallback onUnreadOnly;
  final VoidCallback onMarkRead;
  final VoidCallback onMarkUnread;
  final VoidCallback onDownload;
  final VoidCallback onBookmark;
  final VoidCallback onDeleteDownloads;

  /// Unit wording: chapters by default, episodes pass
  /// «غير المشاهد» / «مشاهد» / «غير مشاهد» — same approved bar.
  /// Inside the reader's floating glass chapter panel the bar
  /// sits on glass, so its solid background drops away.
  final bool onGlass;
  final String unseenChipLabel;
  final String seenActionLabel;
  final String unseenActionLabel;

  @override
  Widget build(BuildContext context) {
    final has = count > 0;
    final bar = Container(
      key: const ValueKey('chapterSelectBar'),
      padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
      // No-cards preview: plain bar on the background colour with
      // a top hairline only — no card fill, border or shadow.
      decoration: BoxDecoration(
        color: onGlass || nativeGlassActive
            ? const Color(0x00000000)
            : AnivioColour.bg,
        border: Border(top: BorderSide(color: _C.line)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'تم تحديد $count',
                  key: const ValueKey('chapterSelectCount'),
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: _C.txt,
                  ),
                ),
              ),
              _tap(
                key: const ValueKey('chapterSelectClose'),
                label: 'إنهاء التحديد',
                onTap: onClose,
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: Center(
                    child: AnivioIcon('x', size: 20, color: _C.muted),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              _chip(
                'check-check',
                'الكل',
                onSelectAll,
                key: const ValueKey('chapterSelectAll'),
              ),
              _chip(
                'layers',
                'نطاق',
                onRange,
                key: const ValueKey('chapterSelectRange'),
              ),
              _chip(
                'rotate-ccw',
                'عكس',
                onInvert,
                key: const ValueKey('chapterSelectInvert'),
                semantic: 'عكس التحديد',
              ),
              _chip(
                'eye-off',
                unseenChipLabel,
                onUnreadOnly,
                key: const ValueKey('chapterSelectUnread'),
                last: true,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _action(
                'eye',
                seenActionLabel,
                has ? onMarkRead : null,
                key: const ValueKey('chapterBulkRead'),
              ),
              _action(
                'eye-off',
                unseenActionLabel,
                has ? onMarkUnread : null,
                key: const ValueKey('chapterBulkUnread'),
              ),
              _action(
                'download',
                'تنزيل',
                has ? onDownload : null,
                key: const ValueKey('chapterBulkDownload'),
              ),
              _action(
                'bookmark',
                allBookmarked && has ? 'إزالة علامة' : 'علامة',
                has ? onBookmark : null,
                key: const ValueKey('chapterBulkBookmark'),
                filled: allBookmarked && has,
              ),
              _action(
                'trash-2',
                downloadedCount > 0 ? 'حذف ($downloadedCount)' : 'حذف',
                downloadedCount > 0 ? onDeleteDownloads : null,
                key: const ValueKey('chapterBulkDeleteDownloads'),
              ),
            ],
          ),
        ],
      ),
    );
    return NativeGlassBackground(radius: 22, fallback: bar, child: bar);
  }

  Widget _chip(
    String icon,
    String label,
    VoidCallback onTap, {
    Key? key,
    String? semantic,
    bool last = false,
  }) {
    return Expanded(
      child: Padding(
        padding: EdgeInsetsDirectional.only(end: last ? 0 : 8),
        child: _tap(
          key: key,
          label: semantic ?? label,
          onTap: onTap,
          child: Container(
            // Approved preview spec: flex 1, gap 8, height 56,
            // radius 16, crimson icon 18 above a 12.5/700 label —
            // «غير المقروء» stays whole on a 390-wide phone.
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnivioIcon(icon, size: 18, color: _C.crimson2),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _C.txt,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _action(
    String icon,
    String label,
    VoidCallback? onTap, {
    Key? key,
    bool filled = false,
  }) {
    return Expanded(
      child: Opacity(
        opacity: onTap == null ? 0.35 : 1,
        child: _tap(
          key: key,
          label: label,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            margin: const EdgeInsets.symmetric(horizontal: 3),
            padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 2),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnivioIcon(icon, size: 20, color: _C.crimson2, filled: filled),
                const SizedBox(height: 4),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: _C.txt,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tap({
    Key? key,
    required String label,
    required VoidCallback? onTap,
    required Widget child,
  }) {
    return Semantics(
      button: true,
      label: label,
      enabled: onTap != null,
      child: GestureDetector(
        key: key,
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: child,
      ),
    );
  }
}

/// «تحديد نطاق»: from/to chapter numbers. [onRange] applies the
/// range and returns how many real listed chapters matched; zero
/// keeps the sheet open with an honest error instead of silently
/// clearing the user's picks.
class ChapterRangeSheet extends StatefulWidget {
  const ChapterRangeSheet({
    super.key,
    required this.onRange,
    required this.onClose,
    this.unitNoun = 'فصل',
    this.unitPlural = 'الفصول',
  });
  final int Function(num from, num to) onRange;
  final VoidCallback onClose;
  final String unitNoun;
  final String unitPlural;

  @override
  State<ChapterRangeSheet> createState() => _ChapterRangeSheetState();
}

class _ChapterRangeSheetState extends State<ChapterRangeSheet> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  void _apply() {
    final from = num.tryParse(_from.text.trim());
    final to = num.tryParse(_to.text.trim());
    if (from == null || to == null) {
      setState(() => _error = 'اكتب رقم ${widget.unitNoun} صحيح في الخانتين');
      return;
    }
    if (widget.onRange(from, to) == 0) {
      setState(() => _error = 'لا ${widget.unitPlural} بهذا النطاق في القائمة');
      return;
    }
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    return _SheetShell(
      title: 'تحديد نطاق',
      onClose: widget.onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'حدّد كل ${widget.unitPlural} من رقم إلى رقم مرة وحدة، مثلاً من 187 إلى 260 لتعليمها أو تنزيلها دفعة واحدة.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              height: 1.7,
              fontWeight: FontWeight.w500,
              color: _C.muted,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _field(
                  _from,
                  'من ${widget.unitNoun == 'فصل' ? 'الفصل' : 'الحلقة'}',
                  'chapterRangeFrom',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _field(
                  _to,
                  'إلى ${widget.unitNoun == 'فصل' ? 'الفصل' : 'الحلقة'}',
                  'chapterRangeTo',
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              key: const ValueKey('chapterRangeError'),
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: _C.crimson2,
              ),
            ),
          ],
          const SizedBox(height: 18),
          _primaryButton(
            'تحديد النطاق',
            _apply,
            key: const ValueKey('chapterRangeApply'),
          ),
          const SizedBox(height: 10),
          _ghostButton('إلغاء', widget.onClose),
        ],
      ),
    );
  }

  Widget _field(TextEditingController controller, String label, String key) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: _C.muted,
          ),
        ),
        const SizedBox(height: 6),
        Material(
          color: const Color(0x00000000),
          child: TextField(
            key: ValueKey(key),
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: _C.txt,
            ),
            decoration: InputDecoration(
              filled: true,
              fillColor: _C.chip,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: _C.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: BorderSide(color: _C.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: _C.crimson),
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 13),
            ),
          ),
        ),
      ],
    );
  }
}

/// «طابور التنزيل» for this work's chapters: real engine progress
/// per chapter, per-item cancel/retry, cancel-the-rest, and the
/// preparing line while page lists are still being fetched. Counts
/// and percentages come straight from the engine items.
class BulkDownloadQueueSheet extends StatelessWidget {
  const BulkDownloadQueueSheet({
    super.key,
    required this.engine,
    required this.title,
    required this.mediaId,
    required this.downloader,
    required this.onClose,
    this.kind = DownloadKind.chapter,
    this.unitNoun = 'فصل',
    this.preparingLabel = 'جارٍ تجهيز الفصول…',
  });
  final DownloadEngine engine;
  final String title;
  final int? mediaId;

  /// BulkChapterDownloader or BulkEpisodeDownloader — both expose
  /// preparing/done/total/cancelPreparing and notify on change.
  final ChangeNotifier downloader;
  final VoidCallback onClose;
  final DownloadKind kind;
  final String unitNoun;
  final String preparingLabel;

  bool get _preparing => (downloader as dynamic).preparing as bool;
  int get _done => (downloader as dynamic).done as int;
  int get _total => (downloader as dynamic).total as int;
  void _cancelPreparing() {
    (downloader as dynamic).cancelPreparing();
  }

  // This work's chapter items: media id decides when both sides
  // know it (same-title works never collide), title is the fallback.
  List<DownloadItem> _items(List<DownloadItem> source) => [
    for (final i in source)
      if (i.kind == kind &&
          ((mediaId != null && i.mediaId != null)
              ? i.mediaId == mediaId
              : i.title == title))
        i,
  ]..sort((a, b) => a.unit.compareTo(b.unit));

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([engine, downloader]),
      builder: (context, _) {
        final active = _items(engine.active);
        final queued = _items(engine.queued);
        final completed = _items(engine.completed);
        final pending = [...active, ...queued];
        return _SheetShell(
          title: 'طابور التنزيل',
          onClose: onClose,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_preparing) ...[
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$preparingLabel $_done من $_total',
                        key: const ValueKey('bulkQueuePreparing'),
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: _C.txt,
                        ),
                      ),
                    ),
                    _smallButton(
                      'إيقاف التجهيز',
                      _cancelPreparing,
                      key: const ValueKey('bulkQueueStopPreparing'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
              if (pending.isEmpty && !_preparing)
                Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Text(
                    'الطابور فارغ',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _C.muted,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final item in active) _row(item, active: true),
                      for (final item in queued) _row(item, active: false),
                    ],
                  ),
                ),
              if (completed.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'منزّلة على جهازك: ${completed.length} $unitNoun',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _C.faint,
                  ),
                ),
              ],
              const SizedBox(height: 16),
              if (pending.isNotEmpty) ...[
                _ghostButton('إلغاء التنزيلات المتبقية', () {
                  for (final item in active) {
                    engine.cancel(item.id);
                  }
                  for (final item in queued) {
                    engine.removeFromQueue(item.id);
                  }
                }, key: const ValueKey('bulkQueueCancelRemaining')),
                const SizedBox(height: 10),
              ],
              _primaryButton(
                'إغلاق',
                onClose,
                key: const ValueKey('bulkQueueClose'),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _row(DownloadItem item, {required bool active}) {
    final percent = (item.progress * 100).round();
    final line = item.failed
        ? (item.error ?? 'فشل التنزيل')
        : active
        ? item.pagesTotal > 0 && kind == DownloadKind.chapter
              ? 'ينزّل… $percent% · صفحة ${item.pagesDone} من ${item.pagesTotal}'
              : 'ينزّل… $percent%'
        : 'في الطابور';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: _C.chip,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _C.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.kindLabel,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w900,
                        color: _C.txt,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      line,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: item.failed ? _C.crimson2 : _C.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (item.failed)
                _smallButton(
                  'إعادة المحاولة',
                  () => engine.resume(item.id),
                  key: ValueKey('bulkQueueRetry-${item.unit}'),
                ),
              Semantics(
                button: true,
                label: 'إلغاء تنزيل ${item.kindLabel}',
                child: GestureDetector(
                  key: ValueKey('bulkQueueCancel-${item.unit}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => active
                      ? engine.cancel(item.id)
                      : engine.removeFromQueue(item.id),
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
                      child: AnivioIcon('x', size: 19, color: _C.muted),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (active && !item.failed) ...[
            const SizedBox(height: 9),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Container(
                height: 5,
                // Queue progress track: tone-aware, visible in light.
                color: anivioTone(0x1FFFFFFF),
                child: FractionallySizedBox(
                  alignment: AlignmentDirectional.centerStart,
                  widthFactor: item.progress.clamp(0.0, 1.0),
                  child: const ColoredBox(color: _C.crimson),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _smallButton(String label, VoidCallback onTap, {Key? key}) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        key: key,
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0x24E11D48),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: const Color(0x66E11D48)),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 12.5,
                fontWeight: FontWeight.w900,
                color: _C.crimson2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bulk delete of downloaded chapters, behind the existing
/// Hold-to-confirm (2.2s sakura hold; release cancels). Only the
/// downloaded copies go — read marks and bookmarks stay.
class ChapterDeleteDownloadsSheet extends StatelessWidget {
  const ChapterDeleteDownloadsSheet({
    super.key,
    required this.count,
    required this.onConfirmed,
    required this.onClose,
    this.unitNoun = 'فصل',
    this.seenNoun = 'مقروءاً',
  });
  final int count;
  final String unitNoun;
  final String seenNoun;
  final VoidCallback onConfirmed;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return _SheetShell(
      title: 'حذف التنزيلات؟',
      onClose: onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'بينحذف $count $unitNoun منزّل من جهازك. يبقى كل $unitNoun $seenNoun كما هو، وتقدر تنزّله من جديد وقت ما تبي.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              height: 1.7,
              fontWeight: FontWeight.w500,
              color: _C.muted,
            ),
          ),
          const SizedBox(height: 18),
          HoldConfirmButton(
            key: const ValueKey('chapterDeleteDownloadsHold'),
            label: 'حذف تنزيلات $count $unitNoun',
            onConfirmed: onConfirmed,
          ),
          const SizedBox(height: 10),
          _ghostButton('إلغاء', onClose),
        ],
      ),
    );
  }
}

/// Toast pill with a real «تراجع» action (bulk mark/bookmark undo).
class ChapterUndoToast extends StatelessWidget {
  const ChapterUndoToast({
    super.key,
    required this.message,
    required this.onUndo,
  });
  final String message;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('chapterUndoToast'),
      padding: const EdgeInsetsDirectional.fromSTEB(18, 8, 8, 8),
      decoration: BoxDecoration(
        color: _C.bar,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _C.line),
        boxShadow: const [
          BoxShadow(
            color: Color(0x73000000),
            blurRadius: 20,
            offset: Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              message,
              maxLines: 2,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
                color: _C.txt,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Semantics(
            button: true,
            label: 'تراجع',
            child: GestureDetector(
              key: const ValueKey('chapterUndoButton'),
              onTap: onUndo,
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 34),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                decoration: BoxDecoration(
                  color: _C.crimson,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Center(
                  widthFactor: 1,
                  child: Text(
                    'تراجع',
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
          ),
        ],
      ),
    );
  }
}

/// Shared bottom-sheet shell for the multi-select sheets: scrim tap
/// dismisses, grabber, title + close, keyboard lifted. The host
/// screen positions it; this only paints.
class _SheetShell extends StatelessWidget {
  const _SheetShell({
    required this.title,
    required this.onClose,
    required this.child,
  });
  final String title;
  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            onTap: onClose,
            behavior: HitTestBehavior.opaque,
            child: const ColoredBox(color: Color(0x9E000000)),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: media.viewInsets.bottom,
          child: AnivioSheetGlass(
            child: Container(
              constraints: BoxConstraints(maxHeight: media.size.height * 0.86),
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                24 + media.padding.bottom,
              ),
              decoration: BoxDecoration(
                // Tone first: the raw near-black fill stayed black in
                // light mode under ink text.
                color: anivioSheetFill(anivioTone(0xFF121218)),
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(top: BorderSide(color: _C.line)),
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 5,
                        decoration: BoxDecoration(
                          color: anivioTone(0x47FFFFFF),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                              color: _C.txt,
                            ),
                          ),
                        ),
                        Semantics(
                          button: true,
                          label: 'إغلاق',
                          child: GestureDetector(
                            onTap: onClose,
                            behavior: HitTestBehavior.opaque,
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: AnivioIcon(
                                  'x',
                                  size: 20,
                                  color: _C.muted,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    child,
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

Widget _primaryButton(String label, VoidCallback onTap, {Key? key}) {
  return Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        decoration: BoxDecoration(
          color: _C.crimson,
          borderRadius: BorderRadius.circular(15),
        ),
        child: Center(
          child: Text(
            label,
            style: const TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: Color(0xFFFFFFFF),
            ),
          ),
        ),
      ),
    ),
  );
}

Widget _ghostButton(String label, VoidCallback onTap, {Key? key}) {
  return Semantics(
    button: true,
    label: label,
    child: GestureDetector(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        decoration: BoxDecoration(
          color: _C.chip,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: _C.line),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: _C.txt,
            ),
          ),
        ),
      ),
    ),
  );
}
