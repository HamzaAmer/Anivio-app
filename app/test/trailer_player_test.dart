import 'package:anivio/player/trailer_player.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
