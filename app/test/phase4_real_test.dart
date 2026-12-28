import 'package:anivio/data/account_scope.dart';
// Phase 4: player + reader + downloads + AI wiring, all against
// fakes — no network, no engine, no secure storage.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/continuation.dart';
import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/downloads/real_download_engine.dart';
import 'fake_download_engine.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/reading_progress.dart';
import 'package:anivio/data/skip_intro.dart';
import 'package:anivio/data/mia_repository.dart';
import 'package:anivio/data/repositories/comments_repository.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/player/player_backend.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/mia_reference.dart';
import 'package:anivio/screens/continue_manga_card.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:anivio/screens/reader_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

/// AniSkip seam: a real OP that starts after a cold open
/// (1:05..2:35) — the shape the old fixed 0:00..1:30 guess failed.
class _FakeSkipIntro implements SkipIntroSource {
  _FakeSkipIntro(this.interval);
  final SkipInterval? interval;
  final List<(int?, int)> asked = [];
  @override
  Future<void> prefetch(int? anilistId) async {}
  @override
  Future<SkipInterval?> introFor({
    required int? anilistId,
    required int episode,
    Duration episodeLength = Duration.zero,
  }) async {
    asked.add((anilistId, episode));
    return interval;
  }
}

const _op = SkipInterval(
  start: Duration(seconds: 65),
  end: Duration(seconds: 155),
);

Widget _host(Widget child) =>
    MaterialApp(debugShowCheckedModeBanner: false, home: child);

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

/// Sheet entrance/exit are real animations (340ms full-height rise,
/// spring exit): a mounting frame first, then stepped time for the
/// rise/spring to finish. One pump() leaves the sheet a full
/// sheet-height below the edge, so taps on its rows miss.
Future<void> _settleSheet(WidgetTester t) async {
  await t.pump();
  for (var i = 0; i < 7; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

class _RecordingDownloads extends FakeDownloadEngine {
  final List<(String, int, String)> enqueued = [];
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
    enqueued.add((title, episode, url));
    return null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Prefs.skipIntro = true;
    Prefs.autoplayNext = false;
    Prefs.dataSaver = false;
  });

  group('player variant selection', () {
    test('MKV is never the default while MP4 exists', () {
      final mkv = fakeVariant('1080p', url: 'https://x/1080.mkv');
      final mp4 = fakeVariant('720p');
      expect(
        playerDefaultVariant([mkv, mp4], dataSaver: false).quality,
        '720p',
      );
    });

    test('data saver caps the default tier at 480p', () {
      final variants = [
        fakeVariant('1080p'),
        fakeVariant('720p'),
        fakeVariant('480p'),
      ];
      expect(playerDefaultVariant(variants, dataSaver: true).quality, '480p');
      expect(playerDefaultVariant(variants, dataSaver: false).quality, '720p'); // fast start, 1080p in sheet
    });

    test('headers are forwarded, MediaFire gets a browser UA', () {
      final s = fakeVariant(
        '720p',
        url: 'https://download.mediafire.com/file.mp4',
        hardsub: true,
        headers: const {'Cookie': 'session=abc'},
      );
      final headers = MediaKitBackend.headersForStream(s)!;
      expect(headers['Cookie'], 'session=abc');
      expect(headers['User-Agent'], contains('Mozilla'));
      final plain = fakeVariant(
        '720p',
        headers: const {'Referer': 'https://x/'},
      );
      expect(MediaKitBackend.headersForStream(plain), {
        'Referer': 'https://x/',
      });
    });
  });

  group('player screen', () {
    Future<(FakeStreamSource, FakePlayerBackend)> pumpPlayer(
      WidgetTester t, {
      List<PlayableStream>? variants,
      Object? streamsError,
      int mediaId = 4201,
      CommentsSource? comments,
      DownloadEngine? downloads,
      bool landscape = false,
      bool watch = true,
      SkipInterval? op = _op,
    }) async {
      _phone(t);
      if (landscape) t.view.physicalSize = const Size(874, 402);
      final source = FakeStreamSource()
        ..variants = variants ?? [fakeVariant('720p'), fakeVariant('480p')]
        ..streamsError = streamsError;
      final backend = FakePlayerBackend();
      await t.pumpWidget(
        _host(
          ReferencePlayerScreen(
            args: PlayerArgs(mediaId: mediaId, title: 'Test Show', episode: 1),
            onBack: () {},
            source: source,
            backend: backend,
            comments: comments ?? (FakeCommentsSource()..signedIn = false),
            downloads: downloads,
            skipIntroSource: _FakeSkipIntro(op),
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      // Approved pre-play flow: nothing opens until «مشاهدة».
      if (watch &&
          find.byKey(const ValueKey('watchButton')).evaluate().isNotEmpty) {
        await t.tap(find.byKey(const ValueKey('watchButton')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
      }
      return (source, backend);
    }

    testWidgets('opens the best Arabic variant, no provider names', (t) async {
      // Landscape: portrait playing is simple only (no title block).
      final (_, backend) = await pumpPlayer(t, landscape: true);
      expect(backend.opened.single.quality, '720p');
      expect(find.text('Test Show'), findsWidgets);
      expect(find.textContaining('fake'), findsNothing);
      // Preview: CC badge always in landscape; hardsub has no fake track.
      expect(find.byKey(const ValueKey('subtitleToggle')), findsNothing);
      expect(backend.subtitlesSet.last, isNull);
    });

    testWidgets('gear sheet switches quality at the saved position', (t) async {
      final (_, backend) = await pumpPlayer(t, landscape: true);
      backend.setPosition(const Duration(minutes: 5));
      await t.tap(find.byKey(const ValueKey('gearButton')));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.text('إعدادات المشغّل'), findsOneWidget);
      expect(find.text('الجودة'), findsOneWidget);
      expect(find.text('السرعة'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('gearQuality')));
      await t.pump();
      await t.tap(find.byKey(const ValueKey('quality480p')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(backend.opened.last.quality, '480p');
      expect(backend.seeks, contains(const Duration(minutes: 5)));
    });

    testWidgets('engine failure silently tries the next variant', (t) async {
      final (_, backend) = await pumpPlayer(t);
      backend.fail('host dead');
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(backend.opened.map((v) => v.quality), ['720p', '480p']);
      expect(find.byKey(const ValueKey('playerError')), findsNothing);
    });

    testWidgets('soft Arabic VTT attaches and toggles off', (t) async {
      final track = SubtitleTrack(
        lang: 'ar',
        label: 'العربية',
        loadSrt: () async => 'WEBVTT\n',
      );
      final (_, backend) = await pumpPlayer(
        t,
        landscape: true,
        variants: [
          fakeVariant('720p', hardsub: false, subtitles: [track]),
        ],
      );
      expect(backend.subtitlesSet.last?.lang, 'ar');
      await t.tap(find.byKey(const ValueKey('subtitleToggle')));
      await _settleSheet(t);
      expect(find.text('التحكم بالترجمة'), findsOneWidget);
      await t.tap(find.text('إظهار الترجمة'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(backend.subtitlesSet.last, isNull);
    });

    testWidgets('no Arabic source is the honest unavailable state', (t) async {
      await pumpPlayer(t, streamsError: const NoArabicSourceException());
      expect(find.byKey(const ValueKey('playerUnavailable')), findsOneWidget);
      expect(find.textContaining('ترجمة عربية'), findsWidgets);
    });

    testWidgets('resume position is restored', (t) async {
      SharedPreferences.setMockInitialValues({
        AccountScope.key('player_resume_v1'): jsonEncode({
          '4202': {'1': 300},
        }),
      });
      final (_, backend) = await pumpPlayer(t, mediaId: 4202);
      expect(backend.seeks, contains(const Duration(seconds: 300)));
      // Portrait: the resume prompt is page content below the
      // video, never an overlay over the rotate row.
      final resume = find.text('أكمل من حيث توقفت');
      expect(resume, findsOneWidget);
      final rotate = find.byKey(const ValueKey('rotateButton'));
      expect(t.getRect(resume).top, greaterThan(t.getRect(rotate).bottom));
    });

    testWidgets(
      'skip button only inside the real OP, seeks to its real end',
      (t) async {
        Prefs.skipIntro = false; // OFF by default: manual button
        final (_, backend) = await pumpPlayer(t, landscape: true);
        await t.pump();
        // Cold open before the OP (1:05): no button — the old fixed
        // first-90s window showed one here and skipped story.
        backend.setPosition(const Duration(seconds: 10));
        await t.pump();
        expect(find.byKey(const ValueKey('skipIntro')), findsNothing);
        // Inside the opening: button shows, tap lands at 2:35.
        backend.setPosition(const Duration(seconds: 90));
        await t.pump();
        expect(find.byKey(const ValueKey('skipIntro')), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('skipIntro')));
        await t.pump();
        expect(backend.seeks, contains(const Duration(seconds: 155)));
        expect(backend.seeks, isNot(contains(const Duration(seconds: 90))));
      },
    );

    testWidgets('auto skip-intro seeks past the real OP when on', (t) async {
      Prefs.skipIntro = true;
      final (_, backend) = await pumpPlayer(t, landscape: true);
      await t.pump();
      // Cold open plays untouched; entering the OP skips to its end.
      backend.setPosition(const Duration(seconds: 10));
      await t.pump();
      expect(backend.seeks, isEmpty);
      backend.setPosition(const Duration(seconds: 70));
      await t.pump();
      expect(backend.seeks, contains(const Duration(seconds: 155)));
      expect(find.byKey(const ValueKey('skipIntro')), findsNothing);
    });

    testWidgets('no AniSkip interval: no button, no auto-skip, no guess', (
      t,
    ) async {
      Prefs.skipIntro = true;
      final (_, backend) = await pumpPlayer(t, landscape: true, op: null);
      await t.pump();
      backend.setPosition(const Duration(seconds: 10));
      await t.pump();
      expect(find.byKey(const ValueKey('skipIntro')), findsNothing);
      expect(backend.seeks, isEmpty);
      Prefs.skipIntro = false;
      backend.setPosition(const Duration(seconds: 45));
      await t.pump();
      expect(find.byKey(const ValueKey('skipIntro')), findsNothing);
      expect(backend.seeks, isEmpty);
    });

    testWidgets('completion marks watched and offers the next episode', (
      t,
    ) async {
      final (_, backend) =
          await pumpPlayer(t, mediaId: 4203, landscape: true);
      backend.complete();
      await t.pump();
      expect(historyStore.isWatched(4203, 1), isTrue);
      expect(find.text('الحلقة التالية'), findsOneWidget);
      expect(find.text('تشغيل الآن'), findsOneWidget);
    });

    testWidgets('episodes sheet switches episode', (t) async {
      final (source, _) = await pumpPlayer(t, landscape: true);
      await t.tap(find.byKey(const ValueKey('episodesButton')));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(find.byKey(const ValueKey('episode2')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(source.streamsAsked, contains(2));
    });

    testWidgets('comments are episode-pinned and postable', (t) async {
      final comments = FakeCommentsSource()
        ..signedIn = true
        ..comments = [
          EpisodeComment('c1', 'u1', 'سارة', 'حلقة قوية', DateTime.now()),
        ];
      await pumpPlayer(t, comments: comments);
      await t.scrollUntilVisible(
        find.text('حلقة قوية'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('حلقة قوية'), findsOneWidget);
      expect(comments.calls.first, contains(':episode:1:'));
    });

    testWidgets('watch-with-friends asks sign-in when signed out', (t) async {
      await pumpPlayer(t, landscape: true);
      await t.tap(find.byKey(const ValueKey('watchTogether')));
      await t.pump();
      expect(find.text('سجّل دخولك أولًا'), findsOneWidget);
    });

    testWidgets('download button enqueues the episode file', (t) async {
      final downloads = _RecordingDownloads();
      // Download lives in the pre-play player area now.
      await pumpPlayer(t, downloads: downloads, watch: false);
      await t.tap(find.byKey(const ValueKey('downloadEpisode')));
      await t.pump();
      expect(downloads.enqueued.single.$2, 1);
      expect(downloads.enqueued.single.$3, contains('720p'));
    });
  });

  group('reader screen', () {
    List<Chapter> chapters() => const [
      Chapter('fareeqx|ch1', '1', '', 0, language: 'ar'),
      Chapter('fareeqx|ch2', '2', '', 0, language: 'ar'),
    ];

    Future<void> pumpReader(
      WidgetTester t, {
      List<Chapter>? chapterList,
      int mediaId = 4301,
    }) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({'reader_hint_seen': true});
      await t.pumpWidget(
        _host(
          ReferenceReaderScreen(
            args: ReaderArgs(mediaId: mediaId, title: 'Test Manga', chapter: 1),
            onBack: () {},
            chaptersLoader: (_) async => chapterList ?? chapters(),
            pagesLoader: (c) async => [
              for (var i = 0; i < 3; i++)
                ChapterPage(index: i, url: 'https://x/${c.number}/$i.jpg'),
            ],
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('pages load; transition page flows into next chapter', (t) async {
      await pumpReader(t);
      expect(find.text('Test Manga'), findsOneWidget);
      expect(find.textContaining('/ 3'), findsOneWidget);
      await t.scrollUntilVisible(find.text('انتهى الفصل 1'), 300);
      expect(find.text('الفصل التالي'), findsOneWidget);
      // Scrolling through the black transition page to the bottom
      // opens the next chapter directly (seamless flow).
      await t.ensureVisible(find.text('الفصل التالي'));
      await t.pump();
      await t.drag(find.byType(Scrollable).first, const Offset(0, -400));
      await t.pump(const Duration(milliseconds: 600));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('الفصل 2'), findsWidgets);
    });

    testWidgets('mode switch to paged and chapter dropdown switch', (t) async {
      await pumpReader(t, mediaId: 4302);
      // Mode lives in the settings sheet behind the bottom gear.
      await t.tap(find.byKey(const ValueKey('readerSettingsGear')));
      await _settleSheet(t);
      await t.tap(find.text('صفحات'));
      await t.pump();
      // Close the sheet via its backdrop (spring exit: the scrim
      // blocks the pill until it settles), then switch chapter
      // from the top chapter-title pill dropdown.
      await t.tapAt(const Offset(200, 120));
      await _settleSheet(t);
      await t.tap(find.byKey(const ValueKey('readerChapterPill')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 250));
      await t.tap(find.byKey(const ValueKey('chapter2')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('الفصل 2'), findsWidgets);
    });

    testWidgets('tap toggles chrome; double-tap zoom in place toggles', (t) async {
      await pumpReader(t, mediaId: 4305);
      await t.pump(const Duration(seconds: 2));
      bool topChromeHidden() => t
          .widget<IgnorePointer>(find.byKey(const ValueKey('readerTopChrome')))
          .ignoring;
      expect(topChromeHidden(), isFalse);
      // Accidental centre tap hides chrome (page pill stays); next
      // centre tap brings it back (never a stuck black screen).
      await t.tapAt(const Offset(200, 180));
      await t.pump(const Duration(milliseconds: 400));
      expect(topChromeHidden(), isTrue);
      expect(find.byKey(const ValueKey('readerPagePill')), findsOneWidget);
      await t.tapAt(const Offset(200, 180));
      await t.pump(const Duration(milliseconds: 1000));
      expect(topChromeHidden(), isFalse);
      // In-place zoom: double-tap zooms that page where it sits
      // (transform-only layer over its exact rect, no black
      // overlay, no hint bar, scroll locked while zoomed);
      // double-tap again exits in place and unlocks scrolling.
      bool scrollLocked() =>
          t.widget<ListView>(find.byType(ListView).first).physics
              is NeverScrollableScrollPhysics;
      expect(scrollLocked(), isFalse);
      await t.tapAt(const Offset(200, 180));
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(const Offset(200, 180));
      await t.pump(const Duration(milliseconds: 400));
      expect(scrollLocked(), isTrue);
      expect(find.textContaining('للإغلاق'), findsNothing);
      await t.tapAt(const Offset(200, 180));
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(const Offset(200, 180));
      await t.pump(const Duration(milliseconds: 1000));
      expect(scrollLocked(), isFalse);
      // Chrome may be hidden by the zoom taps; a centre tap
      // brings it back (never a stuck black screen).
      if (topChromeHidden()) {
        await t.tapAt(const Offset(200, 180));
        await t.pump(const Duration(milliseconds: 1000));
      }
      expect(topChromeHidden(), isFalse);
    });

    testWidgets('no Arabic chapters is honestly unavailable', (t) async {
      await pumpReader(t, chapterList: const [], mediaId: 4303);
      expect(find.byKey(const ValueKey('readerUnavailable')), findsOneWidget);
    });

    testWidgets('handed chapter list opens pages with no re-search', (
      t,
    ) async {
      var searches = 0;
      _phone(t);
      SharedPreferences.setMockInitialValues({'reader_hint_seen': true});
      await t.pumpWidget(
        _host(
          ReferenceReaderScreen(
            args: ReaderArgs(
              mediaId: 4306,
              title: 'Test Manga',
              chapter: 1,
              chapterId: 'fareeqx|ch1',
              resolvedChapters: chapters(),
            ),
            onBack: () {},
            chaptersLoader: (_) async {
              searches++;
              return const [];
            },
            pagesLoader: (c) async => [
              for (var i = 0; i < 3; i++)
                ChapterPage(index: i, url: 'https://x/${c.number}/$i.jpg'),
            ],
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(searches, 0);
      expect(find.textContaining('/ 3'), findsOneWidget);
    });

    testWidgets('resume restores the saved page', (t) async {
      SharedPreferences.setMockInitialValues({'reader_hint_seen': true});
      await readingProgress.save(
        4304,
        const ReadingPosition('fareeqx|ch1', '1', 1.0),
      );
      _phone(t);
      await t.pumpWidget(
        _host(
          ReferenceReaderScreen(
            args: const ReaderArgs(
              mediaId: 4304,
              title: 'Test Manga',
              chapter: 1,
            ),
            onBack: () {},
            chaptersLoader: (_) async => chapters(),
            pagesLoader: (c) async => [
              for (var i = 0; i < 3; i++)
                ChapterPage(index: i, url: 'https://x/$i.jpg'),
            ],
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('3 / 3'), findsOneWidget);
    });
  });

  group('downloads engine', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('anivio_dl_test');
    });
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('episode downloads to disk and survives a restart', () async {
      final client = MockClient.streaming((request, body) async {
        return http.StreamedResponse(
          Stream.value(List.filled(2048, 7)),
          200,
          contentLength: 2048,
        );
      });
      final engine = RealDownloadEngine(wifiAvailable: () async => true, wifiChanges: const Stream<bool>.empty(), rootOverride: tmp, client: client);
      engine.start();
      final done = engine.events.firstWhere((e) => e is DownloadCompleted);
      final item = await engine.enqueueEpisode(
        mediaId: 1,
        title: 'Test Show',
        poster: '',
        episode: 1,
        url: 'https://cdn.example/ep1.mp4',
        hardsub: true,
        headers: const {'Cookie': 'session=abc'},
        quality: '720p',
      );
      await done.timeout(const Duration(seconds: 10));
      expect(engine.completed.single.id, item!.id);
      final file = File(item.filePath!);
      expect(await file.length(), 2048);
      expect(engine.storage.anime, greaterThan(0));
      engine.dispose();

      // Restart: registry reloads the completed item.
      final engine2 = RealDownloadEngine(wifiAvailable: () async => true, wifiChanges: const Stream<bool>.empty(), rootOverride: tmp, client: client);
      engine2.start();
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(engine2.completed.single.title, 'Test Show');
      expect(
        engine2.completedFor(DownloadKind.episode, 'Test Show', 1),
        isNotNull,
      );
      engine2.dispose();
    });

    test('failed download resumes with a Range request', () async {
      var attempt = 0;
      String? rangeHeader;
      final controller = StreamController<List<int>>();
      final client2 = MockClient.streaming((request, body) async {
        attempt++;
        if (attempt == 1) {
          scheduleMicrotask(() {
            controller.add(List.filled(1000, 1));
            controller.addError(StateError('connection dropped'));
          });
          return http.StreamedResponse(
            controller.stream,
            200,
            contentLength: 2000,
          );
        }
        rangeHeader = request.headers['Range'];
        return http.StreamedResponse(
          Stream.value(List.filled(1000, 2)),
          206,
          contentLength: 1000,
        );
      });
      final engine = RealDownloadEngine(wifiAvailable: () async => true, wifiChanges: const Stream<bool>.empty(), rootOverride: tmp, client: client2);
      engine.start();
      final failed = engine.events.firstWhere((e) => e is DownloadFailed);
      final item = await engine.enqueueEpisode(
        title: 'Resume Show',
        poster: '',
        episode: 2,
        url: 'https://cdn.example/ep2.mp4',
        hardsub: true,
        quality: '480p',
      );
      await failed.timeout(const Duration(seconds: 10));
      expect(engine.active.single.failed, isTrue);
      final done = engine.events.firstWhere((e) => e is DownloadCompleted);
      engine.resume(item!.id);
      await done.timeout(const Duration(seconds: 10));
      expect(rangeHeader, 'bytes=1000-');
      expect(await File(item.filePath!).length(), 2000);
      engine.dispose();
    });

    test('chapter pages download into a directory', () async {
      final client = MockClient((request) async {
        return http.Response.bytes(List.filled(512, 3), 200);
      });
      final engine = RealDownloadEngine(wifiAvailable: () async => true, wifiChanges: const Stream<bool>.empty(), rootOverride: tmp, client: client);
      engine.start();
      final done = engine.events.firstWhere((e) => e is DownloadCompleted);
      final item = await engine.enqueueChapter(
        title: 'Test Manga',
        poster: '',
        chapter: 5,
        pages: [
          for (var i = 0; i < 3; i++)
            ChapterPage(index: i, url: 'https://x/p$i.jpg'),
        ],
      );
      await done.timeout(const Duration(seconds: 10));
      final dir = Directory(item!.filePath!);
      final files = await dir.list().toList();
      expect(files.length, 3);
      expect(engine.storage.manga, greaterThan(0));
      engine.dispose();
    });

    test('manga pages call carries title and chapter for failover', () async {
      Uri? seen;
      final backend = BackendClient(
        ApiClient(
          client: MockClient((request) async {
            seen = request.url;
            return http.Response(jsonEncode({'pages': [], 'headers': {}}), 200);
          }),
        ),
        baseUrlOverride: 'https://backend.example.com',
      );
      await backend.mangaPages(
        'fareeqx',
        'ch-9',
        mangaTitle: 'Solo Leveling',
        chapterNumber: '9',
      );
      expect(seen!.path, '/manga/fareeqx/chapter/ch-9/pages');
      expect(seen!.queryParameters['manga_title'], 'Solo Leveling');
      expect(seen!.queryParameters['chapter_number'], '9');
    });
  });

  group('Mia screen', () {
    testWidgets('guest mode banner, no setup/key UI', (t) async {
      _phone(t);
      final repo = FakeMiaRepo();
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      expect(find.byType(TextField), findsOneWidget);
      expect(find.textContaining('مفتاح'), findsNothing);
      expect(find.textContaining('مزوّد'), findsNothing);
    });

    testWidgets('reply shows and nothing persists locally', (t) async {
      _phone(t);
      SharedPreferences.setMockInitialValues({});
      final repo = FakeMiaRepo(signedIn: true)..reply = 'جرّب Frieren';
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.enterText(find.byType(TextField).first, 'رشح لي شيء');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text('جرّب Frieren'), findsOneWidget);
      final p = await SharedPreferences.getInstance();
      expect(p.getString('ai_chat_v1'), isNull);
    });

    testWidgets('failure is plain Arabic with retry', (t) async {
      _phone(t);
      final repo = FakeMiaRepo(signedIn: true)
        ..error = const MiaFailure(
          'طلبات هلبا في وقت قصير. استنى شوية وحاول مرة ثانية.',
        );
      await t.pumpWidget(_host(ReferenceMiaScreen(onBack: () {}, repo: repo)));
      await t.pump();
      await t.enterText(find.byType(TextField).first, 'رشح لي عمل');
      await t.testTextInput.receiveAction(TextInputAction.send);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('طلبات هلبا'), findsOneWidget);
      expect(find.text('إعادة المحاولة'), findsOneWidget);
    });

    testWidgets('voice input asks Mia', (t) async {
      _phone(t);
      final repo = FakeMiaRepo()..reply = 'تمام';
      await t.pumpWidget(
        _host(
          ReferenceMiaScreen(
            onBack: () {},
            repo: repo,
            voiceInput: () async => 'رشح لي أكشن',
          ),
        ),
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('miaMic')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(repo.questions.single, 'رشح لي أكشن');
      expect(find.text('تمام'), findsOneWidget);
    });
  });

  group('continue in manga', () {
    testWidgets('verified offer opens the reader at the chapter', (t) async {
      _phone(t);
      ReaderArgs? opened;
      final service = _FakeContinuation(
        const ContinuationOffer(
          source: SourceMedia(
            id: 99,
            title: 'Test Manga',
            kind: SourceKind.manga,
          ),
          confidence: ContinuationConfidence.verified,
          startChapter: '42',
          fromEpisode: 12,
        ),
      );
      await t.pumpWidget(
        _host(
          ContinueMangaCard(
            anime: const Media('Test Show', '', id: 4401, episodes: 12),
            service: service,
            onOpenReader: (a) => opened = a,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('42'), findsWidgets);
      await t.tap(find.text('Continue from the manga').last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(opened, isNull);
      await t.tap(find.text('Continue'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(opened?.chapter, 42);
      expect(opened?.title, 'Test Manga');
    });

    testWidgets('uncertain offer is hidden entirely', (t) async {
      _phone(t);
      final service = _FakeContinuation(
        const ContinuationOffer(
          source: SourceMedia(
            id: 99,
            title: 'Test Manga',
            kind: SourceKind.manga,
          ),
          confidence: ContinuationConfidence.estimate,
          startChapter: '40',
        ),
      );
      await t.pumpWidget(
        _host(
          ContinueMangaCard(
            anime: const Media('Test Show', '', id: 4402, episodes: 12),
            service: service,
            chaptersLoader: (_) async => const [],
            onOpenReader: (_) {},
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('40'), findsNothing);
      expect(find.text('Continue from the manga'), findsNothing);
    });
  });
}

class _FakeContinuation extends ContinuationService {
  _FakeContinuation(this.offer)
    : super(_NoSource(), _NoBreakpoints(), ContinuationStore());
  final ContinuationOffer? offer;
  @override
  Future<ContinuationOffer?> offerFor(Media anime) async => offer;
  @override
  Future<void> rememberChoice(int animeId, String chapter) async {}
}

class _NoSource implements SourceMediaLookup {
  @override
  Future<SourceMedia?> sourceMedia(int animeId) async => null;
}

class _NoBreakpoints implements AnimeBreakpointLookup {
  @override
  Future<MangainfoAnime?> animeForTitle(String title) async => null;
}
