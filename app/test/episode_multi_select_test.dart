// Episode multi-select (anime twin of chapter multi-select):
// selection logic, bulk watched/unwatched with exact undo, bulk
// download skip/retry/failure honesty, and the details episode list
// long-press → approved bar (episode wording) → actions.
import 'dart:async';

import 'package:anivio/data/chapter_bookmarks.dart';
import 'package:anivio/data/chapter_selection.dart';
import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/screens/chapter_multi_select.dart';
import 'package:anivio/screens/details_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';

class _FakeEngine extends ChangeNotifier implements DownloadEngine {
  final List<DownloadItem> _active = [];
  final List<DownloadItem> _queued = [];
  final List<DownloadItem> _completed = [];
  final _events = StreamController<DownloadEvent>.broadcast();
  int _seq = 0;

  DownloadItem seed(String where, int unit, {bool failed = false}) {
    final item = DownloadItem(
      id: ++_seq,
      title: 'Test Anime',
      poster: '',
      kind: DownloadKind.episode,
      no: unit,
      unit: unit,
      sizeMB: 10,
      mediaId: 8801,
    )..failed = failed;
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
  }) async {
    final item = DownloadItem(
      id: ++_seq,
      title: title,
      poster: poster,
      kind: DownloadKind.episode,
      no: episode,
      unit: episode,
      sizeMB: 0,
      mediaId: mediaId,
    );
    _queued.add(item);
    notifyListeners();
    return item;
  }

  @override
  Future<DownloadItem?> enqueueChapter({
    int? mediaId,
    required String title,
    required String poster,
    required num chapter,
    required List<ChapterPage> pages,
  }) async => null;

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

  group('EpisodeSelection', () {
    test('start/toggle/all/invert/unwatched/range/prune', () {
      final eps = [1, 2, 3, 4, 5];
      final sel = EpisodeSelection()..start(2);
      expect(sel.count, 1);
      sel.toggle(4);
      expect(sel.selectedIn(eps), [2, 4]);
      sel.invert(eps);
      expect(sel.selectedIn(eps), [1, 3, 5]);
      sel.selectUnwatched(eps, {1, 3});
      expect(sel.selectedIn(eps), [2, 4, 5]);
      expect(sel.selectRange(eps, 4, 2), 3);
      expect(sel.selectedIn(eps), [2, 3, 4]);
      expect(sel.selectRange(eps, 90, 99), 0);
      expect(sel.count, 3); // untouched
      sel.selectAll(eps);
      sel.prune([1, 2, 3]);
      expect(sel.selectedIn(eps), [1, 2, 3]);
      sel.exit();
      expect(sel.active, isFalse);
      expect(sel.count, 0);
    });
  });

  group('setWatchedBulk', () {
    test('mark + exact undo incl. unmark memory', () async {
      await historyStore.setWatched(8801, 1, true, title: 'Test Anime');
      await historyStore.setWatched(8801, 2, false, title: 'Test Anime');
      final undo = await historyStore.setWatchedBulk(8801, [1, 2, 3], true);
      expect(historyStore.watchedOf(8801), {1, 2, 3});
      expect(historyStore.isUnwatched(8801, 2), isFalse);
      await historyStore.undoWatchedBulk(undo);
      expect(historyStore.watchedOf(8801), {1});
      expect(historyStore.isUnwatched(8801, 2), isTrue);
    });

    test('unmark + undo restores watched and events', () async {
      await historyStore.setWatchedBulk(8801, [1, 2], true);
      final undo = await historyStore.setWatchedBulk(8801, [1, 2, 3], false);
      expect(historyStore.watchedOf(8801), isEmpty);
      expect(historyStore.isUnwatched(8801, 3), isTrue);
      await historyStore.undoWatchedBulk(undo);
      expect(historyStore.watchedOf(8801), {1, 2});
      expect(historyStore.isUnwatched(8801, 3), isFalse);
      expect(historyStore.seenEpisodeCount(8801), 2);
    });
  });

  group('BulkEpisodeDownloader', () {
    test('skip downloaded/queued, retry failed, count failures', () async {
      final engine = _FakeEngine();
      engine.seed('completed', 1);
      engine.seed('queued', 2);
      engine.seed('active', 3, failed: true);
      final downloader = BulkEpisodeDownloader();
      final result = await downloader.start(
        engine: engine,
        title: 'Test Anime',
        poster: '',
        mediaId: 8801,
        episodes: [1, 2, 3, 4, 5],
        resolve: (n) async => n == 5
            ? null // no Arabic-preserving copy: honest failure
            : (
                url: 'https://x/$n.mp4',
                headers: const <String, String>{},
                quality: '720p',
                hardsub: true,
                subtitleSrt: null,
                masterUrl: null,
              ),
      );
      expect(result.already, 2);
      expect(result.queued, 2); // retried 3 + new 4
      expect(result.failed, 1);
      expect(result.remaining, 0);
      expect(engine.active.single.failed, isFalse);
      expect(engine.queued.map((i) => i.unit), containsAll([2, 4]));
    });

    test('cancel preparing stops resolving the rest', () async {
      final engine = _FakeEngine();
      final downloader = BulkEpisodeDownloader();
      final result = await downloader.start(
        engine: engine,
        title: 'Test Anime',
        poster: '',
        mediaId: 8801,
        episodes: [1, 2, 3],
        resolve: (n) async {
          if (n == 1) downloader.cancelPreparing();
          return (
            url: 'https://x/$n.mp4',
            headers: const <String, String>{},
            quality: null,
            hardsub: true,
            subtitleSrt: null,
            masterUrl: null,
          );
        },
      );
      expect(result.remaining, 3);
      expect(engine.queued, isEmpty);
    });
  });

  testWidgets('details anime: long-press, bar wording, mark+undo, bookmark', (
    t,
  ) async {
    t.view.physicalSize = const Size(402, 2200);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final browse = FakeBrowseSource();
    browse.detailsById[8802] = fakeDetail(
      8802,
      'Test Anime',
      episodes: 5,
      chapters: null,
    );
    await t.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        debugShowCheckedModeBanner: false,
        home: ReferenceDetailsScreen(
          args: const DetailsArgs(id: 8802, title: 'Test Anime', manga: false),
          source: browse,
          arabic: FakeArabicSource()..episodesResult = [1, 2, 3, 4, 5],
          comments: FakeCommentsSource(),
          onOpenPlayer: (_) {},
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    await t.tap(find.text('الحلقات').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));

    expect(find.byKey(const ValueKey('chapterSelectEnter')), findsOneWidget);
    expect(find.textContaining('اضغط مطوّلاً على أي حلقة'), findsOneWidget);

    await t.longPress(find.text('الحلقة 2'));
    await t.pump();
    expect(find.byKey(const ValueKey('chapterSelectBar')), findsOneWidget);
    expect(find.text('تم تحديد 1'), findsOneWidget);
    // Episode wording on the same approved bar.
    expect(find.text('غير المشاهد'), findsOneWidget);
    expect(find.text('مشاهد'), findsOneWidget);
    expect(find.text('غير مشاهد'), findsOneWidget);

    await t.tap(find.text('الحلقة 4'));
    await t.pump();
    expect(find.text('تم تحديد 2'), findsOneWidget);

    // Bulk mark watched, then undo from the toast.
    await t.tap(find.byKey(const ValueKey('chapterBulkRead')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(historyStore.watchedOf(8802), {2, 4});
    expect(find.byKey(const ValueKey('chapterUndoToast')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('chapterUndoButton')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(historyStore.watchedOf(8802), isEmpty);

    // Unwatched-only picks everything; range narrows it.
    await t.tap(find.byKey(const ValueKey('chapterSelectUnread')));
    await t.pump();
    expect(find.text('تم تحديد 5'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('chapterSelectRange')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(find.text('من الحلقة'), findsOneWidget);
    await t.enterText(find.byKey(const ValueKey('chapterRangeFrom')), '2');
    await t.enterText(find.byKey(const ValueKey('chapterRangeTo')), '3');
    await t.tap(find.byKey(const ValueKey('chapterRangeApply')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(find.text('تم تحديد 2'), findsOneWidget);

    // Episode bookmarks under their own key + undo.
    await t.tap(find.byKey(const ValueKey('chapterBulkBookmark')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(chapterBookmarks.of('episodes:8802'), {2, 3});
    await t.tap(find.byKey(const ValueKey('chapterUndoButton')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(chapterBookmarks.of('episodes:8802'), isEmpty);

    await t.tap(find.byKey(const ValueKey('chapterSelectClose')));
    await t.pump();
    expect(find.byKey(const ValueKey('chapterSelectBar')), findsNothing);
    await t.pump(const Duration(seconds: 7));
  });
}
