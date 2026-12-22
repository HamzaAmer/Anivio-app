// Perf isolation (2026-12-21): backend progress ticks rebuild only
// the scrub bar / time label, the episodes sheet builds lazily
// around the current episode, and download progress rebuilds only
// the storage/active cards while completed groups build lazily.
// Widget-instance identity is the probe: a subtree the parent did
// not rebuild keeps the identical widget object.
import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/skip_intro.dart';
import 'package:anivio/data/typed_models.dart' show ChapterPage;
import 'package:anivio/screens/downloads_reference.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

class _NoIntro implements SkipIntroSource {
  @override
  Future<void> prefetch(int? anilistId) async {}
  @override
  Future<SkipInterval?> introFor({
    required int? anilistId,
    required int episode,
    Duration episodeLength = Duration.zero,
  }) async => null;
}

/// Downloads double with a long completed list and one active item
/// whose progress the test drives by hand.
class _FakeDownloads extends ChangeNotifier implements DownloadEngine {
  _FakeDownloads() {
    active.add(
      DownloadItem(
        id: 1,
        title: 'Active Show',
        poster: '',
        kind: DownloadKind.episode,
        no: 1,
        quality: '720p',
        sizeMB: 200,
        downloadedMB: 50,
      ),
    );
    for (var i = 0; i < 100; i++) {
      completed.add(
        DownloadItem(
          id: 100 + i,
          title: 'Done Show $i',
          poster: '',
          kind: DownloadKind.episode,
          no: 1,
          quality: '720p',
          sizeMB: 100,
          downloadedMB: 100,
        ),
      );
    }
  }

  @override
  final List<DownloadItem> active = [];
  @override
  List<DownloadItem> get queued => const [];
  @override
  final List<DownloadItem> completed = [];
  @override
  DownloadSettings get settings => const DownloadSettings();
  @override
  StorageUsage get storage => StorageUsage(
    anime: active.fold(0, (a, i) => a + i.downloadedMB),
    manga: 0,
    other: 0,
  );
  @override
  Stream<DownloadEvent> get events => const Stream.empty();

  void progress(double downloadedMB) {
    active.single.downloadedMB = downloadedMB;
    notifyListeners();
  }

  @override
  void start() {}
  @override
  void pause(int id) {}
  @override
  void resume(int id) {}
  @override
  void cancel(int id) {}
  @override
  void removeFromQueue(int id) {}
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
  }) async => null;
  @override
  DownloadItem? completedFor(DownloadKind kind, String title, num unit, {int? mediaId}) =>
      null;
  @override
  bool deleteCompletedFor(DownloadKind kind, String title, num unit, {int? mediaId}) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Prefs.skipIntro = false;
    Prefs.autoplayNext = false;
    Prefs.dataSaver = false;
  });

  testWidgets(
    'player tick updates time without rebuilding chrome; '
    'episodes sheet is lazy around current',
    (t) async {
      t.view.physicalSize = const Size(874, 402);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final source = FakeStreamSource()
        ..episodeNumbers = [for (var i = 1; i <= 200; i++) i]
        ..variants = [fakeVariant('720p')];
      final backend = FakePlayerBackend();
      await t.pumpWidget(
        MaterialApp(
          home: ReferencePlayerScreen(
            args: const PlayerArgs(
              mediaId: 9902,
              title: 'Test Show',
              episode: 150,
            ),
            onBack: () {},
            source: source,
            backend: backend,
            comments: FakeCommentsSource()..signedIn = false,
            downloads: _FakeDownloads(),
            skipIntroSource: _NoIntro(),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(find.byKey(const ValueKey('watchButton')));
      await t.pump();
      backend.setPosition(const Duration(minutes: 1));
      await t.pump();
      await t.pump();

      final chromeBefore = find
          .byKey(const ValueKey('episodesButton'))
          .evaluate()
          .single
          .widget;
      // Tick-only notify: time label moves, chrome is not rebuilt.
      backend.setPosition(const Duration(minutes: 2));
      await t.pump();
      expect(find.text('2:00 / 24:00'), findsOneWidget);
      expect(
        identical(
          chromeBefore,
          find.byKey(const ValueKey('episodesButton')).evaluate().single.widget,
        ),
        isTrue,
      );

      // Structural notify (pause) still rebuilds the chrome.
      await backend.pause();
      await t.pump();
      expect(
        identical(
          chromeBefore,
          find.byKey(const ValueKey('episodesButton')).evaluate().single.widget,
        ),
        isFalse,
      );
      await backend.play();
      await t.pump();

      // Episodes sheet: lazy window parked at the current episode.
      await t.tap(find.byKey(const ValueKey('episodesButton')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 350));
      expect(find.byKey(const ValueKey('episode150')), findsOneWidget);
      expect(find.byKey(const ValueKey('episode1')), findsNothing);
      expect(find.byKey(const ValueKey('episode200')), findsNothing);
      expect(find.text('جارٍ المشاهدة'), findsOneWidget);
    },
  );

  testWidgets(
    'downloads progress rebuilds only active/storage; '
    'completed groups are lazy',
    (t) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final engine = _FakeDownloads();
      await t.pumpWidget(
        MaterialApp(
          home: ReferenceDownloadsScreen(engine: engine),
        ),
      );
      await t.pump();
      expect(find.text('25%'), findsOneWidget);
      // Completed section is below the fold: its groups are not built
      // yet (lazy slivers), let alone the hundredth one.
      expect(find.text('Done Show 99'), findsNothing);

      // Scroll the completed head into view, then capture its widget.
      await t.scrollUntilVisible(find.text('المكتمل'), 300);
      await t.pump();
      expect(find.text('Done Show 0'), findsOneWidget);
      expect(find.text('Done Show 99'), findsNothing);
      final headBefore = find.text('المكتمل').evaluate().single.widget;

      // Progress-only notify: active percent updates in place while
      // the completed section is not rebuilt.
      engine.progress(100);
      await t.pump();
      expect(
        identical(
          headBefore,
          find.text('المكتمل').evaluate().single.widget,
        ),
        isTrue,
      );
      await t.scrollUntilVisible(find.text('50%'), -300);
      await t.pump();
      expect(find.text('50%'), findsOneWidget);
    },
  );
}
