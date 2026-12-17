/// Mia on the login screen — installed from the approved preview
/// (anivio-mia-login-preview, approved 2026-12-15 «ركّب ميا الدخول في
/// التطبيق»). Layer 3 (Flutter UI) of the 3-layer structure: values come
/// from design_tokens.json via [AnivioMiaLogin] in the Dart Design System.
///
/// States, exactly as the preview: idle (breathing/blink/wandering gaze),
/// user (eyes follow the caret), cover (the user's own cover-eyes video
/// plays and holds its last frame), peek (uncover video, shy), error
/// (sad, shake, tear), success (happy, sakura petals). Reduced motion or
/// a video failure swaps the clips for their own first/last still frames.
/// Drawn hands are never used — he rejected them outright.
library;

import 'dart:async';
import 'dart:convert' show base64Decode;
import 'dart:io' show File;
import 'dart:math' as math;
import 'dart:typed_data' show Uint8List;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path_provider/path_provider.dart';

import 'anivio_design_system.dart';
import 'mia_artwork.dart';
import 'mia_login_media.dart';

enum MiaLoginState { idle, user, cover, peek, error, success }

final Uint8List _artBytes = base64Decode(miaArtworkBase64);
final Uint8List _coverStillBytes = base64Decode(miaCoverStillWebpBase64);
final Uint8List _openStillBytes = base64Decode(miaOpenStillWebpBase64);

class MiaLoginMedallion extends StatefulWidget {
  const MiaLoginMedallion({
    super.key,
    required this.state,
    this.gaze = Offset.zero,
    this.size = AnivioMiaLogin.medallion,
    this.reducedMotion,
  });

  final MiaLoginState state;

  /// Iris offset in preview units (1000-unit face box), e.g. caret follow.
  final Offset gaze;

  final double size;
  final bool? reducedMotion;

  @override
  State<MiaLoginMedallion> createState() => MiaLoginMedallionState();
}

class MiaLoginMedallionState extends State<MiaLoginMedallion>
    with TickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: AnivioMiaLogin.breathMs),
  )..repeat(reverse: true);
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  );
  late final AnimationController _petals = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3400),
  );

  Timer? _blinkTimer;
  Timer? _wanderTimer;
  Timer? _stillTimer;
  bool _blinking = false;
  Offset _wander = Offset.zero;
  double _wanderTilt = 0;

  // Video layer: none -> covering -> covered -> uncovering -> none,
  // tracked independently of the expression state, as in the preview.
  // Interrupting mid-clip seeks the reverse clip to the mirrored time.
  mk.Player? _coverPlayer;
  mk.Player? _uncoverPlayer;
  VideoController? _coverVideo;
  VideoController? _uncoverVideo;
  String _phase = 'none';
  bool _videoOK = true;
  bool _primed = false;
  bool _showCoverStill = false;
  bool _showOpenStill = false;
  final List<StreamSubscription<dynamic>> _subs = [];

  bool get _reduced =>
      widget.reducedMotion ??
      MediaQuery.maybeDisableAnimationsOf(context) ??
      false;

  bool get _canVideo => !_reduced && _videoOK && _primed;

  bool get _overlayOn =>
      _phase != 'none' || _showCoverStill || _showOpenStill;

  @override
  void initState() {
    super.initState();
    _scheduleBlink();
    _wanderTimer = Timer.periodic(const Duration(milliseconds: 4200), (_) {
      if (!mounted || _reduced || widget.state != MiaLoginState.idle) return;
      final r = math.Random();
      setState(() {
        _wander = Offset(r.nextDouble() * 16 - 8, r.nextDouble() * 6 - 1);
        _wanderTilt = r.nextDouble() * 2 - 1;
      });
    });
  }

  @override
  void didUpdateWidget(MiaLoginMedallion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state == widget.state) return;
    final s = widget.state;
    if (s == MiaLoginState.cover) {
      _startCover();
    } else if (oldWidget.state == MiaLoginState.cover &&
        s != MiaLoginState.error &&
        s != MiaLoginState.success) {
      _startUncover();
    }
    if (s == MiaLoginState.error) {
      _stopVideos();
      if (!_reduced) _shake.forward(from: 0);
    }
    if (s == MiaLoginState.success) {
      _stopVideos();
      if (!_reduced) _petals.forward(from: 0);
    }
    _syncStills(oldWidget.state);
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _wanderTimer?.cancel();
    _stillTimer?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    _coverPlayer?.dispose();
    _uncoverPlayer?.dispose();
    _breath.dispose();
    _shake.dispose();
    _petals.dispose();
    super.dispose();
  }

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer(
      Duration(milliseconds: 2400 + math.Random().nextInt(2600)),
      () {
        if (!mounted) return;
        final s = widget.state;
        if (!_reduced &&
            s != MiaLoginState.cover &&
            s != MiaLoginState.success &&
            s != MiaLoginState.error) {
          setState(() => _blinking = true);
          Timer(const Duration(milliseconds: 130), () {
            if (mounted) setState(() => _blinking = false);
          });
        }
        _scheduleBlink();
      },
    );
  }

  /// First touch anywhere on the login screen primes both clips (decode
  /// to temp files, open muted, pause), as fixed in the preview, so the
  /// cover clip starts inside the password-field tap with no delay.
  Future<void> prime() async {
    if (_primed || !_videoOK) return;
    _primed = true;
    try {
      final dir = await getTemporaryDirectory();
      Future<File> write(String name, String b64) async {
        final f = File('${dir.path}/$name');
        if (!await f.exists() || await f.length() == 0) {
          await f.writeAsBytes(base64Decode(b64), flush: true);
        }
        return f;
      }

      final cover = await write('mia-cover-eyes.mp4', miaCoverEyesMp4Base64);
      final uncover = await write(
        'mia-uncover-eyes.mp4',
        miaUncoverEyesMp4Base64,
      );
      if (!mounted) return;
      _coverPlayer = mk.Player();
      _uncoverPlayer = mk.Player();
      _coverVideo = VideoController(_coverPlayer!);
      _uncoverVideo = VideoController(_uncoverPlayer!);
      for (final p in [_coverPlayer!, _uncoverPlayer!]) {
        await p.setVolume(0);
        await p.setPlaylistMode(mk.PlaylistMode.none);
      }
      _subs.add(
        _coverPlayer!.stream.completed.listen((done) {
          if (done && _phase == 'covering') {
            setState(() => _phase = 'covered'); // holds last frame
          }
        }),
      );
      _subs.add(
        _uncoverPlayer!.stream.completed.listen((done) {
          if (done && _phase == 'uncovering') {
            setState(() => _phase = 'none');
          }
        }),
      );
      _subs.add(_coverPlayer!.stream.error.listen((_) => _videoFail()));
      _subs.add(_uncoverPlayer!.stream.error.listen((_) => _videoFail()));
      await _coverPlayer!.open(mk.Media(cover.path), play: false);
      await _uncoverPlayer!.open(mk.Media(uncover.path), play: false);
      if (!mounted) return;
      setState(() {});
      // If she should already be covering (password focused before the
      // prime finished), start now.
      if (widget.state == MiaLoginState.cover) _startCover();
    } catch (_) {
      _videoFail();
    }
  }

  void _videoFail() {
    if (!_videoOK) return;
    _videoOK = false;
    _stopVideos();
    _syncStills(widget.state);
    if (mounted) setState(() {});
  }

  Duration _mirror(mk.Player from, mk.Player to) {
    final d = to.state.duration == Duration.zero
        ? const Duration(milliseconds: AnivioMiaLogin.clipMs)
        : to.state.duration;
    final t = d - from.state.position;
    return t < Duration.zero ? Duration.zero : t;
  }

  Future<void> _playFrom(mk.Player p, Duration t) async {
    try {
      await p.seek(t);
      await p.play();
    } catch (_) {
      _videoFail();
    }
  }

  void _startCover() {
    if (!_canVideo || _coverPlayer == null) {
      _syncStills(MiaLoginState.idle);
      return;
    }
    if (_phase == 'covering' || _phase == 'covered') return;
    final t = _phase == 'uncovering'
        ? _mirror(_uncoverPlayer!, _coverPlayer!)
        : Duration.zero;
    setState(() {
      _phase = 'covering';
      _showCoverStill = false;
      _showOpenStill = false;
    });
    _uncoverPlayer!.pause();
    _playFrom(_coverPlayer!, t);
  }

  void _startUncover() {
    if (!_canVideo || _uncoverPlayer == null) {
      _syncStills(MiaLoginState.cover);
      return;
    }
    if (_phase == 'none' || _phase == 'uncovering') return;
    final t = _phase == 'covering'
        ? _mirror(_coverPlayer!, _uncoverPlayer!)
        : Duration.zero;
    setState(() => _phase = 'uncovering');
    _coverPlayer!.pause();
    _playFrom(_uncoverPlayer!, t);
  }

  void _stopVideos() {
    _phase = 'none';
    _coverPlayer?.pause();
    _uncoverPlayer?.pause();
    if (mounted) setState(() {});
  }

  /// Stills stand in whenever the clip cannot move: reduced motion,
  /// not primed yet, or video failure. Cover shows the last frame;
  /// leaving cover flashes the first frame, then back to living art.
  void _syncStills(MiaLoginState prev) {
    if (_canVideo && _coverPlayer != null) {
      if (_showCoverStill || _showOpenStill) {
        setState(() {
          _showCoverStill = false;
          _showOpenStill = false;
        });
      }
      return;
    }
    final s = widget.state;
    if (s == MiaLoginState.error || s == MiaLoginState.success) {
      _stillTimer?.cancel();
      if (_showCoverStill || _showOpenStill) {
        setState(() {
          _showCoverStill = false;
          _showOpenStill = false;
        });
      }
      return;
    }
    if (s == MiaLoginState.cover) {
      _stillTimer?.cancel();
      setState(() {
        _showCoverStill = true;
        _showOpenStill = false;
      });
    } else if (prev == MiaLoginState.cover) {
      setState(() {
        _showCoverStill = false;
        _showOpenStill = true;
      });
      _stillTimer?.cancel();
      _stillTimer = Timer(const Duration(milliseconds: 450), () {
        if (mounted) setState(() => _showOpenStill = false);
      });
    }
  }

  Offset get _gaze {
    switch (widget.state) {
      case MiaLoginState.idle:
        return _reduced ? Offset.zero : _wander;
      case MiaLoginState.user:
        return widget.gaze;
      case MiaLoginState.cover:
        return const Offset(0, 6);
      case MiaLoginState.peek:
        return const Offset(-11, 9);
      case MiaLoginState.error:
        return const Offset(0, 10);
      case MiaLoginState.success:
        return Offset.zero;
    }
  }

  double get _tiltDeg {
    switch (widget.state) {
      case MiaLoginState.idle:
        return _reduced ? 0 : _wanderTilt;
      case MiaLoginState.user:
        return widget.gaze.dx * 0.14;
      case MiaLoginState.peek:
        return -2.5;
      default:
        return 0;
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    final s = widget.state;
    // Base art and overlay share one identical box (110%, left -7.5%,
    // top -4%) so face, sakura and hair stay inside with margin and
    // the clip aligns landmark-for-landmark — no jump, no split face.
    final artBox = Positioned(
      left: -0.075 * size,
      top: -0.04 * size,
      width: AnivioMiaLogin.artScale * size,
      height: AnivioMiaLogin.artScale * size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!_overlayOn) ...[
            Image.memory(_artBytes, fit: BoxFit.fill),
            Opacity(
              opacity: 0.26,
              child: Image.memory(_artBytes, fit: BoxFit.fill),
            ),
            CustomPaint(
              painter: _MiaFacePainter(
                state: s,
                gaze: _gaze,
                blink: _blinking,
              ),
            ),
          ],
          if (_showOpenStill) Image.memory(_openStillBytes, fit: BoxFit.fill),
          if (_showCoverStill)
            Image.memory(_coverStillBytes, fit: BoxFit.fill),
          if ((_phase == 'covering' || _phase == 'covered') &&
              _coverVideo != null)
            Video(
              controller: _coverVideo!,
              controls: NoVideoControls,
              fit: BoxFit.fill,
              fill: Colors.transparent,
            ),
          if (_phase == 'uncovering' && _uncoverVideo != null)
            Video(
              controller: _uncoverVideo!,
              controls: NoVideoControls,
              fit: BoxFit.fill,
              fill: Colors.transparent,
            ),
        ],
      ),
    );

    return Semantics(
      label: 'ميا',
      child: AnimatedContainer(
        duration: _reduced
            ? Duration.zero
            : const Duration(milliseconds: 350),
        curve: Curves.ease,
        width: size,
        height: size,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const RadialGradient(
                  center: Alignment(0, -0.4),
                  radius: 0.85,
                  colors: [Color(0xFF2C0D17), Color(0xFF10050A)],
                  stops: [0, 0.74],
                ),
                border: Border.all(
                  color: const Color(0x6BFB7185),
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x9E000000),
                    blurRadius: 38,
                    offset: Offset(0, 16),
                  ),
                  BoxShadow(color: Color(0x38E11D48), blurRadius: 30),
                ],
              ),
              child: ClipOval(
                child: AnimatedBuilder(
                  animation: Listenable.merge([_breath, _shake]),
                  builder: (context, child) {
                    final b = _reduced
                        ? 0.0
                        : Curves.easeInOut.transform(_breath.value);
                    final shakeX = _shake.isAnimating
                        ? math.sin(_shake.value * math.pi * 4) *
                              7 *
                              (1 - _shake.value)
                        : 0.0;
                    return Transform.translate(
                      offset: Offset(
                        shakeX,
                        _reduced ? 0 : 2.5 - 5 * b,
                      ),
                      child: Transform.scale(
                        scale: _reduced ? 1 : 1 + 0.005 * b,
                        child: child,
                      ),
                    );
                  },
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: _tiltDeg * math.pi / 180),
                    duration: _reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 450),
                    curve: Curves.ease,
                    builder: (context, angle, child) =>
                        Transform.rotate(angle: angle, child: child),
                    child: Stack(clipBehavior: Clip.none, children: [artBox]),
                  ),
                ),
              ),
            ),
            // Glass sheen over the medallion (preview .glass).
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      center: const Alignment(0, -1.1),
                      radius: 1.1,
                      colors: [
                        Colors.white.withValues(alpha: 0.16),
                        Colors.transparent,
                      ],
                      stops: const [0, 0.55],
                    ),
                  ),
                ),
              ),
            ),
            if (!_reduced)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedBuilder(
                    animation: _petals,
                    builder: (context, _) => _petals.value == 0
                        ? const SizedBox.shrink()
                        : CustomPaint(
                            painter: _PetalsPainter(_petals.value),
                          ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Face overlay ported from the preview SVG (1000-unit box): blush,
/// irises that follow [gaze], lids, mouth variants, tear. No hands.
class _MiaFacePainter extends CustomPainter {
  _MiaFacePainter({
    required this.state,
    required this.gaze,
    required this.blink,
  });

  final MiaLoginState state;
  final Offset gaze;
  final bool blink;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 1000;
    canvas.scale(k, k);
    final blushOpacity = switch (state) {
      MiaLoginState.idle => 0.22,
      MiaLoginState.user => 0.34,
      MiaLoginState.cover => 0.55,
      MiaLoginState.peek => 0.85,
      MiaLoginState.error => 0.1,
      MiaLoginState.success => 0.7,
    };
    for (final c in [const Offset(342, 562), const Offset(670, 542)]) {
      final rect = Rect.fromCenter(center: c, width: 124, height: 60);
      canvas.drawOval(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFFB7185).withValues(alpha: 0.55 * blushOpacity),
              const Color(0xFFFB7185).withValues(alpha: 0.28 * blushOpacity),
              Colors.transparent,
            ],
            stops: const [0, 0.62, 1],
          ).createShader(rect),
      );
    }

    void eye({
      required Path shape,
      required Path clip,
      required Offset iris,
      required double r,
      required Path lash,
      required Path patch,
      required Path arc,
    }) {
      if (state == MiaLoginState.success) {
        canvas.drawPath(
          patch,
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFFFE9D6), Color(0xFFF6CDB0)],
            ).createShader(patch.getBounds()),
        );
        canvas.drawPath(
          arc,
          Paint()
            ..color = const Color(0xFF3A0F1A)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 11
            ..strokeCap = StrokeCap.round,
        );
        return;
      }
      canvas.drawPath(shape, Paint()..color = const Color(0xFFFFF7F2));
      canvas.save();
      canvas.clipPath(clip);
      final c = iris + gaze;
      final rect = Rect.fromCircle(center: c, radius: r);
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(0, -0.24),
            colors: const [
              Color(0xFFFB7185),
              Color(0xFFD61F42),
              Color(0xFF8E1230),
              Color(0xFF4D0A1A),
            ],
            stops: const [0, 0.38, 0.74, 1],
          ).createShader(rect),
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: c + Offset(0, -r * 0.62),
          width: r * 2,
          height: r * 1.08,
        ),
        Paint()..color = const Color(0x732B060D),
      );
      canvas.drawOval(
        Rect.fromCenter(center: c + const Offset(0, 3), width: 26, height: 36),
        Paint()..color = const Color(0xFF2B060D),
      );
      canvas.drawCircle(
        c + const Offset(14, -16),
        7.5,
        Paint()..color = Colors.white.withValues(alpha: 0.95),
      );
      canvas.drawCircle(
        c + const Offset(-13, 13),
        4,
        Paint()..color = const Color(0xFFFECDD3).withValues(alpha: 0.9),
      );
      canvas.restore();
      canvas.drawPath(
        lash,
        Paint()
          ..color = const Color(0xFF240A12)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 12
          ..strokeCap = StrokeCap.round,
      );
      final lidAmount = blink
          ? 1.0
          : (state == MiaLoginState.error ? 0.52 : 0.0);
      if (lidAmount > 0) {
        canvas.save();
        canvas.clipPath(shape);
        final b = shape.getBounds();
        canvas.drawRect(
          Rect.fromLTWH(b.left, b.top, b.width, b.height * lidAmount),
          Paint()
            ..shader = const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFFFE9D6), Color(0xFFF6CDB0)],
            ).createShader(b),
        );
        canvas.restore();
      }
    }

    Path p(List<(double, double, double, double, double, double)> segs, double x, double y) {
      final path = Path()..moveTo(x, y);
      for (final s in segs) {
        path.quadraticBezierTo(s.$1, s.$2, s.$3, s.$4);
        if (s.$5 != 0 || s.$6 != 0) path.quadraticBezierTo(s.$5, s.$6, x, y);
      }
      return path..close();
    }

    eye(
      shape: p([(383, 446, 440, 490, 390, 542)], 326, 500),
      clip: p([(383, 446, 440, 490, 390, 542)], 326, 500),
      iris: const Offset(392, 500),
      r: 37,
      lash: Path()
        ..moveTo(312, 492)
        ..quadraticBezierTo(383, 440, 442, 488),
      patch: p([(383, 436, 450, 490, 390, 552)], 316, 502),
      arc: Path()
        ..moveTo(340, 504)
        ..quadraticBezierTo(384, 460, 430, 496),
    );
    eye(
      shape: p([(609, 428, 666, 472, 616, 524)], 550, 482),
      clip: p([(609, 428, 666, 472, 616, 524)], 550, 482),
      iris: const Offset(606, 484),
      r: 36,
      lash: Path()
        ..moveTo(548, 476)
        ..quadraticBezierTo(609, 422, 680, 458),
      patch: p([(609, 418, 676, 472, 616, 534)], 540, 484),
      arc: Path()
        ..moveTo(564, 486)
        ..quadraticBezierTo(610, 442, 656, 478),
    );

    if (state == MiaLoginState.error) {
      final tear = Path()
        ..moveTo(340, 540)
        ..quadraticBezierTo(326, 566, 340, 578)
        ..quadraticBezierTo(354, 566, 340, 540)
        ..close();
      canvas.drawPath(tear, Paint()..color = const Color(0xFFBAE6FD));
    }

    // Mouth: cover patch first where the preview swaps the smile out.
    if (state == MiaLoginState.peek ||
        state == MiaLoginState.error ||
        state == MiaLoginState.success) {
      final rect = Rect.fromCenter(
        center: const Offset(507, 633),
        width: 120,
        height: 72,
      );
      canvas.drawOval(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              const Color(0xFFFDE3D0),
              const Color(0xFFFDE3D0).withValues(alpha: 0),
            ],
            stops: const [0.55, 1],
          ).createShader(rect),
      );
    }
    final mouthPaint = Paint()
      ..color = const Color(0xFF9C3D4E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.5
      ..strokeCap = StrokeCap.round;
    switch (state) {
      case MiaLoginState.peek:
        canvas.drawPath(
          Path()
            ..moveTo(486, 640)
            ..quadraticBezierTo(507, 634, 528, 638),
          mouthPaint,
        );
      case MiaLoginState.error:
        canvas.drawPath(
          Path()
            ..moveTo(478, 650)
            ..quadraticBezierTo(507, 628, 536, 650),
          mouthPaint,
        );
      case MiaLoginState.success:
        final happy = Path()
          ..moveTo(464, 617)
          ..quadraticBezierTo(507, 680, 551, 615)
          ..quadraticBezierTo(507, 641, 464, 617)
          ..close();
        canvas.drawPath(
          happy,
          Paint()
            ..shader = RadialGradient(
              center: const Alignment(0, -0.4),
              colors: const [Color(0xFFA63A4E), Color(0xFF5F1A2B)],
            ).createShader(happy.getBounds()),
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: const Offset(507, 652),
            width: 38,
            height: 20,
          ),
          Paint()..color = const Color(0xFFE0657F),
        );
      default:
        canvas.drawPath(
          Path()
            ..moveTo(466, 622)
            ..quadraticBezierTo(507, 647, 549, 619),
          mouthPaint,
        );
    }
  }

  @override
  bool shouldRepaint(_MiaFacePainter old) =>
      old.state != state || old.gaze != gaze || old.blink != blink;
}

class _PetalsPainter extends CustomPainter {
  _PetalsPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final r = math.Random(7);
    for (var i = 0; i < 16; i++) {
      final x = (0.06 + r.nextDouble() * 0.88) * size.width;
      final delay = r.nextDouble() * 0.7 / 3.4;
      final drift = (r.nextDouble() * 90 - 45) * size.width / 212;
      final s = 9 + r.nextDouble() * 9;
      final local = ((t - delay) / (2.4 / 3.4)).clamp(0.0, 1.0);
      if (local <= 0 || local >= 1) continue;
      final y = size.height * 0.06 - 8 + local * (250 * size.height / 212 + 8);
      final opacity = local < 0.14
          ? local / 0.14 * 0.95
          : (local > 0.8 ? (1 - local) / 0.2 * 0.95 : 0.95);
      canvas.save();
      canvas.translate(x + drift * local, y);
      canvas.rotate(local * 5.2);
      final rect = Rect.fromLTWH(-s / 2, -s / 2, s, s);
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          rect,
          topLeft: Radius.circular(s * 0.85),
          topRight: Radius.circular(s * 0.04),
          bottomRight: Radius.circular(s * 0.85),
          bottomLeft: Radius.circular(s * 0.04),
        ),
        Paint()
          ..shader = LinearGradient(
            colors: [
              const Color(0xFFFDA4AF).withValues(alpha: opacity),
              const Color(0xFFE11D48).withValues(alpha: opacity),
            ],
          ).createShader(rect),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PetalsPainter old) => old.t != t;
}
