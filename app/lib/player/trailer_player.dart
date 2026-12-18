import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';
import 'player_backend.dart';
import 'player_chrome_widgets.dart';
import 'stream_source.dart';

const _trailerUa =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
    'Mobile/15E148 Safari/604.1';

/// Resolves an official trailer to a direct media stream for Anivio's own
/// media_kit player. This deliberately never returns a watch/embed page:
/// opening YouTube or Dailymotion UI is exactly what the trailer must not do.
Future<PlayableStream> resolveTrailerStream({
  required String id,
  required String? site,
}) async {
  if (site == 'dailymotion') return _resolveDailymotion(id);
  return _resolveYoutube(id);
}

Future<PlayableStream> _resolveYoutube(String id) async {
  // Race several InnerTube clients: YouTube blocks some clients/IPs
  // (datacenter addresses especially) while others answer. First
  // playable manifest wins; all failing falls through to Piped.
  final clients = [
    YoutubeApiClient.ios,
    YoutubeApiClient.androidVr,
    YoutubeApiClient.safari,
    YoutubeApiClient.tv,
  ];
  try {
    return await _firstSuccess([
      for (final c in clients) _youtubeManifest(id, c),
    ]).timeout(const Duration(seconds: 25));
  } catch (_) {
    return _resolvePiped(id);
  }
}

Future<T> _firstSuccess<T>(List<Future<T>> futures) {
  final completer = Completer<T>();
  var remaining = futures.length;
  Object? lastError;
  for (final f in futures) {
    f.then(
      (v) {
        if (!completer.isCompleted) completer.complete(v);
      },
      onError: (Object e) {
        lastError = e;
        if (--remaining == 0 && !completer.isCompleted) {
          completer.completeError(lastError ?? StateError('all failed'));
        }
      },
    );
  }
  return completer.future;
}

Future<PlayableStream> _youtubeManifest(
  String id,
  YoutubeApiClient client,
) async {
  final yt = YoutubeExplode();
  try {
    final manifest = await yt.videos.streams
        .getManifest(id, ytClients: [client])
        .timeout(const Duration(seconds: 20));

    // Prefer a muxed HLS variant (audio + video in one playlist) at most
    // 720p: real quality, no separate-audio merge, and media_kit plays it
    // through the same loopback HLS proxy as episodes.
    final hls = manifest.hls.whereType<HlsMuxedStreamInfo>().toList()
      ..sort((a, b) {
        final ah = a.videoResolution.height;
        final bh = b.videoResolution.height;
        final aScore = ah <= 720 ? ah : 720 - (ah - 720);
        final bScore = bh <= 720 ? bh : 720 - (bh - 720);
        final byHeight = bScore.compareTo(aScore);
        return byHeight != 0 ? byHeight : b.bitrate.compareTo(a.bitrate);
      });
    if (hls.isNotEmpty) {
      final s = hls.first;
      return PlayableStream(
        url: s.url.toString(),
        audio: AudioKind.sub,
        quality: '${s.videoResolution.height}p',
        isM3u8: true,
        headers: const {
          'User-Agent': _trailerUa,
          'Referer': 'https://www.youtube.com/',
        },
      );
    }

    final muxed = manifest.muxed.toList()
      ..sort((a, b) => b.bitrate.compareTo(a.bitrate));
    if (muxed.isEmpty) {
      throw StateError('no playable trailer stream');
    }
    final s = muxed.first;
    return PlayableStream(
      url: s.url.toString(),
      audio: AudioKind.sub,
      quality: s.qualityLabel,
      headers: const {
        'User-Agent': _trailerUa,
        'Referer': 'https://www.youtube.com/',
      },
    );
  } finally {
    yt.close();
  }
}

/// Last resort when YouTube refuses every direct client from this
/// device's address: public Piped instances resolve the same direct
/// stream server-side. Playback still happens in Anivio's player;
/// no Piped/YouTube interface is ever shown.
Future<PlayableStream> _resolvePiped(String id) async {
  const bases = [
    'https://pipedapi.kavin.rocks',
    'https://pipedapi.ducks.party',
    'https://api.piped.private.coffee',
    'https://api.piped.privacy.com.de',
  ];
  return _firstSuccess([
    for (final base in bases)
      () async {
        final response = await http
            .get(
              Uri.parse('$base/streams/$id'),
              headers: const {'User-Agent': _trailerUa},
            )
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          throw StateError('piped ${response.statusCode}');
        }
        final stream = pipedTrailerStream(jsonDecode(response.body));
        if (stream == null) throw StateError('no piped stream');
        return stream;
      }(),
  ]).timeout(const Duration(seconds: 20));
}

/// Direct stream from a Piped `/streams/:id` payload: HLS when
/// present, else the best muxed (audio+video) MP4 at most 720p.
PlayableStream? pipedTrailerStream(Object? payload) {
  if (payload is! Map) return null;
  final hls = payload['hls'];
  if (hls is String && hls.isNotEmpty) {
    return PlayableStream(
      url: hls,
      audio: AudioKind.sub,
      quality: 'auto',
      isM3u8: true,
      headers: const {'User-Agent': _trailerUa},
    );
  }
  final streams = payload['videoStreams'];
  if (streams is! List) return null;
  final muxed = <(int, String, String)>[];
  for (final entry in streams) {
    if (entry is! Map || entry['videoOnly'] == true) continue;
    final url = entry['url'];
    final quality = entry['quality'];
    if (url is! String || url.isEmpty || quality is! String) continue;
    final height =
        int.tryParse(RegExp(r'(\d+)p').firstMatch(quality)?.group(1) ?? '') ??
        0;
    if (height > 720) continue;
    muxed.add((height, quality, url));
  }
  if (muxed.isEmpty) return null;
  muxed.sort((a, b) => b.$1.compareTo(a.$1));
  return PlayableStream(
    url: muxed.first.$3,
    audio: AudioKind.sub,
    quality: muxed.first.$2,
    headers: const {'User-Agent': _trailerUa},
  );
}

Future<PlayableStream> _resolveDailymotion(String id) async {
  final embed = 'https://www.dailymotion.com/embed/video/$id';
  final response = await http
      .get(
        Uri.parse('https://www.dailymotion.com/player/metadata/video/$id'),
        headers: {'User-Agent': _trailerUa, 'Referer': embed},
      )
      .timeout(const Duration(seconds: 20));
  if (response.statusCode != 200) {
    throw StateError('trailer metadata ${response.statusCode}');
  }
  final url = dailymotionHlsUrl(jsonDecode(response.body));
  if (url == null) throw StateError('no playable trailer stream');
  return PlayableStream(
    url: url,
    audio: AudioKind.sub,
    quality: 'auto',
    isM3u8: true,
    headers: {'User-Agent': _trailerUa, 'Referer': embed},
  );
}

/// The `qualities.auto` HLS master from Dailymotion player metadata.
String? dailymotionHlsUrl(Object? metadata) {
  if (metadata is! Map) return null;
  final qualities = metadata['qualities'];
  if (qualities is! Map) return null;
  final auto = qualities['auto'];
  if (auto is! List) return null;
  for (final entry in auto) {
    if (entry is Map) {
      final url = entry['url'];
      if (url is String && url.contains('.m3u8')) return url;
    }
  }
  return null;
}

/// Full-screen trailer playback in Anivio's own player (media_kit +
/// the approved player chrome). No WebView, no external app, no
/// YouTube/Dailymotion interface.
class TrailerPlayerScreen extends StatefulWidget {
  const TrailerPlayerScreen({
    super.key,
    required this.title,
    required this.trailerId,
    required this.trailerSite,
    this.backend,
    this.resolver,
  });

  final String title;
  final String trailerId;
  final String? trailerSite;

  /// Test seams.
  final PlayerBackend? backend;
  final Future<PlayableStream> Function()? resolver;

  @override
  State<TrailerPlayerScreen> createState() => _TrailerPlayerScreenState();
}

class _TrailerPlayerScreenState extends State<TrailerPlayerScreen> {
  late final PlayerBackend _backend = widget.backend ?? MediaKitBackend();
  bool _loading = true;
  bool _failed = false;
  bool _controls = true;
  bool _landscape = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _backend.addListener(_rebuild);
    _load();
  }

  void _rebuild() {
    if (!mounted) return;
    if (_backend.error != null && !_loading) _failed = true;
    setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final stream =
          await (widget.resolver?.call() ??
              resolveTrailerStream(
                id: widget.trailerId,
                site: widget.trailerSite,
              ));
      if (!mounted) return;
      await _backend.open(stream);
      if (!mounted) return;
      setState(() => _loading = false);
      _armHide();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _armHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _backend.playing) setState(() => _controls = false);
    });
  }

  void _toggleControls() {
    setState(() => _controls = !_controls);
    if (_controls) _armHide();
  }

  Future<void> _toggleLandscape() async {
    _landscape = !_landscape;
    await SystemChrome.setPreferredOrientations(
      _landscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
    if (mounted) setState(() {});
  }

  Future<void> _close() async {
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    if (mounted) Navigator.of(context).pop();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _backend.removeListener(_rebuild);
    _backend.dispose();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return ColoredBox(
      color: const Color(0xFF050505),
      child: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              child: _backend.videoSurface(),
            ),
            if (_loading || (_backend.buffering && !_backend.ready))
              const Center(child: SakuraLoading(label: 'جارٍ تجهيز التريلر…')),
            if (_failed && !_loading)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'تعذّر تشغيل التريلر داخل التطبيق. تحقق من الاتصال وحاول مرة أخرى.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s14,
                          height: 1.8,
                          color: AnivioColour.ink,
                        ),
                      ),
                      const SizedBox(height: 16),
                      GestureDetector(
                        onTap: _load,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: AnivioColour.accent,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'إعادة المحاولة',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s14,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_controls) ...[
              PositionedDirectional(
                top: 12,
                start: 14,
                end: 14,
                child: Row(
                  children: [
                    chromeCircle(
                      onTap: _close,
                      child: Transform.flip(
                        flipX: rtl,
                        child: chromeIcon(
                          'assets/hero/chevron-left-o.svg',
                          size: 18,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              color: kPlayerInk,
                              fontSize: 15.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            'التريلر الرسمي',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              color: kPlayerDim,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    chromeCircle(
                      onTap: _toggleLandscape,
                      child: chromeIcon(
                        'assets/hero/arrows-pointing-out-o.svg',
                        size: 17,
                      ),
                    ),
                  ],
                ),
              ),
              if (!_loading && !_failed)
                Center(
                  child: PlayerPrimaryRow(
                    playing: _backend.playing,
                    onPlayPause: () async {
                      if (_backend.completed) {
                        await _backend.seekTo(Duration.zero);
                        await _backend.play();
                      } else if (_backend.playing) {
                        await _backend.pause();
                      } else {
                        await _backend.play();
                      }
                      _armHide();
                    },
                    onSeekBack: () => _backend.seekTo(
                      _backend.position - const Duration(seconds: 10),
                    ),
                    onSeekForward: () => _backend.seekTo(
                      _backend.position + const Duration(seconds: 10),
                    ),
                  ),
                ),
              if (!_loading && !_failed)
                PositionedDirectional(
                  start: 14,
                  end: 14,
                  bottom: 12,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PlayerScrubBar(
                        position: _backend.position,
                        duration: _backend.duration,
                        buffered: _backend.buffered,
                        onSeek: _backend.seekTo,
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Directionality(
                          textDirection: TextDirection.ltr,
                          child: Text(
                            '${_fmt(_backend.position)} / ${_fmt(_backend.duration)}',
                            style: const TextStyle(
                              color: kPlayerDim,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
