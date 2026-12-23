import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';

import 'hls_header_proxy.dart';
import 'stream_source.dart';
import '../design/anivio_design_system.dart';

/// What the app's player screen needs from a video engine. Lets tests swap in a fake.
/// The real engine is media_kit (libmpv): HLS, audio and subtitle tracks, speed, gestures.
class PlayerChrome {
  const PlayerChrome({
    required this.title,
    required this.onBack,
    required this.onSettings,
    this.subtitle = '',
    this.minimal = false,
    this.onFullscreen,
    this.onRotate,
    this.onNext,
    this.nextLabel = '',
    this.onEpisodes,
    this.onLock,
    this.onSpeed,
    this.onSubtitles,
    this.onQuality,
    this.qualityLabel = '',
    this.speedLabel = '',
    this.subtitlesOn = false,
    this.subtitlesLabel = '',
    this.episodesLabel = '',
    this.onSleep,
    this.sleepActive = false,
    this.sleepLabel = '',
    this.onComments,
    this.commentsLabel = '',
  });
  final String title, subtitle, nextLabel;
  final VoidCallback onBack, onSettings;
  final VoidCallback? onNext, onFullscreen, onRotate;
  final VoidCallback? onEpisodes,
      onLock,
      onSpeed,
      onSubtitles,
      onQuality,
      onSleep,
      onComments;
  final String qualityLabel,
      speedLabel,
      subtitlesLabel,
      episodesLabel,
      sleepLabel,
      commentsLabel;
  final bool subtitlesOn, sleepActive;

  /// Portrait: the design keeps the small video almost bare — play, seek and
  /// the episode info under it, no control bars.
  final bool minimal;
}

abstract class PlayerBackend extends ChangeNotifier {
  Future<void> open(PlayableStream s);
  bool get ready;
  bool get playing;
  bool get buffering;
  String? get error;
  double get rate;
  Duration get position;
  Duration get duration;
  bool get completed;
  Future<void> play();
  Future<void> pause();
  Future<void> seekTo(Duration d);
  Future<void> setRate(double r);
  Future<void> setSubtitle(SubtitleTrack? t);

  /// Subtitle control sheet values (preview): font size, background
  /// opacity, position 0 bottom / 1 middle / 2 top. Default no-op.
  void setSubtitleStyle({double size = 15, double bg = 0.62, int pos = 0}) {}

  /// Playback volume 0..1 (vertical-drag gesture, right side).
  /// Concrete with a no-op default so existing test doubles that
  /// implement the older surface keep compiling.
  double get volume => 1;
  Future<void> setVolume(double v) async {}

  /// How far the engine has buffered, for the scrub bar's buffered
  /// track. Zero when the engine does not report it.
  Duration get buffered => Duration.zero;

  /// The video with the library's touch controls (gestures, seek bar) and our top/bottom bars.
  Widget view(PlayerChrome chrome);

  /// The bare video surface, no library controls: the new shell's player
  /// draws the approved reference chrome itself over this. Subtitles
  /// still render (they are part of the surface, not the controls).
  Widget videoSurface({BoxFit fit = BoxFit.contain}) =>
      const ColoredBox(color: AnivioColors.background);
}

class MediaKitBackend extends PlayerBackend {
  MediaKitBackend() {
    // 96 MB demuxer cache (media_kit default is 32 MB): HLS
    // segments arrive in 4s chunks through the loopback proxy, and
    // the smaller cache underran into repeated buffering on fast
    // connections whenever a segment fetch hiccuped.
    _player = mk.Player(
      configuration: const mk.PlayerConfiguration(bufferSize: 96 * 1024 * 1024),
    );
    _video = VideoController(_player);
    _subs = [
      _player.stream.playing.listen((v) {
        _playing = v;
        // Playing with a playlist-known duration is ready even if
        // mpv has not reported a duration yet.
        if (v && _knownDuration > Duration.zero) _ready = true;
        notifyListeners();
      }),
      _player.stream.buffering.listen((v) {
        _buffering = v;
        // A buffering spell that never ends is a stall, ready or not:
        // without this the spinner could sit forever after playback
        // had started. The error lets the screen fall back / retry.
        if (v) {
          _armStallTimer();
        } else {
          _stallTimer?.cancel();
        }
        notifyListeners();
      }),
      _player.stream.buffer.listen((b) {
        if ((b - _buffered).abs() >= const Duration(seconds: 1)) {
          _buffered = b;
          notifyListeners();
        }
      }),
      _player.stream.volume.listen((v) {
        final next = (v / 100).clamp(0.0, 1.0);
        if ((next - _volume).abs() > 0.001) {
          _volume = next;
          notifyListeners();
        }
      }),
      _player.stream.error.listen((e) {
        _error = e;
        _stallTimer?.cancel();
        notifyListeners();
      }),
      _player.stream.duration.listen((d) {
        _duration = d;
        // Once ready, stay ready: a transient zero/growing engine
        // duration must not un-ready a playing VOD stream whose
        // playlist duration is already known.
        if (d > Duration.zero) _ready = true;
        if (_ready && !_buffering) _stallTimer?.cancel();
        notifyListeners();
      }),
      _player.stream.position.listen((p) {
        // 200ms steps: whole-second throttling made the scrub bar and
        // time label visibly steppy; notifying per engine tick would
        // rebuild the screen constantly.
        if ((p - _position).abs() >= const Duration(milliseconds: 200) ||
            p == Duration.zero) {
          _position = p;
          notifyListeners();
        }
      }),
      _player.stream.completed.listen((c) {
        if (c != _completed) {
          _completed = c;
          notifyListeners();
        }
      }),
      _player.stream.rate.listen((r) {
        _rate = r;
        notifyListeners();
      }),
    ];
  }
  late final mk.Player _player;
  late final VideoController _video;
  HlsHeaderProxy? _hlsProxy;
  late final List<dynamic> _subs;
  bool _playing = false, _buffering = false, _ready = false, _completed = false;
  Duration _position = Duration.zero, _duration = Duration.zero;

  /// VOD duration summed from the media playlist's `#EXTINF`
  /// entries by the HLS proxy. mpv can report a growing,
  /// live-like duration for proxied HLS even when the playlist is
  /// a finished VOD playlist; the playlist total is authoritative,
  /// so [duration] never reports less than it.
  Duration _knownDuration = Duration.zero;
  Duration _buffered = Duration.zero;
  String? _error;
  double _rate = 1;
  double _volume = 1;

  /// Stall watchdog: some failures never surface as an engine error —
  /// e.g. a host that answers with an HTML page instead of video leaves
  /// mpv buffering forever with no duration and no error. If nothing is
  /// ready 25s after [open], report a stall so the screen can fall back
  /// to the next variant instead of spinning forever.
  Timer? _stallTimer;
  static const _stallAfter = Duration(seconds: 25);

  void _armStallTimer() {
    _stallTimer?.cancel();
    _stallTimer = Timer(_stallAfter, () {
      if (_error == null && (!_ready || _buffering)) {
        _error = 'playback stalled: no video within ${_stallAfter.inSeconds}s';
        _buffering = false;
        notifyListeners();
      }
    });
  }

  /// MediaFire answers direct download links with a 302 to a repair /
  /// challenge page for non-browser clients. The backend returns no
  /// headers for these links, so send a plain browser User-Agent here
  /// (only for MediaFire hosts, and only when the stream carries no
  /// User-Agent of its own) to give the direct link its best chance.
  /// This cannot beat a host-side IP/challenge block — when the host
  /// refuses, the screen's variant fallback tries the next stream.
  static const _browserUa =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';

  /// Headers [open] sends for [s]: the source's own (MediaFire session
  /// cookies are load-bearing — without them the player gets an HTML
  /// page), plus a browser User-Agent for MediaFire hosts that carry
  /// none. Static and public so tests can assert the forwarding.
  static Map<String, String>? headersForStream(PlayableStream s) {
    final headers = Map<String, String>.from(s.headers);
    final host = Uri.tryParse(s.url)?.host ?? '';
    if (host.contains('mediafire.com') &&
        !headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = _browserUa;
    }
    return headers.isEmpty ? null : headers;
  }

  @override
  void dispose() {
    _stallTimer?.cancel();
    unawaited(_hlsProxy?.close() ?? Future<void>.value());
    _hlsProxy = null;
    for (final sub in _subs) {
      try {
        sub.cancel();
      } catch (_) {}
    }
    try {
      _player.dispose();
    } catch (_) {}
    super.dispose();
  }

  @override
  Future<void> open(PlayableStream s) async {
    _error = null;
    _ready = false;
    _completed = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _knownDuration = Duration.zero;
    _buffering = true;
    _buffered = Duration.zero;
    _armStallTimer();
    notifyListeners();
    try {
      // Header-gated HLS goes through the loopback proxy: mpv sends
      // httpHeaders for the playlist but not reliably for cross-host
      // segments on iOS, which made every addon episode load its
      // duration then die on 403 segments. The proxy fetches playlist
      // and segments with the source headers on-device.
      final headers = headersForStream(s);
      var playUrl = s.url;
      Map<String, String>? playHeaders = headers;
      final previousProxy = _hlsProxy;
      _hlsProxy = null;
      if (previousProxy != null) unawaited(previousProxy.close());
      // ALL HLS through loopback proxy: raw/addon streams often carry
      // no headers in the payload yet their segment CDN still rejects
      // mpv's cross-host requests (hardsub MP4 worked, addon HLS died
      // as "انقطع الاتصال" on good internet).
      if (s.isM3u8) {
        final proxyHeaders = {...?headers};
        if (!proxyHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
          proxyHeaders['User-Agent'] = _browserUa;
        }
        if (!proxyHeaders.keys.any((k) => k.toLowerCase() == 'referer')) {
          final u = Uri.tryParse(s.url);
          if (u != null) proxyHeaders['Referer'] = '${u.scheme}://${u.host}/';
        }
        _hlsProxy = await HlsHeaderProxy.start(proxyHeaders);
        _hlsProxy!.onVodDuration = (d) {
          if (d > _knownDuration) {
            _knownDuration = d;
            notifyListeners();
          }
        };
        playUrl = s.masterUrl == null
            ? _hlsProxy!.register(s.url, isPlaylist: true)
            : _hlsProxy!.registerVariant(s.masterUrl!, s.url);
        playHeaders = null;
        // Learn the VOD duration and warm the proxy's playlist
        // cache before mpv opens, so the seek bar shows the full
        // duration from the first frame instead of a growing
        // live-like total. Best effort with a short bound: a slow
        // playlist must not delay playback beyond the fetch mpv
        // would have done itself.
        await _hlsProxy!
            .prime(s.url)
            .timeout(const Duration(seconds: 6), onTimeout: () {});
        if (_hlsProxy!.vodDuration > _knownDuration) {
          _knownDuration = _hlsProxy!.vodDuration;
        }
      }
      // Bounded-range file stream (trailer): googlevideo refuses
      // mpv's open-ended first request (`Range: bytes=0-` = 403,
      // bounded range = 206, verified live 2026-12-23 — the root
      // cause of trailers never starting). Both the video file
      // and its external audio open through the loopback ranged
      // proxy, which rewrites every request into bounded chunks
      // with the stream's headers; mpv never talks to the CDN
      // directly, so no user-agent pinning is needed either.
      String? externalAudioUrl = s.externalAudioUrl;
      if (s.boundedRange && !s.isM3u8) {
        final proxyHeaders = {...?headers};
        if (!proxyHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
          proxyHeaders['User-Agent'] = _browserUa;
        }
        _hlsProxy = await HlsHeaderProxy.start(proxyHeaders);
        playUrl = _hlsProxy!.registerFile(
          s.url,
          contentLength: s.contentLength,
        );
        if (externalAudioUrl != null && externalAudioUrl.isNotEmpty) {
          externalAudioUrl = _hlsProxy!.registerFile(
            externalAudioUrl,
            contentLength: s.externalAudioContentLength,
            extension: 'm4a',
          );
        }
        playHeaders = null;
      }
      // Split adaptive stream (trailer): the external audio track
      // is fetched by mpv itself without Media.httpHeaders, and the
      // CDN answers 403 to some default user agents (verified live:
      // Lavf UA 403, client UA 206). Pin mpv's user-agent to the
      // stream's own so video and audio requests match the client
      // the URLs were issued for. (Skipped when the ranged proxy
      // above already carries both files.)
      final externalAudioUa = s.boundedRange || s.externalAudioUrl == null
          ? null
          : headers?.entries
                .where((e) => e.key.toLowerCase() == 'user-agent')
                .firstOrNull
                ?.value;
      if (externalAudioUa != null) {
        final platform = _player.platform;
        if (platform is mk.NativePlayer) {
          await platform.setProperty('user-agent', externalAudioUa);
        }
      }
      // Bounded: an open() that never returns must still resolve to
      // the error state (with retry), never an endless spinner.
      await _player
          .open(mk.Media(playUrl, httpHeaders: playHeaders), play: false)
          .timeout(_stallAfter);
      // Split adaptive stream (trailer): the video file carries no
      // audio, so attach the separate audio file as an external
      // track before the caller presses play. mpv syncs it to the
      // video timeline; both files share the same origin/duration.
      final externalAudio = externalAudioUrl;
      if (externalAudio != null && externalAudio.isNotEmpty) {
        // Bounded like the open itself: a hung external-audio
        // fetch must resolve to the error state so the caller can
        // fall through, never spin forever.
        await _player
            .setAudioTrack(mk.AudioTrack.uri(externalAudio))
            .timeout(const Duration(seconds: 10));
      }
    } catch (e) {
      _error = '$e';
      _buffering = false;
      _stallTimer?.cancel();
      notifyListeners();
    }
  }

  @override
  bool get ready => _ready;
  @override
  bool get playing => _playing;
  @override
  bool get buffering => _buffering;
  @override
  String? get error => _error;
  @override
  double get rate => _rate;
  @override
  Duration get position => _position;
  @override
  Duration get duration =>
      _duration > _knownDuration ? _duration : _knownDuration;
  @override
  bool get completed => _completed;
  @override
  double get volume => _volume;
  @override
  Duration get buffered => _buffered;

  @override
  Future<void> play() => _player.play();
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> seekTo(Duration d) => _player.seek(d);
  @override
  Future<void> setRate(double r) => _player.setRate(r);
  @override
  Future<void> setVolume(double v) async {
    _volume = v.clamp(0.0, 1.0);
    await _player.setVolume(_volume * 100);
  }

  @override
  Future<void> setSubtitle(SubtitleTrack? t) async {
    if (t == null) {
      await _player.setSubtitleTrack(mk.SubtitleTrack.no());
    } else {
      await _player.setSubtitleTrack(
        mk.SubtitleTrack.data(
          await t.loadSrt(),
          title: t.label,
          language: t.lang,
        ),
      );
    }
  }

  double _subSize = 15;
  double _subBg = 0.62;
  int _subPos = 0;

  @override
  void setSubtitleStyle({double size = 15, double bg = 0.62, int pos = 0}) {
    _subSize = size;
    _subBg = bg;
    _subPos = pos;
    notifyListeners();
  }

  @override
  Widget videoSurface({BoxFit fit = BoxFit.contain}) {
    // Own subtitle overlay: media_kit's SubtitleView caches its
    // padding at init (position never moved) and scales the font by
    // sqrt(area/1080p) (size 23 rendered ~8px on a phone). Here size,
    // background and position apply exactly as chosen, live.
    return Stack(
      fit: StackFit.expand,
      children: [
        Video(
          controller: _video,
          controls: NoVideoControls,
          fit: fit,
          fill: AnivioColors.background,
          subtitleViewConfiguration: const SubtitleViewConfiguration(
            visible: false,
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: StreamBuilder<List<String>>(
              stream: _player.stream.subtitle,
              initialData: _player.state.subtitle,
              builder: (context, snapshot) {
                final lines = (snapshot.data ?? const <String>[])
                    .map((l) => l.trim())
                    .where((l) => l.isNotEmpty)
                    .toList();
                if (lines.isEmpty) return const SizedBox.shrink();
                return Align(
                  alignment: _subPos == 2
                      ? Alignment.topCenter
                      : _subPos == 1
                      ? Alignment.center
                      : Alignment.bottomCenter,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      _subPos == 2 ? 54 : 14,
                      14,
                      _subPos == 0 ? 86 : 14,
                    ),
                    child: Text(
                      lines.join('\n'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        height: 1.45,
                        fontSize: _subSize,
                        color: const Color(0xffffffff),
                        fontWeight: FontWeight.w800,
                        backgroundColor: Color.fromRGBO(0, 0, 0, _subBg),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  /// Dead-code removal: this used to build media_kit's
  /// MaterialVideoControls with a second, unapproved control layout.
  /// Nothing calls it — the screen draws the approved chrome over
  /// [videoSurface] — so it now returns that same bare surface
  /// instead of a competing set of controls.
  @override
  Widget view(PlayerChrome c) => videoSurface();
}
