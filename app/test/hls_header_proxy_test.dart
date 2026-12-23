import 'dart:convert';
import 'dart:io';

import 'package:anivio/player/hls_header_proxy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rewrites segment, key, map and variant URIs', () {
    final out = HlsHeaderProxy.rewritePlaylist(
      '#EXTM3U\n'
      '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n'
      '#EXT-X-MAP:URI="init.mp4"\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=1\n'
      '720/index.m3u8\n'
      '#EXTINF:4,\n'
      'https://segments.example/seg-1.jpg?mod=1\n',
      Uri.parse('https://cdn.example/show/master.m3u8'),
      (url, {isPlaylist}) => 'proxy:${isPlaylist ?? '-'}:$url',
    );
    expect(out, contains('URI="proxy:false:https://cdn.example/show/key.bin"'));
    expect(
      out,
      contains('URI="proxy:false:https://cdn.example/show/init.mp4"'),
    );
    expect(out, contains('proxy:true:https://cdn.example/show/720/index.m3u8'));
    expect(
      out,
      contains('proxy:false:https://segments.example/seg-1.jpg?mod=1'),
    );
  });

  test('loopback names carry real playlist/segment extensions', () {
    // Token-only playlist URL (no path extension at all).
    expect(
      HlsHeaderProxy.loopbackName(
        'https://cdn.example/?token=abc',
        isPlaylist: true,
      ),
      'list.m3u8',
    );
    // Disguised segment extensions become .ts; real ones survive.
    expect(
      HlsHeaderProxy.loopbackName(
        'https://segments.example/seg-1.webp?mod=1',
        isPlaylist: false,
      ),
      'seg.ts',
    );
    expect(
      HlsHeaderProxy.loopbackName('https://cdn.example/?token=seg'),
      'seg.ts',
    );
    expect(
      HlsHeaderProxy.loopbackName('https://cdn.example/init.mp4'),
      'seg.mp4',
    );
    expect(
      HlsHeaderProxy.loopbackName('https://cdn.example/audio/ja/index.m3u8'),
      'list.m3u8',
    );
  });

  test('VOD duration is the EXTINF sum only with ENDLIST', () {
    expect(
      HlsHeaderProxy.parseVodDuration(
        '#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n'
        '#EXTINF:4.004,\na.ts\n#EXTINF:3.920844,\nb.ts\n'
        '#EXT-X-ENDLIST\n',
      ),
      const Duration(milliseconds: 7925),
    );
    // Live/event playlist: no invented duration.
    expect(
      HlsHeaderProxy.parseVodDuration('#EXTM3U\n#EXTINF:4,\na.ts\n'),
      isNull,
    );
    // Master playlist: no segments, no duration.
    expect(
      HlsHeaderProxy.parseVodDuration(
        '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\n720.m3u8\n',
      ),
      isNull,
    );
  });

  test('variant master keeps Japanese audio, drops dub audio', () {
    final out = HlsHeaderProxy.buildVariantMaster(
      '#EXTM3U\n'
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="Japanese",DEFAULT=YES,AUTOSELECT=YES,LANGUAGE="ja",URI="audio/ja/index.m3u8"\n'
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="English",DEFAULT=NO,AUTOSELECT=NO,LANGUAGE="en",URI="audio/en/index.m3u8"\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720,AUDIO="aac"\n'
          'index-f2.m3u8\n',
      Uri.parse('https://cdn.example/show/master.m3u8'),
      'https://cdn.example/show/index-f2.m3u8',
    );
    expect(out, contains('audio/ja/index.m3u8'));
    expect(out, isNot(contains('audio/en/index.m3u8')));
    expect(out, contains('https://cdn.example/show/index-f2.m3u8'));
  });

  test(
    'proxy sends source headers to playlist and cross-host segment',
    () async {
      final seen = <String, String?>{};
      final segmentServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      segmentServer.listen((request) async {
        seen['segment-referer'] = request.headers.value(
          HttpHeaders.refererHeader,
        );
        seen['segment-cookie'] = request.headers.value(
          HttpHeaders.cookieHeader,
        );
        seen['segment-auth'] = request.headers.value(
          HttpHeaders.authorizationHeader,
        );
        seen['segment-ua'] = request.headers.value(HttpHeaders.userAgentHeader);
        if (seen['segment-referer'] != 'https://player.example/') {
          request.response.statusCode = HttpStatus.forbidden;
        } else {
          request.response.headers.contentType = ContentType('video', 'mp2t');
          request.response.add([0x47, 0x40, 0x11, 0x10]);
        }
        await request.response.close();
      });

      var playlistHits = 0;
      final playlistServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      playlistServer.listen((request) async {
        playlistHits++;
        seen['playlist-cookie'] = request.headers.value(
          HttpHeaders.cookieHeader,
        );
        seen['playlist-referer'] = request.headers.value(
          HttpHeaders.refererHeader,
        );
        if (seen['playlist-referer'] != 'https://player.example/') {
          request.response.statusCode = HttpStatus.forbidden;
        } else {
          request.response.headers.contentType = ContentType(
            'application',
            'vnd.apple.mpegurl',
          );
          request.response.headers.set(
            HttpHeaders.cacheControlHeader,
            'max-age=31536000',
          );
          request.response.write(
            '#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:4,\n'
            'http://127.0.0.1:${segmentServer.port}/seg-1.jpg?mod=1\n'
            '#EXTINF:2,\n'
            'http://127.0.0.1:${segmentServer.port}/seg-2.jpg?mod=1\n'
            '#EXT-X-ENDLIST\n',
          );
        }
        await request.response.close();
      });

      final proxy = await HlsHeaderProxy.start({
        'Referer': 'https://player.example/',
        'User-Agent': 'AnivioTest/1.0',
        'Cookie': 'session=private-test-value',
        'Authorization': 'Bearer private-test-value',
      });
      final client = HttpClient();
      try {
        final upstreamPlaylist =
            'http://127.0.0.1:${playlistServer.port}/index.m3u8';
        // Prime learns the VOD duration before mpv opens.
        await proxy.prime(upstreamPlaylist);
        expect(proxy.vodDuration, const Duration(seconds: 6));
        final playlistUrl = proxy.register(upstreamPlaylist, isPlaylist: true);
        expect(playlistUrl, contains('/hls/list.m3u8?'));
        final playlistResponse = await (await client.getUrl(
          Uri.parse(playlistUrl),
        )).close();
        expect(playlistResponse.statusCode, HttpStatus.ok);
        // Upstream cache validators never reach the demuxer.
        expect(
          playlistResponse.headers.value(HttpHeaders.cacheControlHeader),
          'no-store',
        );
        final playlist = await utf8.decodeStream(playlistResponse);
        expect(playlist, contains('#EXT-X-ENDLIST'));
        final segmentUrl = playlist
            .split('\n')
            .firstWhere((line) => line.startsWith('http://127.0.0.1:'));
        // Disguised .jpg segment is served under a real .ts name.
        expect(segmentUrl, contains('/hls/seg.ts?'));
        final segmentResponse = await (await client.getUrl(
          Uri.parse(segmentUrl),
        )).close();
        expect(segmentResponse.statusCode, HttpStatus.ok);
        final bytes = await segmentResponse.fold<List<int>>(
          <int>[],
          (all, chunk) => all..addAll(chunk),
        );
        expect(bytes, [0x47, 0x40, 0x11, 0x10]);
        expect(seen['playlist-referer'], 'https://player.example/');
        expect(seen['segment-referer'], 'https://player.example/');
        expect(seen['segment-ua'], 'AnivioTest/1.0');
        expect(seen['segment-cookie'], isNull);
        expect(seen['segment-auth'], isNull);
        expect(seen['playlist-cookie'], isNull);
        // Final VOD playlist is cached: reloads never refetch
        // upstream (prime was the only upstream playlist hit).
        final reload = await (await client.getUrl(Uri.parse(playlistUrl)))
            .close();
        expect(reload.statusCode, HttpStatus.ok);
        await utf8.decodeStream(reload);
        expect(playlistHits, 1);
      } finally {
        client.close(force: true);
        await proxy.close();
        await playlistServer.close(force: true);
        await segmentServer.close(force: true);
      }
    },
  );

  group('bounded-range file proxy (trailer googlevideo URLs)', () {
    test('rewrites missing/open/oversized/suffix ranges to bounded', () {
      const total = 7460128;
      // mpv's first request: open-ended — googlevideo 403s this.
      expect(HlsHeaderProxy.boundedRangeFor('bytes=0-', total), (
        0,
        HlsHeaderProxy.rangedChunkBytes - 1,
      ));
      expect(HlsHeaderProxy.boundedRangeFor(null, total), (
        0,
        HlsHeaderProxy.rangedChunkBytes - 1,
      ));
      // End past EOF is also a 403: clamp to the real last byte.
      expect(
        HlsHeaderProxy.boundedRangeFor('bytes=0-99999999', total).$2,
        lessThan(total),
      );
      expect(HlsHeaderProxy.boundedRangeFor('bytes=${total - 100}-', total), (
        total - 100,
        total - 1,
      ));
      // A small explicit range (moov probe) passes through.
      expect(HlsHeaderProxy.boundedRangeFor('bytes=1000-1999', total), (
        1000,
        1999,
      ));
      // Suffix range resolves against the known total.
      expect(HlsHeaderProxy.boundedRangeFor('bytes=-65536', total), (
        total - 65536,
        total - 1,
      ));
      // Unknown total still bounds the chunk.
      expect(HlsHeaderProxy.boundedRangeFor('bytes=5000000-', null), (
        5000000,
        5000000 + HlsHeaderProxy.rangedChunkBytes - 1,
      ));
    });

    test('open-ended mpv request becomes bounded upstream, 206 back', () async {
      const total = 1000000;
      final fileBytes = List<int>.generate(total, (i) => i % 251);
      final seenRanges = <String?>[];
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((request) async {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        seenRanges.add(range);
        final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range ?? '');
        if (match == null) {
          // googlevideo behaviour: unbounded = 403.
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        final start = int.parse(match.group(1)!);
        final end = int.parse(match.group(2)!);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$total',
        );
        request.response.headers.contentType = ContentType('video', 'mp4');
        request.response.add(fileBytes.sublist(start, end + 1));
        await request.response.close();
      });
      final proxy = await HlsHeaderProxy.start(const {
        'User-Agent': 'AnivioTest/1.0',
      });
      final client = HttpClient();
      try {
        final url = proxy.registerFile(
          'http://127.0.0.1:${upstream.port}/videoplayback?clen=$total',
          contentLength: total,
        );
        // Exactly what mpv/ffmpeg sends first.
        final request = await client.getUrl(Uri.parse(url));
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
        final response = await request.close();
        expect(response.statusCode, HttpStatus.partialContent);
        expect(
          response.headers.value(HttpHeaders.contentRangeHeader),
          'bytes 0-${HlsHeaderProxy.rangedChunkBytes - 1}/$total',
        );
        final bytes = await response.fold<List<int>>(
          <int>[],
          (all, chunk) => all..addAll(chunk),
        );
        expect(bytes.length, HlsHeaderProxy.rangedChunkBytes);
        expect(bytes.first, fileBytes.first);
        // Upstream only ever saw the bounded form.
        expect(seenRanges, ['bytes=0-${HlsHeaderProxy.rangedChunkBytes - 1}']);

        // Tail seek (moov) clamps inside the file.
        final tailRequest = await client.getUrl(Uri.parse(url));
        tailRequest.headers.set(
          HttpHeaders.rangeHeader,
          'bytes=${total - 100}-',
        );
        final tail = await tailRequest.close();
        expect(tail.statusCode, HttpStatus.partialContent);
        expect(
          tail.headers.value(HttpHeaders.contentRangeHeader),
          'bytes ${total - 100}-${total - 1}/$total',
        );
        await tail.drain<void>();
      } finally {
        client.close(force: true);
        await proxy.close();
        await upstream.close(force: true);
      }
    });
  });
}
