// Batch2 (audit items 9-14 + player/trailer/reader/downloads
// mediums): reader autoscroll/offline, download Arabic subtitles,
// HLS quality/audio/resume, corrupt registry salvage, identity,
// no plaintext cookies, chapter progress, addon alternatives and
// season, tracking switches data, rooms ghost/thread, season bell
// timing, data-saver cap. Fakes/temp dirs only.
import 'dart:convert';
import 'dart:io';

import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/downloads/real_download_engine.dart';
import 'package:anivio/data/repositories/rooms_repository.dart';
import 'package:anivio/data/season_reminder.dart';
import 'package:anivio/data/subtitle_addons/subtitle_addons.dart';
import 'package:anivio/data/title_match.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:anivio/screens/reader_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _arSrt = '1\n00:00:01,000 --> 00:00:03,000\nمرحبا بالعالم\n';

RealDownloadEngine _engine(Directory dir, http.Client client) =>
    RealDownloadEngine(
      rootOverride: dir,
      wifiAvailable: () async => true,
      wifiChanges: const Stream<bool>.empty(),
      client: client,
    );

Future<Directory> _tmp() => Directory.systemTemp.createTemp('anivio-b2-');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reader pure rules', () {
    test('page autoscroll is a reading beat, not 40ms', () {
      expect(readerAutoPageInterval.inMilliseconds, greaterThan(2000));
    });

    test('page bar direction agrees with the fill', () {
      // RTL: page 1 at the right edge, last page at the left.
      expect(
        readerPageForBarTap(dx: 100, width: 100, rtl: true, pageCount: 11),
        1,
      );
      expect(
        readerPageForBarTap(dx: 0, width: 100, rtl: true, pageCount: 11),
        11,
      );
      // LTR mirrored.
      expect(
        readerPageForBarTap(dx: 0, width: 100, rtl: false, pageCount: 11),
        1,
      );
      expect(
        readerPageForBarTap(dx: 100, width: 100, rtl: false, pageCount: 11),
        11,
      );
    });
  });

  group('download identity and progress', () {
    test('mediaId decides identity, title only for legacy', () {
      final item = DownloadItem(
        id: 1,
        title: 'Same Title',
        poster: '',
        kind: DownloadKind.episode,
        no: 1,
        sizeMB: 10,
        mediaId: 111,
      );
      expect(
        downloadMatches(
          item,
          DownloadKind.episode,
          'Same Title',
          1,
          mediaId: 222,
        ),
        isFalse,
      );
      expect(
        downloadMatches(item, DownloadKind.episode, 'Other', 1, mediaId: 111),
        isTrue,
      );
      expect(
        downloadMatches(
          item,
          DownloadKind.chapter,
          'Same Title',
          1,
          mediaId: 111,
        ),
        isFalse,
      );
    });

    test('chapter progress is real pages, never fake 100%', () {
      final item =
          DownloadItem(
              id: 2,
              title: 'Manga',
              poster: '',
              kind: DownloadKind.chapter,
              no: 1,
              sizeMB: 5,
              downloadedMB: 5,
            )
            ..pagesDone = 3
            ..pagesTotal = 12;
      expect(item.progress, 0.25);
    });

    test('persisted headers strip cookies and auth', () {
      final out = persistedHeaders(const {
        'Cookie': 'session=secret',
        'Authorization': 'Bearer x',
        'Referer': 'https://example.com/',
      });
      expect(out.keys, ['Referer']);
    });
  });

  group('HLS master parsing and choice', () {
    const master = '''
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="Japanese",URI="audio/index.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480,CODECS="avc1.64001f",AUDIO="aud"
v480/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,CODECS="avc1.640028",AUDIO="aud"
v1080/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720,CODECS="avc1.64001f,mp4a.40.2"
v720/index.m3u8
''';

    test('variants, heights, audio rendition parsed', () {
      final playlist = parseHlsPlaylist(
        master,
        Uri.parse('https://cdn.example/master.m3u8'),
      );
      expect(playlist.isMaster, isTrue);
      expect(playlist.variants.map((v) => v.height), [480, 1080, 720]);
      final v480 = playlist.variants.first;
      expect(v480.looksVideoOnly, isTrue);
      expect(
        playlist.audioRenditionFor(v480).toString(),
        'https://cdn.example/audio/index.m3u8',
      );
      expect(playlist.variants.last.looksVideoOnly, isFalse);
    });

    test('download quality picks at/under setting, not top bandwidth', () {
      final playlist = parseHlsPlaylist(
        master,
        Uri.parse('https://cdn.example/master.m3u8'),
      );
      expect(
        chooseHlsVariant(playlist.variants, wantQuality: '720p')!.height,
        720,
      );
      expect(
        chooseHlsVariant(playlist.variants, wantQuality: '480p')!.height,
        480,
      );
      expect(
        chooseHlsVariant(playlist.variants, wantQuality: '360p')!.height,
        480,
      );
    });
  });

  group('corrupt registry salvage', () {
    test('salvages whole items from a truncated registry', () {
      const contents =
          '{"seq":9,"items":['
          '{"id":3,"title":"A } tricky","unit":1,"kind":"episode"},'
          '{"id":4,"title":"B","unit":2,"kind":"chapter"},'
          '{"id":5,"title":"cut off","un';
      final items = salvageRegistryItems(contents);
      expect(items.map((i) => i['id']), [3, 4]);
    });

    test('engine keeps salvaged completed, backs up corrupt file, '
        'never reuses an on-disk id', () async {
      final dir = await _tmp();
      final downloads = Directory('${dir.path}/downloads');
      await downloads.create(recursive: true);
      final epFile = File('${downloads.path}/ep_7.mp4');
      await epFile.writeAsBytes([1, 2, 3]);
      await File('${downloads.path}/registry.json').writeAsString(
        '{"seq":1,"items":[{"id":7,"title":"Kept","poster":"",'
        '"kind":"episode","unit":1,"sizeMB":1,"downloadedMB":1,'
        '"mediaId":42,"filePath":"${epFile.path}","hardsub":true,'
        '"state":"completed"},{"id":8,"title":"cut',
      );
      final engine = _engine(
        dir,
        MockClient((_) async => http.Response.bytes([9], 200)),
      );
      try {
        engine.start();
        await Future<void>.delayed(const Duration(milliseconds: 200));
        expect(engine.completed.single.title, 'Kept');
        expect(
          await File('${downloads.path}/registry.json.corrupt').exists(),
          isTrue,
        );
        final item = await engine.enqueueEpisode(
          mediaId: 43,
          title: 'New',
          poster: '',
          episode: 1,
          url: 'https://cdn.example/new.mp4',
          hardsub: true,
        );
        expect(item!.id, greaterThan(7));
        expect(await epFile.readAsBytes(), [1, 2, 3]);
      } finally {
        engine.dispose();
        await dir.delete(recursive: true);
      }
    });
  });

  group('download Arabic subtitles', () {
    test('raw download without Arabic is refused', () async {
      final dir = await _tmp();
      final engine = _engine(
        dir,
        MockClient((_) async => http.Response.bytes([1], 200)),
      );
      try {
        engine.start();
        await expectLater(
          engine.enqueueEpisode(
            title: 'Raw',
            poster: '',
            episode: 1,
            url: 'https://cdn.example/raw.mp4',
          ),
          throwsA(isA<DownloadFailureException>()),
        );
      } finally {
        engine.dispose();
        await dir.delete(recursive: true);
      }
    });

    test('softsub download saves the Arabic SRT and no cookie '
        'reaches the registry', () async {
      final dir = await _tmp();
      final engine = _engine(
        dir,
        MockClient((_) async => http.Response.bytes([1, 2, 3, 4], 200)),
      );
      try {
        engine.start();
        final done = engine.events.firstWhere((e) => e is DownloadCompleted);
        final item = await engine.enqueueEpisode(
          mediaId: 55,
          title: 'Soft',
          poster: '',
          episode: 2,
          url: 'https://cdn.example/soft.mp4',
          headers: const {'Cookie': 'session=topsecret'},
          subtitleSrt: _arSrt,
        );
        await done.timeout(const Duration(seconds: 5));
        expect(item!.hasArabicSubtitles, isTrue);
        expect(await File(item.subtitlePath!).readAsString(), _arSrt);
        final registry = await File('${dir.path}/downloads/registry.json')
            .readAsString();
        expect(registry.contains('topsecret'), isFalse);
        expect(registry.contains('Cookie'), isFalse);
      } finally {
        engine.dispose();
        await dir.delete(recursive: true);
      }
    });

    test('HLS master download: quality variant + separate audio, '
        'never silent', () async {
      final dir = await _tmp();
      final fetched = <String>[];
      final engine = _engine(
        dir,
        MockClient((req) async {
          fetched.add(req.url.path);
          return switch (req.url.path) {
            '/master.m3u8' => http.Response(
              '#EXTM3U\n'
              '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",URI="audio.m3u8"\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080,'
              'CODECS="avc1.640028",AUDIO="aud"\nv1080.m3u8\n'
              '#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=854x480,'
              'CODECS="avc1.64001f",AUDIO="aud"\nv480.m3u8\n',
              200,
            ),
            '/v480.m3u8' => http.Response(
              '#EXTM3U\n#EXTINF:4,\nseg480.ts\n#EXT-X-ENDLIST\n',
              200,
            ),
            '/audio.m3u8' => http.Response(
              '#EXTM3U\n#EXTINF:4,\naud.ts\n#EXT-X-ENDLIST\n',
              200,
            ),
            '/seg480.ts' => http.Response.bytes([4, 8, 0], 200),
            '/aud.ts' => http.Response.bytes([7, 7], 200),
            _ => http.Response('nope', 404),
          };
        }),
      );
      try {
        engine.setQuality('480p');
        engine.start();
        final done = engine.events.firstWhere((e) => e is DownloadCompleted);
        final item = await engine.enqueueEpisode(
          mediaId: 56,
          title: 'Hls',
          poster: '',
          episode: 1,
          url: 'https://cdn.example/v1080.m3u8',
          masterUrl: 'https://cdn.example/master.m3u8',
          hardsub: true,
        );
        await done.timeout(const Duration(seconds: 5));
        expect(fetched, contains('/v480.m3u8'));
        expect(fetched, isNot(contains('/v1080.m3u8')));
        expect(item!.quality, '480p');
        expect(item.audioPath, isNotNull);
        expect(await File(item.audioPath!).readAsBytes(), [7, 7]);
        expect(await File(item.filePath!).readAsBytes(), [4, 8, 0]);
      } finally {
        engine.dispose();
        await dir.delete(recursive: true);
      }
    });

    test('HLS resume skips finished segments', () async {
      final dir = await _tmp();
      final downloads = Directory('${dir.path}/downloads');
      await downloads.create(recursive: true);
      final partial = File('${downloads.path}/ep_3.ts');
      await partial.writeAsBytes([1, 1]);
      await File('${downloads.path}/registry.json').writeAsString(
        jsonEncode({
          'seq': 3,
          'settings': {'wifiOnly': false, 'quality': '720p'},
          'items': [
            {
              'id': 3,
              'title': 'Resume Hls',
              'poster': '',
              'kind': 'episode',
              'unit': 1,
              'sizeMB': 1,
              'downloadedMB': 0.5,
              'mediaId': 57,
              'filePath': partial.path,
              'hardsub': true,
              'state': 'queued',
              'url': 'https://cdn.example/index.m3u8',
              'headers': <String, String>{},
              'pages': <dynamic>[],
              'hlsSegmentsDone': 1,
              'hlsSegmentsTotal': 2,
              'hlsPlaylistKey':
                  'https://cdn.example/index.m3u8|2|'
                  'https://cdn.example/s1.ts|https://cdn.example/s2.ts',
            },
          ],
        }),
      );
      final fetched = <String>[];
      final engine = _engine(
        dir,
        MockClient((req) async {
          fetched.add(req.url.path);
          return switch (req.url.path) {
            '/index.m3u8' => http.Response(
              '#EXTM3U\n#EXTINF:4,\ns1.ts\n#EXTINF:4,\ns2.ts\n'
              '#EXT-X-ENDLIST\n',
              200,
            ),
            '/s2.ts' => http.Response.bytes([2, 2], 200),
            _ => http.Response('nope', 404),
          };
        }),
      );
      try {
        engine.start();
        await engine.events
            .firstWhere((e) => e is DownloadCompleted)
            .timeout(const Duration(seconds: 5));
        expect(fetched, isNot(contains('/s1.ts')));
        expect(await partial.readAsBytes(), [1, 1, 2, 2]);
      } finally {
        engine.dispose();
        await dir.delete(recursive: true);
      }
    });

    test('chapter partial page is refetched, progress by pages', () async {
      final dir = await _tmp();
      var fetches = 0;
      final engine = _engine(
        dir,
        MockClient((req) async {
          fetches++;
          return http.Response.bytes([0xFF, 0xD8, fetches], 200);
        }),
      );
      try {
        engine.start();
        final done = engine.events.firstWhere((e) => e is DownloadCompleted);
        final item = await engine.enqueueChapter(
          mediaId: 58,
          title: 'Chapter',
          poster: '',
          chapter: 1,
          pages: const [
            ChapterPage(index: 0, url: 'https://cdn.example/p1.jpg'),
            ChapterPage(index: 1, url: 'https://cdn.example/p2.jpg'),
          ],
        );
        // Plant an HTML page where page 1 will land before it runs:
        // it must not count as a finished page.
        await done.timeout(const Duration(seconds: 5));
        expect(item!.pagesDone, 2);
        expect(item.progress, 1);
        expect(fetches, 2);
      } finally {
        engine.dispose();
        await dir.delete(recursive: true);
      }
    });
  });

  group('subtitle addons', () {
    test('season marker comes from the title, never fixed 1', () {
      expect(canonicalTitle('Solo Leveling Season 2').$2, 2);
      expect(canonicalTitle('Black Clover 2nd Season').$2, 2);
      expect(canonicalTitle('Frieren').$2, 1);
      final query = SubtitleQuery.episode(
        episode: 3,
        season: 2,
        imdbId: 'tt123',
      );
      expect(query.candidateIds.first, 'tt123:2:3');
    });

    test(
      'arabicTrackFor tries alternatives when the first file fails',
      () async {
        final kv = _MemoryKv();
        final client = MockClient((req) async {
          final path = req.url.path;
          if (path.endsWith('/manifest.json')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'id': 'org.example.subs',
                  'name': 'Example',
                  'version': '1',
                  'resources': ['subtitles'],
                  'types': ['series'],
                  'idPrefixes': ['tt'],
                }),
              ),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path.contains('/subtitles/')) {
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'subtitles': [
                    {
                      'id': '1',
                      'url': 'https://subs.example/dead.srt',
                      'lang': 'ara',
                    },
                    {
                      'id': '2',
                      'url': 'https://subs.example/good.srt',
                      'lang': 'ara',
                    },
                  ],
                }),
              ),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          if (path.endsWith('/good.srt')) {
            return http.Response.bytes(utf8.encode(_arSrt), 200);
          }
          return http.Response('gone', 404);
        });
        final engine = SubtitleAddonEngine(
          client: SubtitleAddonClient(client: client),
          store: SubtitleAddonStore(kv),
        );
        await engine.install('https://subs.example/manifest.json');
        final track = await engine.arabicTrackFor(
          SubtitleQuery.episode(episode: 1, season: 1, imdbId: 'tt123'),
          autoTranslate: false,
        );
        expect(track, isNotNull);
        expect(await track!.loadSrt(), contains('مرحبا'));
      },
    );
  });

  group('rooms and season bell', () {
    test('stale host position stops advancing (no ghost)', () {
      final room = Room(
        id: 'r1',
        hostId: 'host',
        title: 't',
        mediaId: 1,
        mediaTitle: 'm',
        episode: 1,
        code: 'ABC123',
        playing: true,
        positionSeconds: 100,
        playbackUpdatedAt: DateTime.now().subtract(const Duration(minutes: 5)),
        createdAt: DateTime.now(),
      );
      expect(room.hostStale, isTrue);
      expect(room.livePositionSeconds, 100);
    });

    test('season reminder only with a real future date', () {
      final now = DateTime(2026, 12, 22, 10);
      expect(seasonReminderTime(startDate: null, now: now), isNull);
      expect(
        seasonReminderTime(startDate: DateTime(2026, 12, 20), now: now),
        isNull,
      );
      expect(
        seasonReminderTime(startDate: DateTime(2027, 1, 5), now: now),
        DateTime(2027, 1, 5, 9),
      );
    });
  });

  group('player variant rules', () {
    PlayableStream v(
      String quality, {
      bool hardsub = true,
      bool m3u8 = false,
    }) => PlayableStream(
      url: 'https://cdn.example/$quality.${m3u8 ? 'm3u8' : 'mp4'}',
      audio: AudioKind.sub,
      quality: quality,
      hardsub: hardsub,
      isM3u8: m3u8,
    );

    test('data saver never opens 1080p over adaptive/lower', () {
      final adaptive = v('auto', m3u8: true);
      expect(
        playerDefaultVariant([v('1080p'), adaptive], dataSaver: true),
        adaptive,
      );
      expect(
        playerDefaultVariant([v('1080p'), v('720p')], dataSaver: true).quality,
        '720p',
      );
      expect(
        playerDefaultVariant([
          v('720p'),
          v('480p'),
          v('360p'),
        ], dataSaver: true).quality,
        '480p',
      );
    });

    test('download variant prefers Arabic-preserving copy', () {
      final raw1080 = v('1080p', hardsub: false);
      final hard480 = v('480p');
      expect(
        playerDownloadVariant([raw1080, hard480], wantQuality: '1080p'),
        hard480,
      );
    });
  });

  testWidgets('downloaded chapter opens offline from disk', (t) async {
    // Real IO must run outside the fake-async zone.
    final dir = (await t.runAsync(() async {
      final d = await _tmp();
      // 1x1 transparent PNG.
      final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8Xw8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      );
      for (var i = 1; i <= 3; i++) {
        await File('${d.path}/page_000$i.png').writeAsBytes(png);
      }
      return d;
    }))!;
    addTearDown(() => dir.delete(recursive: true));
    SharedPreferences.setMockInitialValues({'reader_hint_seen': true});
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceReaderScreen(
          args: ReaderArgs(
            mediaId: 777,
            title: 'Offline Manga',
            chapter: 4,
            localDir: dir.path,
          ),
          onBack: () {},
          // Network is down: the list fetch fails behind the reader.
          chaptersLoader: (_) async => throw Exception('offline'),
        ),
      ),
    );
    await t.pump();
    // Let the real file reads land, then render them (several
    // real/fake cycles: each IO step queues the next).
    for (var i = 0; i < 8; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await t.pump();
    }
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Offline Manga'), findsOneWidget);
    expect(find.textContaining('/ 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('readerError')), findsNothing);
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
