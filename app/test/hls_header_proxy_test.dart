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
      (url) => 'proxy:$url',
    );
    expect(out, contains('URI="proxy:https://cdn.example/show/key.bin"'));
    expect(out, contains('URI="proxy:https://cdn.example/show/init.mp4"'));
    expect(out, contains('proxy:https://cdn.example/show/720/index.m3u8'));
    expect(out, contains('proxy:https://segments.example/seg-1.jpg?mod=1'));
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
        seen['segment-ua'] = request.headers.value(HttpHeaders.userAgentHeader);
        if (seen['segment-referer'] != 'https://player.example/') {
          request.response.statusCode = HttpStatus.forbidden;
        } else {
          request.response.headers.contentType = ContentType('video', 'mp2t');
          request.response.add([0x47, 0x40, 0x11, 0x10]);
        }
        await request.response.close();
      });

      final playlistServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      playlistServer.listen((request) async {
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
          request.response.write(
            '#EXTM3U\n#EXTINF:4,\n'
            'http://127.0.0.1:${segmentServer.port}/seg-1.jpg?mod=1\n',
          );
        }
        await request.response.close();
      });

      final proxy = await HlsHeaderProxy.start({
        'Referer': 'https://player.example/',
        'User-Agent': 'AnivioTest/1.0',
      });
      final client = HttpClient();
      try {
        final playlistUrl = proxy.register(
          'http://127.0.0.1:${playlistServer.port}/index.m3u8',
        );
        final playlistResponse = await (await client.getUrl(
          Uri.parse(playlistUrl),
        )).close();
        expect(playlistResponse.statusCode, HttpStatus.ok);
        final playlist = await utf8.decodeStream(playlistResponse);
        final segmentUrl = playlist
            .split('\n')
            .firstWhere((line) => line.startsWith('http://127.0.0.1:'));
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
      } finally {
        client.close(force: true);
        await proxy.close();
        await playlistServer.close(force: true);
        await segmentServer.close(force: true);
      }
    },
  );
}
