import 'dart:convert';

import 'package:anivio/data/subtitle_addons/subtitle_addons.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/design/sakura_loading.dart';
import 'package:anivio/player/trailer_player.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'phase4_fakes.dart';

class _CountingBackend extends FakePlayerBackend {
  int playCount = 0;
  bool _isReady = false;

  @override
  Future<void> open(PlayableStream s) async {
    opened.add(s);
    _isReady = true;
    notifyListeners();
  }

  @override
  bool get ready => _isReady;

  @override
  Future<void> setSubtitle(SubtitleTrack? t) async {
    // Like media_kit: loading the track downloads its SRT.
    if (t != null) await t.loadSrt();
    await super.setSubtitle(t);
  }

  @override
  Future<void> play() async {
    playCount++;
    await super.play();
  }
}

/// A backend stuck buffering/not-ready, like mpv after a refused
/// stream: the failure UI must not get a sakura painted over it.
class _BufferingBackend extends _CountingBackend {
  @override
  bool get buffering => true;
  @override
  bool get ready => false;
}

/// Opens fine, then errors on play() before playback starts.
class _PlayErrorBackend extends _CountingBackend {
  bool _errored = false;
  String? _playError;
  @override
  String? get error => _playError;
  @override
  Future<void> open(PlayableStream s) async {
    _playError = null; // like the real backend: open clears error
    await super.open(s);
  }

  @override
  Future<void> play() async {
    if (!_errored) {
      _errored = true;
      _playError = 'play refused';
      notifyListeners();
      return;
    }
    await super.play();
  }
}

/// Opens but never becomes ready/playing: the stall watchdog must
/// move to the next strategy.
class _StallBackend extends _CountingBackend {
  int opens = 0;
  @override
  Future<void> open(PlayableStream s) async {
    opens++;
    opened.add(s);
    if (opens > 1) {
      _isReady = true;
      notifyListeners();
    }
  }
}

PlayableStream _stream(String url) =>
    PlayableStream(url: url, audio: AudioKind.sub, quality: '720p');

Future<void> _pumpTrailer(
  WidgetTester t, {
  required _CountingBackend backend,
  List<TrailerStrategy>? strategies,
  SubtitleAddonEngine? engine,
  Size size = const Size(402, 874),
  Future<void> Function(PlayableStream)? validator,
}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.rtl,
        child: TrailerPlayerScreen(
          title: 'Frieren',
          trailerId: 'Iwr1aLEDpe4',
          trailerSite: 'youtube',
          anilistId: 154587,
          subtitleEngine: engine,
          subtitleIdsLoader: (_) async => {'imdb_id': 'tt22248376'},
          backend: backend,
          validator: validator,
          strategies:
              strategies ??
              [() async => _stream('https://cdn.example/trailer.mp4')],
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 60)),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _finish(WidgetTester t) async {
  // Dispose the screen so its hide/watchdog timers are cancelled
  // and the test process can shut down.
  await t.pumpWidget(const MaterialApp(home: SizedBox()));
  await t.pump(const Duration(seconds: 30));
}

void main() {
  test('dailymotion metadata yields its HLS master', () {
    expect(
      dailymotionHlsUrl({
        'qualities': {
          'auto': [
            {
              'type': 'application/x-mpegURL',
              'url': 'https://cdn.example/v.m3u8?sec=x',
            },
          ],
        },
      }),
      'https://cdn.example/v.m3u8?sec=x',
    );
    expect(dailymotionHlsUrl({'qualities': {}}), isNull);
  });

  test('piped payload yields muxed stream at most 720p, never video-only', () {
    final s = pipedTrailerStream({
      'hls': null,
      'videoStreams': [
        {
          'quality': '1080p',
          'videoOnly': false,
          'url': 'https://cdn.example/1080.mp4',
        },
        {
          'quality': '720p',
          'videoOnly': true,
          'url': 'https://cdn.example/720v.mp4',
        },
        {
          'quality': '360p',
          'videoOnly': false,
          'url': 'https://cdn.example/360.mp4',
        },
      ],
    });
    expect(s?.url, 'https://cdn.example/360.mp4');
    expect(s?.isM3u8, isFalse);
  });

  test('piped HLS wins when present', () {
    final s = pipedTrailerStream({'hls': 'https://cdn.example/master.m3u8'});
    expect(s?.isM3u8, isTrue);
  });

  test('piped video-only pairs with separate audio', () {
    final s = pipedTrailerStream({
      'videoStreams': [
        {
          'quality': '720p',
          'videoOnly': true,
          'url': 'https://cdn.example/720v.mp4',
        },
      ],
      'audioStreams': [
        {'bitrate': 64000, 'url': 'https://cdn.example/a64.m4a'},
        {'bitrate': 128000, 'url': 'https://cdn.example/a128.m4a'},
      ],
    });
    expect(s?.url, 'https://cdn.example/720v.mp4');
    expect(s?.externalAudioUrl, 'https://cdn.example/a128.m4a');
  });

  group('youtube InnerTube payload', () {
    Map<String, Object?> adaptivePayload() => {
      'playabilityStatus': {'status': 'OK'},
      'streamingData': {
        'adaptiveFormats': [
          {
            'itag': 137,
            'mimeType': 'video/mp4; codecs="avc1.640028"',
            'height': 1080,
            'qualityLabel': '1080p',
            'bitrate': 4000000,
            'url': 'https://cdn.example/1080.mp4',
          },
          {
            'itag': 398,
            'mimeType': 'video/mp4; codecs="av01.0.08M.08"',
            'height': 720,
            'qualityLabel': '720p',
            'bitrate': 2000000,
            'url': 'https://cdn.example/720av1.mp4',
          },
          {
            'itag': 136,
            'mimeType': 'video/mp4; codecs="avc1.4d401f"',
            'height': 720,
            'qualityLabel': '720p',
            'bitrate': 1800000,
            'url': 'https://cdn.example/720.mp4',
          },
          {
            'itag': 140,
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 130000,
            'url': 'https://cdn.example/audio.m4a',
          },
          {
            'itag': 139,
            'mimeType': 'audio/mp4; codecs="mp4a.40.5"',
            'bitrate': 50000,
            'url': 'https://cdn.example/audio-low.m4a',
          },
          {
            // Cipher-only format: no plain url, must be skipped.
            'itag': 248,
            'mimeType': 'video/webm; codecs="vp9"',
            'height': 720,
            'qualityLabel': '720p',
            'signatureCipher': 's=abc&sp=sig&url=https://cdn.example/x',
          },
        ],
      },
    };

    test('adaptive-only payload pairs 720p AVC video with best audio', () {
      final s = youtubeTrailerStream(adaptivePayload());
      expect(s?.url, 'https://cdn.example/720.mp4');
      expect(s?.externalAudioUrl, 'https://cdn.example/audio.m4a');
      expect(s?.quality, '720p');
      expect(s?.isM3u8, isFalse);
    });

    test('bot-check payload yields no stream (next strategy tries)', () {
      expect(
        youtubeTrailerStream({
          'playabilityStatus': {
            'status': 'LOGIN_REQUIRED',
            'reason': "Sign in to confirm you're not a bot",
          },
          'streamingData': <String, Object?>{},
        }),
        isNull,
      );
    });

    test('HLS manifest and muxed formats win over adaptive', () {
      final hls = youtubeTrailerStream({
        'playabilityStatus': {'status': 'OK'},
        'streamingData': {
          'hlsManifestUrl': 'https://cdn.example/master.m3u8',
          'adaptiveFormats': <Object?>[],
        },
      });
      expect(hls?.isM3u8, isTrue);

      final payload = adaptivePayload();
      (payload['streamingData']! as Map)['formats'] = [
        {
          'itag': 22,
          'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
          'height': 720,
          'qualityLabel': '720p',
          'url': 'https://cdn.example/muxed.mp4',
        },
      ];
      final muxed = youtubeTrailerStream(payload);
      expect(muxed?.url, 'https://cdn.example/muxed.mp4');
      expect(muxed?.externalAudioUrl, isNull);
    });
  });

  test('trailer subtitle query is work-level, never an episode id', () {
    final q = SubtitleQuery.trailer(
      imdbId: 'tt22248376',
      kitsuId: 123,
      anilistId: 154587,
    );
    expect(q.type, 'movie');
    expect(q.candidateIds, ['tt22248376', 'kitsu:123', 'anilist:154587']);
    expect(q.episode, isNull);
  });

  testWidgets('trailer opens and actually plays, CC badge present', (t) async {
    final backend = _CountingBackend();
    await _pumpTrailer(t, backend: backend);
    // Regression: open() loads paused; the screen must press play.
    expect(backend.opened, hasLength(1));
    expect(backend.playCount, 1);
    expect(backend.playing, isTrue);
    expect(find.byKey(const ValueKey('trailerSubtitleToggle')), findsOneWidget);
    expect(find.text('CC'), findsOneWidget);
    await _finish(t);
  });

  testWidgets('failed strategy falls through to the next one', (t) async {
    final backend = _CountingBackend();
    await _pumpTrailer(
      t,
      backend: backend,
      strategies: [
        () async => throw StateError('bot check'),
        () async => _stream('https://cdn.example/second.mp4'),
      ],
    );
    expect(backend.opened.single.url, 'https://cdn.example/second.mp4');
    expect(backend.playCount, 1);
    expect(find.textContaining('تعذّر تشغيل التريلر'), findsNothing);
    await _finish(t);
  });

  testWidgets('all strategies failing shows honest failure with retry', (
    t,
  ) async {
    final backend = _CountingBackend();
    var attempts = 0;
    await _pumpTrailer(
      t,
      backend: backend,
      strategies: [
        () async {
          attempts++;
          if (attempts < 2) throw StateError('down');
          return _stream('https://cdn.example/retry.mp4');
        },
      ],
    );
    expect(find.textContaining('تعذّر تشغيل التريلر'), findsOneWidget);
    await t.tap(find.text('إعادة المحاولة'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(backend.opened.single.url, 'https://cdn.example/retry.mp4');
    expect(backend.playing, isTrue);
    await _finish(t);
  });

  testWidgets('CC with no subtitle: honest sheet, trailer keeps playing', (
    t,
  ) async {
    final backend = _CountingBackend();
    await _pumpTrailer(t, backend: backend);
    await t.tap(find.byKey(const ValueKey('trailerSubtitleToggle')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('لا ترجمة متاحة للتريلر'), findsOneWidget);
    // Optional enhancement only: playback is never blocked/stopped.
    expect(backend.playing, isTrue);
    expect(backend.subtitlesSet, isEmpty);
    await _finish(t);
  });

  test('360p fallback picks the lighter adaptive pair', () {
    final s = youtubeTrailerStream({
      'playabilityStatus': {'status': 'OK'},
      'streamingData': {
        'adaptiveFormats': [
          {
            'mimeType': 'video/mp4; codecs="avc1.4d401f"',
            'height': 720,
            'qualityLabel': '720p',
            'bitrate': 1800000,
            'url': 'https://cdn.example/720.mp4',
          },
          {
            'mimeType': 'video/mp4; codecs="avc1.42001E"',
            'height': 360,
            'qualityLabel': '360p',
            'bitrate': 500000,
            'url': 'https://cdn.example/360.mp4',
          },
          {
            'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
            'bitrate': 130000,
            'url': 'https://cdn.example/audio.m4a',
          },
        ],
      },
    }, maxHeight: 360);
    expect(s?.url, 'https://cdn.example/360.mp4');
    expect(s?.quality, '360p');
  });

  testWidgets('failure never gets sakura over the error text', (t) async {
    final backend = _BufferingBackend();
    await _pumpTrailer(
      t,
      backend: backend,
      strategies: [() async => throw StateError('refused')],
    );
    expect(find.textContaining('تعذّر تشغيل التريلر'), findsOneWidget);
    expect(find.byType(SakuraLoading), findsNothing);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    await _finish(t);
  });

  testWidgets('error on play before start falls through immediately', (
    t,
  ) async {
    final backend = _PlayErrorBackend();
    await _pumpTrailer(
      t,
      backend: backend,
      strategies: [
        () async => _stream('https://cdn.example/first.mp4'),
        () async => _stream('https://cdn.example/second.mp4'),
      ],
    );
    await _settle(t);
    expect(backend.opened.map((s) => s.url), [
      'https://cdn.example/first.mp4',
      'https://cdn.example/second.mp4',
    ]);
    expect(backend.playing, isTrue);
    expect(find.textContaining('تعذّر تشغيل التريلر'), findsNothing);
    await _finish(t);
  });

  testWidgets('validator refusal falls through before opening', (t) async {
    final backend = _CountingBackend();
    await _pumpTrailer(
      t,
      backend: backend,
      validator: (s) async {
        if (s.url.contains('dead')) {
          throw StateError('trailer stream refused: 403');
        }
      },
      strategies: [
        () async => _stream('https://cdn.example/dead.mp4'),
        () async => _stream('https://cdn.example/alive.mp4'),
      ],
    );
    expect(backend.opened.single.url, 'https://cdn.example/alive.mp4');
    expect(backend.playing, isTrue);
    await _finish(t);
  });

  testWidgets('stall watchdog advances to the next strategy', (t) async {
    final backend = _StallBackend();
    await _pumpTrailer(
      t,
      backend: backend,
      strategies: [
        () async => _stream('https://cdn.example/stall.mp4'),
        () async => _stream('https://cdn.example/works.mp4'),
      ],
    );
    expect(backend.opened, hasLength(1));
    await t.pump(const Duration(seconds: 11));
    await t.pump(const Duration(milliseconds: 100));
    expect(backend.opened, hasLength(2));
    expect(backend.playing, isTrue);
    await _finish(t);
  });

  testWidgets('landscape playing + CC sheet fit without overflow', (t) async {
    final backend = _CountingBackend();
    await _pumpTrailer(t, backend: backend, size: const Size(874, 402));
    expect(backend.playing, isTrue);
    expect(find.byKey(const ValueKey('trailerSubtitleToggle')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('trailerSubtitleToggle')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('لا ترجمة متاحة للتريلر'), findsOneWidget);
    expect(t.takeException(), isNull);
    await _finish(t);
  });

  testWidgets('landscape failure fits, retry visible, no sakura', (t) async {
    final backend = _BufferingBackend();
    await _pumpTrailer(
      t,
      backend: backend,
      size: const Size(874, 402),
      strategies: [() async => throw StateError('refused')],
    );
    expect(find.textContaining('تعذّر تشغيل التريلر'), findsOneWidget);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    expect(find.byType(SakuraLoading), findsNothing);
    expect(t.takeException(), isNull);
    await _finish(t);
  });

  testWidgets('CC lists addon Arabic subtitle and renders it over trailer', (
    t,
  ) async {
    const arSrt = '1\n00:00:01,000 --> 00:00:03,000\nمرحبا بالعالم\n';
    final client = MockClient((req) async {
      final path = req.url.path;
      if (path.endsWith('/manifest.json')) {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'id': 'org.example.subs',
              'name': 'Example',
              'version': '1.0.0',
              'resources': ['subtitles'],
              'types': ['series', 'movie'],
              'idPrefixes': ['tt', 'anilist:'],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (path.contains('/subtitles/')) {
        // Work-level id only: no episode segment in the query.
        expect(path, isNot(contains('%3A1%3A1')));
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'subtitles': [
                {
                  'id': '1',
                  'url': 'https://files.example.com/ar.srt',
                  'lang': 'ar',
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response.bytes(utf8.encode(arSrt), 200);
    });
    final engine = SubtitleAddonEngine(
      client: SubtitleAddonClient(client: client),
      store: SubtitleAddonStore(_MemoryKv()),
    );
    await t.runAsync(
      () => engine.install('https://subs.example.com/manifest.json'),
    );

    final backend = _CountingBackend();
    await _pumpTrailer(t, backend: backend, engine: engine);
    await t.tap(find.byKey(const ValueKey('trailerSubtitleToggle')));
    await _settle(t);
    expect(find.text('العربية'), findsOneWidget);
    expect(find.text('ترجمة بواسطة الإضافات'), findsOneWidget);

    await t.tap(find.text('العربية'));
    await _settle(t);
    expect(backend.subtitlesSet, hasLength(1));
    expect(backend.subtitlesSet.single?.lang, 'ar');
    expect(await backend.subtitlesSet.single!.loadSrt(), contains('مرحبا'));
    expect(backend.playing, isTrue);
    // Sheet closed after selection.
    expect(find.text('ترجمة التريلر'), findsNothing);
    client.close();
    await _finish(t);
  });
}

class _MemoryKv implements AddonKeyValueStore {
  final map = <String, String>{};
  @override
  Future<String?> getString(String key) async => map[key];
  @override
  Future<void> setString(String key, String value) async => map[key] = value;
  @override
  Future<void> remove(String key) async => map.remove(key);
}
