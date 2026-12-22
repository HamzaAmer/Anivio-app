// Approved player flow (2026-12-14): pre-play «مشاهدة»/«تحميل»,
// download in place with progress/pause/cancel, then «تم التنزيل» /
// «مشاهدة الآن» from disk; portrait simple only, landscape full;
// rotation preserves position/state. Fakes only.
import 'dart:async';

import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/typed_models.dart' show ChapterPage;
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

class _FakeDownloads extends ChangeNotifier implements DownloadEngine {
  final List<DownloadItem> _active = [];
  final List<DownloadItem> _completed = [];
  final List<String> calls = [];
  int _seq = 0;

  @override
  List<DownloadItem> get active => _active;
  @override
  List<DownloadItem> get queued => const [];
  @override
  List<DownloadItem> get completed => _completed;
  @override
  DownloadSettings get settings => const DownloadSettings();
  @override
  StorageUsage get storage => const StorageUsage(anime: 0, manga: 0, other: 0);
  @override
  Stream<DownloadEvent> get events => const Stream.empty();

  void completeActive() {
    final item = _active.removeAt(0);
    item
      ..downloadedMB = item.sizeMB
      ..hardsub = true
      ..filePath = '/tmp/ep${item.unit}.mp4';
    _completed.add(item);
    notifyListeners();
  }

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
    calls.add('enqueue:$episode:$url:${headers['Cookie']}');
    final item = DownloadItem(
      id: ++_seq,
      title: title,
      poster: poster,
      kind: DownloadKind.episode,
      no: episode,
      quality: quality,
      sizeMB: 200,
      downloadedMB: 50,
      mediaId: mediaId,
    );
    _active.add(item);
    notifyListeners();
    return item;
  }

  @override
  void pause(int id) {
    calls.add('pause:$id');
    _active.firstWhere((i) => i.id == id).paused = true;
    notifyListeners();
  }

  @override
  void resume(int id) {
    calls.add('resume:$id');
    _active.firstWhere((i) => i.id == id).paused = false;
    notifyListeners();
  }

  @override
  void cancel(int id) {
    calls.add('cancel:$id');
    _active.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  @override
  DownloadItem? completedFor(
    DownloadKind kind,
    String title,
    num unit, {
    int? mediaId,
  }) {
    for (final i in _completed) {
      if (i.kind == kind && i.title == title && i.unit == unit) return i;
    }
    return null;
  }

  @override
  void start() {}
  @override
  void removeFromQueue(int id) => cancel(id);
  @override
  void promote(int id) {}
  @override
  void deleteCompleted(int id) {}
  @override
  void deleteAllCompleted() {}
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
  Future<DownloadItem?> enqueueChapter({
    int? mediaId,
    required String title,
    required String poster,
    required num chapter,
    required List<ChapterPage> pages,
  }) async => null;
  @override
  bool deleteCompletedFor(
    DownloadKind kind,
    String title,
    num unit, {
    int? mediaId,
  }) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Prefs.skipIntro = false;
    Prefs.autoplayNext = false;
    Prefs.dataSaver = false;
  });

  Future<(FakePlayerBackend, _FakeDownloads)> pump(
    WidgetTester t, {
    bool landscape = false,
  }) async {
    t.view.physicalSize = landscape
        ? const Size(874, 402)
        : const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final source = FakeStreamSource()
      ..variants = [
        fakeVariant('720p', headers: const {'Cookie': 'session=abc'}),
        fakeVariant('480p'),
      ];
    final backend = FakePlayerBackend();
    final downloads = _FakeDownloads();
    await t.pumpWidget(
      MaterialApp(
        home: ReferencePlayerScreen(
          args: const PlayerArgs(mediaId: 9902, title: 'Test Show', episode: 1),
          onBack: () {},
          source: source,
          backend: backend,
          comments: FakeCommentsSource()..signedIn = false,
          downloads: downloads,
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    return (backend, downloads);
  }

  testWidgets('choice first: nothing opens until مشاهدة', (t) async {
    final (backend, _) = await pump(t);
    expect(find.byKey(const ValueKey('watchButton')), findsOneWidget);
    expect(find.byKey(const ValueKey('downloadEpisode')), findsOneWidget);
    expect(find.text('مشاهدة'), findsOneWidget);
    expect(find.text('تنزيل'), findsOneWidget);
    expect(find.textContaining('720p'), findsWidgets);
    expect(backend.opened, isEmpty);
    await t.tap(find.byKey(const ValueKey('watchButton')));
    await t.pump();
    expect(backend.opened.single.quality, '720p');
    expect(backend.opened.single.headers['Cookie'], 'session=abc');
  });

  testWidgets('download in place: progress, pause, cancel, back to choice', (
    t,
  ) async {
    final (backend, downloads) = await pump(t);
    await t.tap(find.byKey(const ValueKey('downloadEpisode')));
    await t.pump();
    expect(downloads.calls.single, contains('enqueue:1:'));
    expect(downloads.calls.single, contains('session=abc'));
    expect(find.byKey(const ValueKey('downloadProgress')), findsOneWidget);
    expect(find.textContaining('25%'), findsOneWidget);
    expect(backend.opened, isEmpty);

    await t.tap(find.byKey(const ValueKey('downloadPause')));
    await t.pump();
    expect(downloads.calls.last, startsWith('pause:'));
    expect(find.textContaining('متوقف مؤقتًا'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('downloadPause')));
    await t.pump();
    expect(downloads.calls.last, startsWith('resume:'));

    await t.tap(find.byKey(const ValueKey('downloadCancel')));
    await t.pump();
    expect(downloads.calls.last, startsWith('cancel:'));
    expect(find.byKey(const ValueKey('downloadEpisode')), findsOneWidget);
  });

  testWidgets('completed download: تم التنزيل then مشاهدة الآن from disk', (
    t,
  ) async {
    final (backend, downloads) = await pump(t);
    await t.tap(find.byKey(const ValueKey('downloadEpisode')));
    await t.pump();
    downloads.completeActive();
    await t.pump();
    expect(find.byKey(const ValueKey('downloadedLabel')), findsOneWidget);
    expect(find.textContaining('تم التنزيل'), findsOneWidget);
    expect(find.text('مشاهدة الآن'), findsOneWidget);
    expect(find.byKey(const ValueKey('downloadEpisode')), findsNothing);
    await t.tap(find.byKey(const ValueKey('watchButton')));
    await t.pump();
    expect(backend.opened.single.url, '/tmp/ep1.mp4');
  });

  testWidgets(
    'portrait rotate only; landscape full; rotation keeps state',
    (t) async {
      final (backend, _) = await pump(t);
      await t.tap(find.byKey(const ValueKey('watchButton')));
      await t.pump();
      backend.setPosition(const Duration(minutes: 5));
      await t.pump();
      // Portrait (Hamza's rule): the rotate button is the ONLY
      // button, beside the seek bar and time. No play/pause, ±10,
      // episodes, CC, gear, lock or watch-with-friends.
      expect(find.byKey(const ValueKey('rotateButton')), findsOneWidget);
      expect(find.byKey(const ValueKey('scrubBar')), findsOneWidget);
      expect(find.byKey(const ValueKey('playPause')), findsNothing);
      expect(find.byKey(const ValueKey('gearButton')), findsNothing);
      expect(find.byKey(const ValueKey('episodesButton')), findsNothing);
      expect(find.byKey(const ValueKey('subtitleToggle')), findsNothing);
      expect(find.byKey(const ValueKey('watchTogether')), findsNothing);
      expect(find.byKey(const ValueKey('lockPlayer')), findsNothing);
      expect(find.byKey(const ValueKey('skipIntro')), findsNothing);

      // Rotate to landscape (same State/backend): full pinned chrome,
      // position preserved, nothing re-opened.
      t.view.physicalSize = const Size(874, 402);
      await t.pump();
      expect(find.byKey(const ValueKey('gearButton')), findsOneWidget);
      expect(find.byKey(const ValueKey('episodesButton')), findsOneWidget);
      expect(find.byKey(const ValueKey('watchTogether')), findsOneWidget);
      expect(find.byKey(const ValueKey('lockPlayer')), findsOneWidget);
      expect(find.byKey(const ValueKey('playPause')), findsOneWidget);
      expect(find.byKey(const ValueKey('rotateButton')), findsOneWidget);
      expect(backend.opened, hasLength(1));
      expect(backend.position, const Duration(minutes: 5));
      expect(backend.playing, isTrue);

      // Back to portrait: rotate only again, same position/state.
      t.view.physicalSize = const Size(402, 874);
      await t.pump();
      expect(find.byKey(const ValueKey('rotateButton')), findsOneWidget);
      expect(find.byKey(const ValueKey('gearButton')), findsNothing);
      expect(find.byKey(const ValueKey('episodesButton')), findsNothing);
      expect(backend.position, const Duration(minutes: 5));
      expect(backend.opened, hasLength(1));
    },
  );
}
