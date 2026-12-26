// Chapter multi-select (PR3): selection logic, bulk mark read/unread
// with exact undo, chapter bookmarks, bulk download through the
// engine boundary (queue/progress/cancel), Hold-confirmed bulk
// delete, and both surfaces — details chapter list and the reader
// chapter dropdown — long-press → bar → actions.
import 'dart:async';

import 'package:anivio/data/chapter_bookmarks.dart';
import 'package:anivio/data/chapter_selection.dart';
import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/screens/chapter_multi_select.dart';
import 'package:anivio/screens/details_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/reader_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';

List<Chapter> _chapters(int count) => [
  for (var i = 1; i <= count; i++)
    Chapter('src|$i', '$i', '', 10, language: 'ar'),
];

/// Engine double: real list semantics, no disk/network. Enqueued
/// chapters land in the queue; tests move them by hand.
class _FakeEngine extends ChangeNotifier implements DownloadEngine {
  final List<DownloadItem> _active = [];
  final List<DownloadItem> _queued = [];
  final List<DownloadItem> _completed = [];
  final _events = StreamController<DownloadEvent>.broadcast();
  int _seq = 0;

  DownloadItem seed(
    String where,
    num unit, {
    bool failed = false,
    int pagesDone = 0,
    int pagesTotal = 10,
  }) {
    final item =
        DownloadItem(
            id: ++_seq,
            title: 'Test Manga',
            poster: '',
            kind: DownloadKind.chapter,
            no: unit.toInt(),
            unit: unit,
            sizeMB: 10,
            mediaId: 7701,
          )
          ..failed = failed
          ..pagesDone = pagesDone
          ..pagesTotal = pagesTotal;
    switch (where) {
      case 'active':
        _active.add(item);
      case 'queued':
        _queued.add(item);
      default:
        _completed.add(item);
    }
    return item;
  }

  @override
  List<DownloadItem> get active => List.unmodifiable(_active);
  @override
  List<DownloadItem> get queued => List.unmodifiable(_queued);
  @override
  List<DownloadItem> get completed => List.unmodifiable(_completed);
  @override
  DownloadSettings get settings => const DownloadSettings();
  @override
  StorageUsage get storage => const StorageUsage(anime: 0, manga: 0, other: 0);
  @override
  Stream<DownloadEvent> get events => _events.stream;
  @override
  void start() {}
  @override
  void pause(int id) {}
  @override
  void resume(int id) {
    for (final i in _active) {
      if (i.id == id) i.failed = false;
    }
    notifyListeners();
  }

  @override
  void cancel(int id) {
    _active.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  @override
  void removeFromQueue(int id) {
    _queued.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  @override
  void promote(int id) {}
  @override
  void deleteCompleted(int id) {
    _completed.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  @override
  void deleteAllCompleted() {
    _completed.clear();
    notifyListeners();
  }

  @override
  void setWifiOnly(bool value) {}
  @override
  void setQuality(String value) {}
  @override
  void setAutoDelete(bool value) {}
  @override
  void setAutoNewEpisodes(bool value) {}
  @override
  void setNotifyOnComplete(bool value) {}

  @override
  Future<DownloadItem?> enqueueEpisode({
    int? mediaId,
    required String title,
    required String poster,
    required int episode,
    required String url,
    Map<String, String> headers = const {},
    String? quality,
    bool hardsub = false,
    String? subtitleSrt,
    String? masterUrl,
  }) async => null;

  @override
  Future<DownloadItem?> enqueueChapter({
    int? mediaId,
    required String title,
    required String poster,
    required num chapter,
    required List<ChapterPage> pages,
  }) async {
    final item = DownloadItem(
      id: ++_seq,
      title: title,
      poster: poster,
      kind: DownloadKind.chapter,
      no: chapter.toInt(),
      unit: chapter,
      sizeMB: 0,
      mediaId: mediaId,
    )..pagesTotal = pages.length;
    _queued.add(item);
    notifyListeners();
    return item;
  }

  @override
  DownloadItem? completedFor(
    DownloadKind kind,
    String title,
    num unit, {
    int? mediaId,
  }) {
    for (final i in _completed) {
      if (downloadMatches(i, kind, title, unit, mediaId: mediaId)) return i;
    }
    return null;
  }

  @override
  bool deleteCompletedFor(
    DownloadKind kind,
    String title,
    num unit, {
    int? mediaId,
  }) {
    final item = completedFor(kind, title, unit, mediaId: mediaId);
    if (item == null) return false;
    deleteCompleted(item.id);
    return true;
  }

  @override
  void dispose() {
    _events.close();
    super.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({'reader_hint_seen': true});
    await historyStore.load(force: true);
  });

  group('ChapterSelection', () {
    test('long-press start, tap toggle, exit clears', () {
      final chapters = _chapters(5);
      final sel = ChapterSelection();
      expect(sel.active, isFalse);
      sel.start(chapters[1]);
      expect(sel.active, isTrue);
      expect(sel.count, 1);
      sel.toggle(chapters[3]);
      expect(sel.count, 2);
      sel.toggle(chapters[1]);
      expect(sel.count, 1);
      expect(sel.contains(chapters[3]), isTrue);
      sel.exit();
      expect(sel.active, isFalse);
      expect(sel.count, 0);
    });

    test('deselecting the last pick exits selection mode', () {
      final chapters = _chapters(3);
      final sel = ChapterSelection()..start(chapters[0]);
      sel.toggle(chapters[0]);
      expect(sel.count, 0);
      expect(sel.active, isFalse);
      final eps = EpisodeSelection()..start(4);
      eps.toggle(4);
      expect(eps.active, isFalse);
    });

    test('all / invert / unread-only over the visible list', () {
      final chapters = _chapters(5);
      final sel = ChapterSelection()..start(chapters[0]);
      sel.selectAll(chapters);
      expect(sel.count, 5);
      sel.invert(chapters);
      expect(sel.count, 0);
      // Zero picks ends selection mode immediately (Hamza).
      expect(sel.active, isFalse);
      sel.start(chapters[1]);
      sel.invert(chapters);
      expect(sel.selectedIn(chapters).map((c) => c.number), [
        '1',
        '3',
        '4',
        '5',
      ]);
      sel.selectUnread(chapters, {1, 2, 4});
      expect(sel.selectedIn(chapters).map((c) => c.number), ['3', '5']);
    });

    test('range inclusive, reversed, fractional, empty keeps picks', () {
      final chapters = [
        ..._chapters(5),
        const Chapter('src|5.5', '5.5', '', 10, language: 'ar'),
      ];
      final sel = ChapterSelection()..start(chapters[0]);
      expect(sel.selectRange(chapters, 5, 3), 3);
      expect(sel.selectedIn(chapters).map((c) => c.number), ['3', '4', '5']);
      expect(sel.selectRange(chapters, 5, 6), 2); // 5 and 5.5
      expect(sel.selectRange(chapters, 90, 99), 0);
      expect(sel.count, 2); // untouched
    });

    test('selectedIn is oldest-first; prune drops vanished picks', () {
      final chapters = _chapters(5);
      final sel = ChapterSelection()
        ..start(chapters[4])
        ..toggle(chapters[1])
        ..toggle(chapters[3]);
      expect(sel.selectedIn(chapters).map((c) => c.number), ['2', '4', '5']);
      sel.prune(chapters.sublist(0, 3));
      expect(sel.count, 1);
    });
  });

  group('bulk mark read/unread with undo', () {
    test('mark bulk, undo restores prior subset exactly', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = HistoryStore(prefs);
      await store.record(
        HistoryEvent(
          mediaId: 42,
          manga: true,
          number: 2,
          at: DateTime(2020, 1, 2),
          title: 'T',
        ),
      );
      final undo = await store.setReadBulk(42, [1, 2, 3], true, title: 'T');
      expect(store.readOf(42), {1, 2, 3});
      await store.undoReadBulk(undo);
      expect(store.readOf(42), {2});
      // The old dated event kept its date; added events are gone.
      final events = store.events.where((e) => e.mediaId == 42).toList();
      expect(events, hasLength(1));
      expect(events.single.at, DateTime(2020, 1, 2));
    });

    test('unmark bulk, undo restores original event dates', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = HistoryStore(prefs);
      for (final n in [1, 2]) {
        await store.record(
          HistoryEvent(
            mediaId: 43,
            manga: true,
            number: n,
            at: DateTime(2021, 3, n),
            title: 'T',
          ),
        );
      }
      final undo = await store.setReadBulk(43, [1, 2, 3], false);
      expect(store.readOf(43), isEmpty);
      await store.undoReadBulk(undo);
      expect(store.readOf(43), {1, 2});
      final dates = store.events
          .where((e) => e.mediaId == 43)
          .map((e) => e.at)
          .toSet();
      expect(dates, {DateTime(2021, 3, 1), DateTime(2021, 3, 2)});
    });
  });

  group('chapter bookmarks', () {
    test('bulk set/restore persists per work', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = ChapterBookmarkStore(prefs);
      final before = await store.setBulk('7701', [3, 4, 5.5], true);
      expect(before, isEmpty);
      expect(store.of('7701'), {3, 4, 5.5});
      // A fresh store over the same prefs reads them back.
      final reloaded = ChapterBookmarkStore(prefs);
      await reloaded.load('7701');
      expect(reloaded.of('7701'), {3, 4, 5.5});
      expect(reloaded.of('other'), isEmpty);
      final before2 = await store.setBulk('7701', [4, 5.5, 9], false);
      expect(before2, {4, 5.5});
      expect(store.of('7701'), {3});
      await store.restore('7701', [4, 5.5, 9], before2);
      expect(store.of('7701'), {3, 4, 5.5});
    });
  });

  group('BulkChapterDownloader', () {
    test(
      'queues new, skips existing, retries failed, counts failures',
      () async {
        final engine = _FakeEngine();
        engine.seed('completed', 1);
        engine.seed('queued', 2);
        final failed = engine.seed('active', 3, failed: true);
        final fetched = <String>[];
        final downloader = BulkChapterDownloader();
        final result = await downloader.start(
          engine: engine,
          title: 'Test Manga',
          poster: '',
          mediaId: 7701,
          chapters: _chapters(6),
          fetchPages: (c) async {
            fetched.add(c.number);
            if (c.number == '5') throw StateError('down');
            if (c.number == '6') return const [];
            return [ChapterPage(index: 0, url: 'https://x/${c.number}.jpg')];
          },
        );
        expect(result.queued, 2); // chapter 4 new + chapter 3 retried
        expect(result.already, 2); // 1 completed, 2 queued
        expect(result.failed, 2); // 5 threw, 6 empty
        expect(result.remaining, 0);
        expect(fetched, ['4', '5', '6']); // existing never re-fetched
        expect(failed.failed, isFalse);
        expect(engine.queued.map((i) => i.unit), containsAll([2, 4]));
      },
    );

    test('cancel preparing stops between chapters, honestly counted', () async {
      final engine = _FakeEngine();
      final downloader = BulkChapterDownloader();
      final result = await downloader.start(
        engine: engine,
        title: 'Test Manga',
        poster: '',
        mediaId: 7701,
        chapters: _chapters(5),
        fetchPages: (c) async {
          if (c.number == '2') downloader.cancelPreparing();
          return [ChapterPage(index: 0, url: 'https://x/${c.number}.jpg')];
        },
      );
      expect(result.queued, 1);
      expect(result.remaining, 4);
      expect(engine.queued, hasLength(1));
    });
  });

  Future<void> pumpDetails(WidgetTester t) async {
    t.view.physicalSize = const Size(402, 2200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final browse = FakeBrowseSource();
    browse.detailsById[7701] = fakeDetail(
      7701,
      'Test Manga',
      episodes: null,
      chapters: 5,
    );
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        home: ReferenceDetailsScreen(
          args: const DetailsArgs(id: 7701, title: 'Test Manga', manga: true),
          source: browse,
          arabic: FakeArabicSource()..chaptersResult = _chapters(5),
          comments: FakeCommentsSource(),
          onOpenReader: (_) {},
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('الفصول').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
  }

  Future<void> tapKey(WidgetTester t, String key) async {
    await t.tap(find.byKey(ValueKey(key)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
  }

  testWidgets('details: long-press, toggle, shortcuts, mark+undo, bookmark', (
    t,
  ) async {
    await pumpDetails(t);
    expect(find.byKey(const ValueKey('chapterSelectEnter')), findsOneWidget);
    expect(find.textContaining('اضغط مطوّلاً'), findsOneWidget);

    await t.longPress(find.text('الفصل 2'));
    await t.pump();
    expect(find.byKey(const ValueKey('chapterSelectBar')), findsOneWidget);
    expect(find.text('تم تحديد 1'), findsOneWidget);

    await t.tap(find.text('الفصل 4'));
    await t.pump();
    expect(find.text('تم تحديد 2'), findsOneWidget);

    // Invert over the visible list: 2,4 -> 1,3,5.
    await tapKey(t, 'chapterSelectInvert');
    expect(find.text('تم تحديد 3'), findsOneWidget);

    // Mark read in bulk, then undo from the toast.
    await tapKey(t, 'chapterBulkRead');
    expect(historyStore.readOf(7701), {1, 3, 5});
    expect(find.byKey(const ValueKey('chapterUndoToast')), findsOneWidget);
    await tapKey(t, 'chapterUndoButton');
    expect(historyStore.readOf(7701), isEmpty);

    // Unread-only picks everything (nothing read now).
    await tapKey(t, 'chapterSelectUnread');
    expect(find.text('تم تحديد 5'), findsOneWidget);

    // Range sheet replaces the picks.
    await tapKey(t, 'chapterSelectRange');
    await t.enterText(find.byKey(const ValueKey('chapterRangeFrom')), '2');
    await t.enterText(find.byKey(const ValueKey('chapterRangeTo')), '3');
    await tapKey(t, 'chapterRangeApply');
    expect(find.text('تم تحديد 2'), findsOneWidget);

    // Bookmark bulk + undo.
    await tapKey(t, 'chapterBulkBookmark');
    expect(chapterBookmarks.of('7701'), {2, 3});
    await tapKey(t, 'chapterUndoButton');
    expect(chapterBookmarks.of('7701'), isEmpty);

    // Delete-downloads is disabled (nothing downloaded): tapping the
    // dimmed action opens no sheet.
    await tapKey(t, 'chapterBulkDeleteDownloads');
    expect(
      find.byKey(const ValueKey('chapterDeleteDownloadsHold')),
      findsNothing,
    );

    await tapKey(t, 'chapterSelectClose');
    expect(find.byKey(const ValueKey('chapterSelectBar')), findsNothing);
    // Flush toast timers.
    await t.pump(const Duration(seconds: 7));
  });

  Future<_FakeEngine> pumpReader(
    WidgetTester t, {
    void Function(_FakeEngine)? seed,
  }) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final engine = _FakeEngine();
    seed?.call(engine);
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        home: ReferenceReaderScreen(
          args: const ReaderArgs(
            mediaId: 7701,
            title: 'Test Manga',
            chapter: 2,
          ),
          onBack: () {},
          chaptersLoader: (_) async => _chapters(4),
          pagesLoader: (c) async => [
            for (var i = 0; i < 4; i++)
              ChapterPage(index: i, url: 'https://x/${c.number}/$i.jpg'),
          ],
          downloads: engine,
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));
    await t.tap(find.byKey(const ValueKey('readerChapterPill')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 80));
    return engine;
  }

  testWidgets('reader dropdown: long-press, select all, mark read + undo', (
    t,
  ) async {
    await pumpReader(t);
    expect(find.byKey(const ValueKey('chapterSelectEnter')), findsOneWidget);
    await t.longPress(find.byKey(const ValueKey('chapter3')));
    await t.pump();
    expect(find.byKey(const ValueKey('chapterSelectBar')), findsOneWidget);
    expect(find.text('تم تحديد 1'), findsOneWidget);
    await tapKey(t, 'chapterSelectAll');
    expect(find.text('تم تحديد 4'), findsOneWidget);
    await tapKey(t, 'chapterBulkRead');
    expect(historyStore.readOf(7701), {1, 2, 3, 4});
    await tapKey(t, 'chapterUndoButton');
    expect(historyStore.readOf(7701), isEmpty);
    await t.pump(const Duration(seconds: 7));
  });

  testWidgets('reader dropdown: bulk download queue + cancel remaining', (
    t,
  ) async {
    final engine = await pumpReader(
      t,
      seed: (e) {
        e.seed('active', 1, pagesDone: 5, pagesTotal: 10);
      },
    );
    await t.longPress(find.byKey(const ValueKey('chapter3')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('chapter4')));
    await t.pump();
    expect(find.text('تم تحديد 2'), findsOneWidget);
    await tapKey(t, 'chapterBulkDownload');
    await t.pump(const Duration(milliseconds: 200));
    // Queue sheet: both chapters queued, chapter 1 still downloading
    // with its real progress, cancel-the-rest empties pending.
    expect(find.text('طابور التنزيل'), findsOneWidget);
    expect(engine.queued.map((i) => i.unit), containsAll([3, 4]));
    expect(find.textContaining('50%'), findsOneWidget);
    await tapKey(t, 'bulkQueueCancelRemaining');
    expect(engine.queued, isEmpty);
    expect(engine.active, isEmpty);
    await tapKey(t, 'bulkQueueClose');
    expect(find.text('طابور التنزيل'), findsNothing);
    await t.pump(const Duration(seconds: 7));
  });

  testWidgets('reader dropdown: bulk delete downloads needs the Hold', (
    t,
  ) async {
    final engine = await pumpReader(
      t,
      seed: (e) {
        e.seed('completed', 3);
        e.seed('completed', 4);
      },
    );
    await t.longPress(find.byKey(const ValueKey('chapter3')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('chapter4')));
    await t.pump();
    // Honest count in the action label.
    expect(find.text('حذف (2)'), findsOneWidget);
    await tapKey(t, 'chapterBulkDeleteDownloads');
    expect(
      find.byKey(const ValueKey('chapterDeleteDownloadsHold')),
      findsOneWidget,
    );
    // A plain tap deletes nothing.
    await t.tap(find.text('حذف تنزيلات 2 فصل'));
    await t.pump(const Duration(milliseconds: 300));
    expect(engine.completed, hasLength(2));
    // Full hold confirms.
    final gesture = await t.startGesture(
      t.getCenter(find.text('حذف تنزيلات 2 فصل')),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 2400));
    await gesture.up();
    await t.pump(const Duration(milliseconds: 1200));
    expect(engine.completed, isEmpty);
    await t.pump(const Duration(seconds: 7));
  });
}
