// Fix round B: player chrome/gestures + downloads (HLS, no infinite
// preparing). Fakes only — no network, no engine.
import 'dart:async';
import 'dart:io';

import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/downloads/real_download_engine.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/player/player_chrome_widgets.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

Widget _host(Widget child) =>
    MaterialApp(debugShowCheckedModeBanner: false, home: child);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Prefs.skipIntro = false;
    Prefs.autoplayNext = false;
    Prefs.dataSaver = false;
  });

  group('download variant choice', () {
    test('HLS-only episode is downloadable, not unavailable', () {
      final hls = fakeVariant(
        '720p',
        url: 'https://cdn.example/ep10/index.m3u8',
        isM3u8: true,
        headers: const {'Cookie': 'session=abc'},
      );
      final pick = playerDownloadVariant([hls], wantQuality: '720p');
      expect(pick, same(hls));
      expect(pick!.headers['Cookie'], 'session=abc');
    });

    test('MP4 preferred over HLS, MKV last', () {
      final hls = fakeVariant(
        '1080p',
        url: 'https://cdn.example/ep.m3u8',
        isM3u8: true,
      );
      final mp4 = fakeVariant('480p');
      expect(
        playerDownloadVariant([hls, mp4], wantQuality: '720p'),
        same(mp4),
      );
      final mkv = fakeVariant('1080p', url: 'https://cdn.example/ep.mkv');
      expect(
        playerDownloadVariant([mkv, hls], wantQuality: '720p'),
        same(hls),
      );
      expect(playerDownloadVariant(const [], wantQuality: '720p'), isNull);
    });
  });

  group('HLS playlist parsing', () {
    test('master picks the highest-bandwidth variant', () {
      final playlist = parseHlsPlaylist(
        '#EXTM3U\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=800000\nlow/index.m3u8\n'
        '#EXT-X-STREAM-INF:BANDWIDTH=2500000\nhigh/index.m3u8\n',
        Uri.parse('https://cdn.example/ep/master.m3u8'),
      );
      expect(playlist.isMaster, isTrue);
      expect(
        playlist.variantUri.toString(),
        'https://cdn.example/ep/high/index.m3u8',
      );
    });

    test('media playlist: init, key/IV, byte range, sequence', () {
      final playlist = parseHlsPlaylist(
        '#EXTM3U\n'
        '#EXT-X-MEDIA-SEQUENCE:7\n'
        '#EXT-X-MAP:URI="init.mp4",BYTERANGE="100@0"\n'
        '#EXT-X-KEY:METHOD=AES-128,URI="key.bin",IV=0x00000000000000000000000000000007\n'
        '#EXTINF:6,\nseg7.ts\n'
        '#EXT-X-BYTERANGE:500@1000\n'
        '#EXTINF:6,\nseg8.ts\n',
        Uri.parse('https://cdn.example/ep/index.m3u8'),
      );
      expect(playlist.isMaster, isFalse);
      expect(playlist.initUri.toString(), 'https://cdn.example/ep/init.mp4');
      expect(playlist.initRangeLength, 100);
      expect(playlist.segments, hasLength(2));
      expect(playlist.segments.first.sequence, 7);
      expect(
        playlist.segments.first.keyUri.toString(),
        'https://cdn.example/ep/key.bin',
      );
      expect(playlist.segments.first.keyIv!.last, 7);
      expect(playlist.segments.last.byteRangeLength, 500);
      expect(playlist.segments.last.byteRangeOffset, 1000);
      expect(playlist.unsupportedEncryption, isFalse);
    });

    test('SAMPLE-AES is flagged unsupported, never silently saved', () {
      final playlist = parseHlsPlaylist(
        '#EXTM3U\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI="key.bin"\n#EXTINF:6,\na.ts\n',
        Uri.parse('https://cdn.example/ep/index.m3u8'),
      );
      expect(playlist.unsupportedEncryption, isTrue);
    });
  });

  group('real download engine', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('anivio_fixround_b');
    });
    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('HLS segments download and concatenate, headers forwarded',
        () async {
      final seenHeaders = <String, String?>{};
      final client = MockClient((request) async {
        seenHeaders[request.url.path] = request.headers['Cookie'];
        switch (request.url.path) {
          case '/ep/index.m3u8':
            return http.Response(
              '#EXTM3U\n#EXTINF:6,\nseg1.ts\n#EXTINF:6,\nseg2.ts\n',
              200,
              headers: {'content-type': 'application/vnd.apple.mpegurl'},
            );
          case '/ep/seg1.ts':
            return http.Response.bytes(List.filled(100, 1), 200);
          case '/ep/seg2.ts':
            return http.Response.bytes(List.filled(50, 2), 200);
          default:
            return http.Response('nope', 404);
        }
      });
      final engine = RealDownloadEngine(wifiAvailable: () async => true, wifiChanges: const Stream<bool>.empty(), rootOverride: tmp, client: client);
      engine.start();
      final done = engine.events.firstWhere((e) => e is DownloadCompleted);
      final item = await engine.enqueueEpisode(
        title: 'HLS Show',
        poster: '',
        episode: 10,
        url: 'https://cdn.example/ep/index.m3u8',
        hardsub: true,
        headers: const {'Cookie': 'session=abc'},
        quality: '720p',
      );
      await done.timeout(const Duration(seconds: 10));
      expect(item!.filePath, endsWith('.ts'));
      expect(await File(item.filePath!).length(), 150);
      expect(seenHeaders.values, everyElement('session=abc'));
      engine.dispose();
    });

    test('HTML page instead of file fails honestly and frees its slot',
        () async {
      final client = MockClient((request) async {
        if (request.url.path.contains('bad')) {
          return http.Response(
            '<html>challenge</html>',
            200,
            headers: {'content-type': 'text/html'},
          );
        }
        return http.Response.bytes(
          List.filled(64, 3),
          200,
          headers: {'content-type': 'video/mp4'},
        );
      });
      final engine = RealDownloadEngine(wifiAvailable: () async => true, wifiChanges: const Stream<bool>.empty(), rootOverride: tmp, client: client);
      engine.start();
      final events = <DownloadEvent>[];
      final allDone = Completer<void>();
      final sub = engine.events.listen((event) {
        events.add(event);
        if (events.length >= 3 && !allDone.isCompleted) allDone.complete();
      });
      // Two failures occupy both slots; the third must still run.
      await engine.enqueueEpisode(
        title: 'Bad One',
        poster: '',
        episode: 1,
        url: 'https://cdn.example/bad1.mp4',
      hardsub: true,
      );
      await engine.enqueueEpisode(
        title: 'Bad Two',
        poster: '',
        episode: 2,
        url: 'https://cdn.example/bad2.mp4',
      hardsub: true,
      );
      await engine.enqueueEpisode(
        title: 'Good',
        poster: '',
        episode: 3,
        url: 'https://cdn.example/good.mp4',
      hardsub: true,
      );
      await allDone.future.timeout(const Duration(seconds: 10));
      final failures = events.whereType<DownloadFailed>().toList();
      expect(failures, hasLength(2));
      expect(failures.first.reason, contains('صفحة بدل ملف'));
      expect(engine.completed.single.title, 'Good');
      await sub.cancel();
      engine.dispose();
    });

    test('a silent stream times out instead of preparing forever',
        () async {
      final controller = StreamController<List<int>>();
      final client = MockClient.streaming((request, body) async {
        return http.StreamedResponse(controller.stream, 200);
      });
      final engine = RealDownloadEngine(wifiAvailable: () async => true, wifiChanges: const Stream<bool>.empty(),
        rootOverride: tmp,
        client: client,
        requestTimeout: const Duration(milliseconds: 100),
        stallTimeout: const Duration(milliseconds: 100),
      );
      engine.start();
      final failed = engine.events.firstWhere((e) => e is DownloadFailed);
      await engine.enqueueEpisode(
        title: 'Stuck Show',
        poster: '',
        episode: 1,
        url: 'https://cdn.example/stuck.mp4',
      hardsub: true,
      );
      final event = (await failed.timeout(const Duration(seconds: 10)))
          as DownloadFailed;
      expect(event.reason, contains('انقطع الاتصال'));
      expect(engine.active.single.failed, isTrue);
      engine.dispose();
      await controller.close();
    });
  });

  group('player chrome', () {
    Future<FakePlayerBackend> pumpPlayer(
      WidgetTester t, {
      Object? streamsError,
      bool landscape = false,
    }) async {
      t.view.physicalSize =
          landscape ? const Size(874, 402) : const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final source = FakeStreamSource()
        ..variants = [fakeVariant('720p'), fakeVariant('480p')]
        ..streamsError = streamsError;
      final backend = FakePlayerBackend();
      await t.pumpWidget(
        _host(
          ReferencePlayerScreen(
            args: const PlayerArgs(
              mediaId: 9901,
              title: 'Test Show',
              episode: 1,
            ),
            onBack: () {},
            source: source,
            backend: backend,
            comments: FakeCommentsSource()..signedIn = false,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      // Approved pre-play flow: tap «مشاهدة» to start playback.
      if (find.byKey(const ValueKey('watchButton')).evaluate().isNotEmpty) {
        await t.tap(find.byKey(const ValueKey('watchButton')));
        await t.pump();
        await t.pump(const Duration(milliseconds: 50));
      }
      return backend;
    }

    testWidgets('unavailable portrait: rotate + retry only; landscape full',
        (t) async {
      await pumpPlayer(t, streamsError: const NoArabicSourceException());
      expect(find.byKey(const ValueKey('playerUnavailable')), findsOneWidget);
      expect(find.byKey(const ValueKey('rotateButton')), findsOneWidget);
      expect(find.byKey(const ValueKey('watchTogether')), findsNothing);
      expect(find.byKey(const ValueKey('lockPlayer')), findsNothing);
      expect(find.byKey(const ValueKey('episodesButton')), findsNothing);
      expect(find.byKey(const ValueKey('gearButton')), findsNothing);
      expect(find.text('حاول مجددًا'), findsOneWidget);
      // Rotate: the full chrome appears, Episodes opens.
      t.view.physicalSize = const Size(874, 402);
      await t.pump();
      expect(find.byKey(const ValueKey('playerUnavailable')), findsOneWidget);
      expect(find.byKey(const ValueKey('watchTogether')), findsOneWidget);
      expect(find.byKey(const ValueKey('lockPlayer')), findsOneWidget);
      expect(find.byKey(const ValueKey('episodesButton')), findsOneWidget);
      expect(find.byKey(const ValueKey('gearButton')), findsOneWidget);
      expect(find.text('حاول مجددًا'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('episodesButton')));
      await t.pump();
      expect(find.byKey(const ValueKey('episode2')), findsOneWidget);
    });

    testWidgets('locked unlock pill sits top, clear of subtitles',
        (t) async {
      await pumpPlayer(t, landscape: true);
      await t.tap(find.byKey(const ValueKey('lockPlayer')));
      await t.pump();
      final unlock = find.byKey(const ValueKey('unlockButton'));
      expect(unlock, findsOneWidget);
      final rect = t.getRect(unlock);
      // Top corner, nowhere near the bottom subtitle zone.
      expect(rect.top, lessThan(80));
      expect(rect.bottom, lessThan(120));
      await t.tap(unlock);
      await t.pump();
      expect(unlock, findsNothing);
    });

    testWidgets('double-tap left seeks -10 without chrome delay', (t) async {
      final backend = await pumpPlayer(t, landscape: true);
      backend.setPosition(const Duration(minutes: 5));
      await t.pump();
      await t.tapAt(const Offset(100, 100));
      await t.pump(const Duration(milliseconds: 50));
      await t.tapAt(const Offset(100, 100));
      await t.pump();
      expect(
        backend.seeks,
        contains(const Duration(minutes: 4, seconds: 50)),
      );
    });

    testWidgets('vertical drag right is volume, left is brightness',
        (t) async {
      await pumpPlayer(t, landscape: true);
      final volume = await t.startGesture(const Offset(700, 200));
      await volume.moveBy(const Offset(0, -40));
      await t.pump();
      await volume.moveBy(const Offset(0, -60));
      await t.pump();
      expect(find.textContaining('الصوت'), findsOneWidget);
      await volume.up();
      await t.pump(const Duration(milliseconds: 600));

      final brightness = await t.startGesture(const Offset(100, 200));
      await brightness.moveBy(const Offset(0, -40));
      await t.pump();
      await brightness.moveBy(const Offset(0, -60));
      await t.pump();
      expect(find.textContaining('السطوع'), findsOneWidget);
      await brightness.up();
      await t.pump(const Duration(milliseconds: 600));
    });

    testWidgets('horizontal drag previews seek, commits on release',
        (t) async {
      final backend = await pumpPlayer(t, landscape: true);
      backend.setPosition(const Duration(minutes: 5));
      await t.pump();
      final drag = await t.startGesture(const Offset(300, 200));
      await drag.moveBy(const Offset(60, 0));
      await t.pump();
      await drag.moveBy(const Offset(90, 0));
      await t.pump();
      expect(find.byKey(const ValueKey('gestureHint')), findsOneWidget);
      expect(backend.seeks, isEmpty);
      await drag.up();
      await t.pump();
      expect(backend.seeks, hasLength(1));
      expect(backend.seeks.single, greaterThan(const Duration(minutes: 5)));
    });
  });

  group('scrub bar', () {
    testWidgets('bubble while dragging, live seek follows finger (preview)', (t) async {
      final seeks = <Duration>[];
      await t.pumpWidget(
        _host(
          Center(
            child: SizedBox(
              width: 300,
              child: PlayerScrubBar(
                key: const ValueKey('scrubTest'),
                position: const Duration(minutes: 1),
                duration: const Duration(minutes: 24),
                buffered: const Duration(minutes: 12),
                onSeek: seeks.add,
              ),
            ),
          ),
        ),
      );
      final centre = t.getCenter(find.byKey(const ValueKey('scrubTest')));
      final drag = await t.startGesture(centre);
      await drag.moveBy(const Offset(60, 0));
      await t.pump();
      expect(find.byKey(const ValueKey('scrubBubble')), findsOneWidget);
      expect(seeks, isNotEmpty);
      await drag.up();
      await t.pump();
      expect(seeks.last, greaterThan(const Duration(minutes: 1)));
    });
  });
}
