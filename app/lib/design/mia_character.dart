/// Mia's approved permanent identity (anivio-mia-new-identity-preview,
/// approved 2026-12-17): the soft simple body he chose, in Anivio's
/// identity — deep-black body with crimson edges, cream face, and a
/// sakura flower on her antenna instead of the ball.
///
/// This is a direct Flutter port of the preview's SVG geometry
/// (viewBox 340x384) and state choreography. The sakura reacts with
/// her in every state: it opens while listening, spins slowly while
/// thinking, trembles while talking, blooms and sheds petals on
/// success, wilts when sad, closes into a bud asleep, and bows shyly
/// while she covers her eyes — dipping deeper each time she peeks at
/// the password. Tapping Mia spins the flower, sheds petals, and she
/// smiles. No image or video assets: one CustomPainter everywhere.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

enum MiaCharacterState {
  idle,
  listening,
  thinking,
  talking,
  success,
  sad,
  sleep,
  cover,
  writing,
}

class MiaCharacter extends StatefulWidget {
  const MiaCharacter({
    super.key,
    this.state = MiaCharacterState.idle,
    this.size = 62,
    this.gaze = Offset.zero,
    this.onTap,
    this.reducedMotion,
    this.semanticLabel = 'ميا، مساعدة Anivio',
  });

  final MiaCharacterState state;

  /// Width in logical pixels; height follows the preview ratio.
  final double size;

  /// Extra eye offset in preview units (login caret-follow).
  final Offset gaze;
  final VoidCallback? onTap;
  final bool? reducedMotion;

  /// Null = decorative (message bubbles: she must not announce
  /// her name again beside every reply).
  final String? semanticLabel;

  @override
  State<MiaCharacter> createState() => _MiaCharacterState();
}

class _MiaCharacterState extends State<MiaCharacter>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 60),
  );
  DateTime _stateSince = DateTime.now();
  DateTime? _tappedAt;
  MiaCharacterState _from = MiaCharacterState.idle;

  bool get _reduced =>
      widget.reducedMotion ??
      MediaQuery.maybeDisableAnimationsOf(context) ??
      false;

  /// True while the app is not in the foreground: her clock stops
  /// instead of ticking unseen (resumed on return, same pose math —
  /// it is wall-clock based, so she picks up exactly where time is).
  bool _appPaused = false;

  @override
  void initState() {
    super.initState();
    _from = widget.state;
    WidgetsBinding.instance.addObserver(this);
    // The clock starts in didChangeDependencies, the first point
    // TickerMode / reduced-motion are readable.
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncClock();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final paused = state != AppLifecycleState.resumed;
    if (paused == _appPaused) return;
    _appPaused = paused;
    if (mounted) _syncClock();
  }

  /// Her visible animation is unchanged; the ticker simply does not
  /// run when she cannot be seen or must not move: TickerMode off
  /// (hidden tab / covered route), app backgrounded, or reduced
  /// motion (where every frame painted the identical still pose).
  void _syncClock() {
    final shouldRun =
        !_reduced && !_appPaused && TickerMode.valuesOf(context).enabled;
    if (shouldRun && !_clock.isAnimating) {
      _clock.repeat();
    } else if (!shouldRun && _clock.isAnimating) {
      _clock.stop();
    }
  }

  @override
  void didUpdateWidget(MiaCharacter old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      _from = old.state;
      _stateSince = DateTime.now();
    }
    if (old.reducedMotion != widget.reducedMotion) _syncClock();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.dispose();
    super.dispose();
  }

  void _tap() {
    if (!_reduced) setState(() => _tappedAt = DateTime.now());
    widget.onTap?.call();
  }

  Widget _paint(double height) => SizedBox(
    width: widget.size,
    height: height,
    child: AnimatedBuilder(
      animation: _clock,
      builder: (context, _) {
        final now = DateTime.now();
        final stateAge = now.difference(_stateSince).inMilliseconds / 1000;
        final tapAge = _tappedAt == null
            ? 99.0
            : now.difference(_tappedAt!).inMilliseconds / 1000;
        return CustomPaint(
          painter: _MiaPainter(
            state: widget.state,
            from: _from,
            stateAge: stateAge,
            tapAge: tapAge,
            time: _reduced ? 0 : now.millisecondsSinceEpoch / 1000,
            gaze: widget.gaze,
            reduced: _reduced,
          ),
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final height = widget.size * 384 / 340;
    if (widget.semanticLabel == null && widget.onTap == null) {
      return ExcludeSemantics(child: _paint(height));
    }
    return Semantics(
      button: widget.onTap != null,
      label: widget.semanticLabel,
      onTap: widget.onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: ExcludeSemantics(child: _paint(height)),
      ),
    );
  }
}

class _Pose {
  const _Pose({
    this.tilt = 0,
    this.dy = 0,
    this.scaleY = 1,
    this.eyeDx = 0,
    this.eyeDy = 0,
    this.eyeScale = 1,
    this.eyeScaleY = 1,
    this.handL = Offset.zero,
    this.handLRot = 0,
    this.handR = Offset.zero,
    this.handRRot = 0,
    this.antennaRot = 0,
    this.flowerRot = 0,
    this.flowerScale = 1,
    this.petalScale = 1,
    this.flowerDy = 0,
    this.flowerDim = 0,
    this.blush = .38,
  });

  final double tilt, dy, scaleY, eyeDx, eyeDy, eyeScale, eyeScaleY;
  final Offset handL, handR;
  final double handLRot, handRRot, antennaRot;
  final double flowerRot, flowerScale, petalScale, flowerDy, flowerDim;
  final double blush;

  static _Pose lerp(_Pose a, _Pose b, double t) => _Pose(
    tilt: _l(a.tilt, b.tilt, t),
    dy: _l(a.dy, b.dy, t),
    scaleY: _l(a.scaleY, b.scaleY, t),
    eyeDx: _l(a.eyeDx, b.eyeDx, t),
    eyeDy: _l(a.eyeDy, b.eyeDy, t),
    eyeScale: _l(a.eyeScale, b.eyeScale, t),
    eyeScaleY: _l(a.eyeScaleY, b.eyeScaleY, t),
    handL: Offset.lerp(a.handL, b.handL, t)!,
    handLRot: _l(a.handLRot, b.handLRot, t),
    handR: Offset.lerp(a.handR, b.handR, t)!,
    handRRot: _l(a.handRRot, b.handRRot, t),
    antennaRot: _l(a.antennaRot, b.antennaRot, t),
    flowerRot: _l(a.flowerRot, b.flowerRot, t),
    flowerScale: _l(a.flowerScale, b.flowerScale, t),
    petalScale: _l(a.petalScale, b.petalScale, t),
    flowerDy: _l(a.flowerDy, b.flowerDy, t),
    flowerDim: _l(a.flowerDim, b.flowerDim, t),
    blush: _l(a.blush, b.blush, t),
  );

  static double _l(double a, double b, double t) => a + (b - a) * t;
}

class _MiaPainter extends CustomPainter {
  const _MiaPainter({
    required this.state,
    required this.from,
    required this.stateAge,
    required this.tapAge,
    required this.time,
    required this.gaze,
    required this.reduced,
  });

  final MiaCharacterState state, from;
  final double stateAge, tapAge, time;
  final Offset gaze;
  final bool reduced;

  static const _crimson = Color(0xFFE11D48);
  static const _soft = Color(0xFFFB7185);
  static const _cream = Color(0xFFFFF3E2);
  static const _ink = Color(0xFF171114);

  double get _t => reduced ? 0 : time;
  bool get _tapped => tapAge < .95;

  _Pose _poseFor(MiaCharacterState s) {
    final sway = reduced ? 0.0 : math.sin(_t * math.pi * 2 / 4.2) * 3.5;
    final flowerSway = reduced ? 0.0 : math.sin(_t * math.pi * 2 / 3.4) * 4.5;
    final petalPulse = reduced
        ? 1.0
        : 1 + (math.sin(_t * math.pi * 2 / 3.4) * .5 + .5) * .06;
    return switch (s) {
      MiaCharacterState.idle => _Pose(
        antennaRot: sway,
        flowerRot: flowerSway,
        petalScale: petalPulse,
      ),
      MiaCharacterState.listening => _Pose(
        tilt: -5,
        eyeDx: 7,
        eyeDy: -3,
        eyeScale: 1.07,
        handL: const Offset(14, -54),
        handLRot: 16,
        antennaRot: -11,
        flowerRot: reduced
            ? -14
            : -13.5 + math.sin(_t * math.pi * 2 / 1.7) * 3.5,
        flowerScale: 1.09,
        petalScale: 1.13,
        blush: .5,
      ),
      MiaCharacterState.thinking => _Pose(
        tilt: 3.5,
        eyeDx: 15,
        eyeDy: -7,
        handR: const Offset(-16, -58),
        handRRot: -14,
        antennaRot: reduced ? 0 : math.sin(_t * math.pi * 2 / .45) * 8.5,
        flowerRot: reduced ? 18 : (_t * 360 / 7) % 360,
        petalScale: reduced
            ? 1
            : 1 + (math.sin(_t * math.pi * 2 / .95) * .5 + .5) * .06,
      ),
      MiaCharacterState.talking => _Pose(
        handL: Offset(
          0,
          reduced ? 0 : -4.5 + math.sin(_t * math.pi * 2 / 1.15) * 4.5,
        ),
        handR: Offset(
          0,
          reduced ? 0 : -4.5 - math.sin(_t * math.pi * 2 / 1.15) * 4.5,
        ),
        antennaRot: sway,
        flowerRot: reduced ? -3 : math.sin(_t * math.pi * 2 / .6) * 5.5,
        flowerScale: 1.045,
        petalScale: reduced
            ? 1
            : 1.055 + math.sin(_t * math.pi * 2 / .6) * .045,
      ),
      MiaCharacterState.success => _Pose(
        handL: const Offset(-8, -26),
        handLRot: 18,
        handR: const Offset(-4, -74),
        handRRot: reduced ? -30 : -30 + math.sin(_t * math.pi * 2 / .55) * 14,
        antennaRot: reduced ? 0 : math.sin(_t * math.pi * 2 / .55) * 8.5,
        flowerScale: reduced
            ? 1.2
            : 1.2 + math.sin(_t * math.pi * 2 / 1.15) * .06,
        petalScale: 1.2,
        blush: .75,
      ),
      MiaCharacterState.sad => const _Pose(
        tilt: 2,
        dy: 7,
        scaleY: .965,
        eyeDy: 8,
        eyeScaleY: .8,
        handL: Offset(0, 10),
        handR: Offset(0, 10),
        antennaRot: 17,
        flowerRot: 26,
        flowerScale: .88,
        petalScale: .8,
        flowerDy: 5,
        flowerDim: .55,
        blush: .14,
      ),
      MiaCharacterState.sleep => _Pose(
        tilt: -3.5,
        dy: 5,
        handL: const Offset(20, 4),
        handLRot: -8,
        handR: const Offset(-20, 4),
        handRRot: 8,
        antennaRot: 10,
        flowerRot: reduced ? 9 : 9.5 + math.sin(_t * math.pi * 2 / 4.8) * 1.5,
        flowerScale: .85,
        petalScale: .76,
        flowerDim: .3,
      ),
      MiaCharacterState.cover => _coverPose(),
      // Writing (Sumi-e variant, Hamza's choice 2026-12-20): face
      // turned down toward the brush tip and current word, never at
      // the viewer; brush hand raised, sakura swaying with strokes.
      MiaCharacterState.writing => _Pose(
        tilt: -4,
        dy: 2,
        eyeDx: -11,
        eyeDy: 13,
        eyeScale: .96,
        handL: const Offset(6, -10),
        handLRot: 6,
        handR: Offset(
          -34,
          reduced ? -34 : -34 + math.sin(_t * math.pi * 2 / .55) * 7,
        ),
        handRRot: -22,
        antennaRot: sway,
        flowerRot: flowerSway,
        petalScale: petalPulse,
        blush: .5,
      ),
    };
  }

  /// Cover, with the shy peek: every 4.4s (after a 1.4s settle) the
  /// right hand slips down and one eye steals a look downward.
  double get _peek {
    if (reduced || stateAge < 1.4) return 0;
    final p = ((stateAge - 1.4) % 4.4) / 4.4;
    if (p < .60 || p > .91) return 0;
    if (p < .69) return Curves.easeInOut.transform((p - .60) / .09);
    if (p <= .82) return 1;
    return 1 - Curves.easeInOut.transform((p - .82) / .09);
  }

  _Pose _coverPose() {
    final k = _peek;
    return _Pose(
      tilt: -1.5 - 1.5 * k,
      dy: 3 + 2 * k,
      eyeDx: 5 * k,
      eyeDy: 11 * k,
      handL: Offset(56 + 2 * k, -88 - 2 * k),
      handLRot: -11 - 2 * k,
      handR: Offset.lerp(const Offset(-56, -88), const Offset(-26, -40), k)!,
      handRRot: 11 + 13 * k,
      antennaRot: reduced ? 0 : math.sin(_t * math.pi * 2 / 2.6) * 3.5,
      flowerRot: 7 + 10 * k,
      flowerScale: .96 - .03 * k,
      petalScale: .92,
      flowerDy: 2 + 4 * k,
      blush: .85 + .15 * k,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 340;
    canvas.scale(scale);
    final transition = reduced
        ? 1.0
        : Curves.easeOutBack.transform((stateAge / .55).clamp(0, 1));
    var pose = _Pose.lerp(_poseFor(from), _poseFor(state), transition);
    if (_tapped) {
      pose = _Pose.lerp(pose, pose, 1);
    }

    // Ground shadow with crimson warmth (preview ellipses, blurred).
    _blurOval(
      canvas,
      const Rect.fromLTWH(74, 347, 192, 26),
      Colors.black.withValues(alpha: .55),
      5,
    );
    _blurOval(
      canvas,
      const Rect.fromLTWH(100, 349, 140, 18),
      _crimson.withValues(alpha: .18),
      5,
    );

    canvas.save();
    // Success jump / talking bob / breathing, about the feet.
    var jumpDy = 0.0, jumpSy = 1.0;
    if (!reduced && state == MiaCharacterState.success) {
      final p = (_t % 1.15) / 1.15;
      jumpDy = -30 * math.sin(math.min(p / .52, 1) * math.pi);
      if (p > .52 && p < .68) jumpSy = .95 + (p - .52) / .16 * .06;
    } else if (!reduced && state == MiaCharacterState.talking) {
      jumpDy = -2 + math.sin(_t * math.pi * 2 / 1.15) * 2;
    }
    final breathPeriod = state == MiaCharacterState.sleep
        ? 4.8
        : state == MiaCharacterState.sad
        ? 4.6
        : 3.4;
    final breath = reduced
        ? 0.0
        : math.sin(_t * math.pi * 2 / breathPeriod) * .5 + .5;
    canvas.translate(170, 350);
    canvas.rotate(pose.tilt * math.pi / 180);
    canvas.scale(1 + breath * .014, (1 - breath * .014) * pose.scaleY * jumpSy);
    canvas.translate(-170, -350 + pose.dy + jumpDy + breath * 2.5);

    _antennaAndFlower(canvas, pose);
    _body(canvas);
    _face(canvas, pose);
    _hands(canvas, pose);
    if (state == MiaCharacterState.thinking) _thinkDots(canvas);
    if (state == MiaCharacterState.sleep) _zzz(canvas);
    if (state == MiaCharacterState.success) _burst(canvas);
    if (state == MiaCharacterState.success || _tapped) {
      _fallingPetals(canvas);
    }
    canvas.restore();
  }

  void _blurOval(Canvas c, Rect r, Color color, double sigma) {
    c.drawOval(
      r,
      Paint()
        ..color = color
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
    );
  }

  Paint get _bodyPaint => Paint()
    ..shader = const RadialGradient(
      center: Alignment(-.28, -.52),
      radius: .85,
      colors: [Color(0xFF2B2B33), Color(0xFF15151A), Color(0xFF08080B)],
      stops: [0, .45, 1],
    ).createShader(const Rect.fromLTWH(56, 60, 228, 288));

  Paint get _rimPaint => Paint()
    ..style = PaintingStyle.stroke
    ..shader = const LinearGradient(
      colors: [_soft, _crimson, Color(0xFF7F1D2D)],
      stops: [0, .45, 1],
    ).createShader(const Rect.fromLTWH(56, 60, 228, 288));

  void _antennaAndFlower(Canvas canvas, _Pose pose) {
    canvas.save();
    canvas.translate(196, 82);
    canvas.rotate(pose.antennaRot * math.pi / 180);
    canvas.translate(-196, -82);
    final stem = Path()
      ..moveTo(196, 82)
      ..cubicTo(202, 64, 208, 54, 216, 44);
    canvas.drawPath(
      stem,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 11
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF26262E),
    );
    canvas.drawPath(
      stem,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeCap = StrokeCap.round
        ..color = _crimson.withValues(alpha: .8),
    );

    canvas.translate(222, 38 + pose.flowerDy);
    var rot = pose.flowerRot;
    var fScale = pose.flowerScale;
    if (_tapped) {
      final p = Curves.easeOutCubic.transform((tapAge / .95).clamp(0, 1));
      rot += p * 360;
      fScale *= 1 + math.sin(p * math.pi) * .24;
    }
    canvas.rotate(rot * math.pi / 180);
    canvas.scale(fScale);
    final dim = pose.flowerDim;
    for (var i = 0; i < 5; i++) {
      canvas.save();
      canvas.rotate(i * 72 * math.pi / 180);
      canvas.scale(pose.petalScale);
      final petal = Path()
        ..moveTo(0, 0)
        ..cubicTo(-13, -3, -17, -15, -11, -25)
        ..cubicTo(-8, -30, -3, -31, 0, -26)
        ..cubicTo(3, -31, 8, -30, 11, -25)
        ..cubicTo(17, -15, 13, -3, 0, 0)
        ..close();
      canvas.drawPath(
        petal,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              Color.lerp(_crimson, const Color(0xFF6B7280), dim)!,
              Color.lerp(
                const Color(0xFFFDA4AF),
                const Color(0xFF9CA3AF),
                dim,
              )!,
            ],
          ).createShader(const Rect.fromLTWH(-17, -31, 34, 31)),
      );
      canvas.drawPath(
        petal,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = const Color(0xFF9F1239),
      );
      canvas.restore();
    }
    canvas.drawCircle(Offset.zero, 6.5, Paint()..color = _cream);
    for (final d in const [Offset(-3, -2), Offset(3.4, -1), Offset(0, 3.4)]) {
      canvas.drawCircle(d, 1.7, Paint()..color = _crimson);
    }
    canvas.restore();
  }

  void _body(Canvas canvas) {
    final body = Path()
      ..moveTo(170, 60)
      ..cubicTo(242, 60, 284, 122, 284, 206)
      ..cubicTo(284, 274, 269, 320, 247, 338)
      ..cubicTo(233, 349, 215, 348, 206, 336)
      ..cubicTo(197, 324, 195, 307, 170, 307)
      ..cubicTo(145, 307, 143, 324, 134, 336)
      ..cubicTo(125, 348, 107, 349, 93, 338)
      ..cubicTo(71, 320, 56, 274, 56, 206)
      ..cubicTo(56, 122, 98, 60, 170, 60)
      ..close();
    canvas.drawPath(body, _bodyPaint);
    canvas.drawPath(body, _rimPaint..strokeWidth = 3.2);
    // Rim-light highlights from the preview.
    final hi1 = Path()
      ..moveTo(92, 118)
      ..cubicTo(104, 88, 132, 70, 162, 66);
    canvas.drawPath(
      hi1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 7
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFFDA4AF).withValues(alpha: .4)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4),
    );
    final hi2 = Path()
      ..moveTo(262, 150)
      ..cubicTo(272, 186, 274, 228, 266, 266);
    canvas.drawPath(
      hi2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeCap = StrokeCap.round
        ..color = _crimson.withValues(alpha: .45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.4),
    );
    canvas.drawOval(
      const Rect.fromLTWH(118, 266, 104, 52),
      Paint()..color = Colors.white.withValues(alpha: .028),
    );
  }

  void _face(Canvas canvas, _Pose pose) {
    canvas.drawOval(
      const Rect.fromLTWH(80, 87, 180, 158),
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -.32),
          radius: .8,
          colors: [Color(0xFFFFFAF0), _cream, Color(0xFFFFE3C4)],
          stops: [0, .7, 1],
        ).createShader(const Rect.fromLTWH(80, 87, 180, 158)),
    );
    _blurOval(
      canvas,
      const Rect.fromLTWH(104, 216, 132, 32),
      const Color(0xFFF5C99B).withValues(alpha: .35),
      5,
    );
    final blush = _tapped ? .9 : pose.blush;
    for (final cx in [104.0, 236.0]) {
      _blurOval(
        canvas,
        Rect.fromCenter(center: Offset(cx, 204), width: 34, height: 19),
        _soft.withValues(alpha: blush),
        2.4,
      );
    }

    final peek = state == MiaCharacterState.cover ? _peek : 0.0;
    final happy = _tapped || state == MiaCharacterState.success;
    final closed =
        state == MiaCharacterState.sleep ||
        (state == MiaCharacterState.cover && peek < .5);
    final blinkCycle = reduced ? 0.0 : (_t % 4.8) / 4.8;
    final blink = (!reduced && blinkCycle > .92 && blinkCycle < .98)
        ? math.sin((blinkCycle - .92) / .06 * math.pi)
        : 0.0;

    if (state == MiaCharacterState.thinking) {
      _strokePath(
        canvas,
        _quad(114, 136, 132, 128, 150, 136),
        6,
        const Color(0xFF3A2A2E),
      );
      _strokePath(
        canvas,
        _quad(190, 126, 208, 116, 226, 126),
        6,
        const Color(0xFF3A2A2E),
      );
    }
    if (state == MiaCharacterState.sad) {
      _strokePath(
        canvas,
        _line(114, 142, 149, 129),
        6,
        const Color(0xFF3A2A2E),
      );
      _strokePath(
        canvas,
        _line(226, 142, 191, 129),
        6,
        const Color(0xFF3A2A2E),
      );
    }

    canvas.save();
    canvas.translate(pose.eyeDx + gaze.dx, pose.eyeDy + gaze.dy);
    canvas.translate(170, 168);
    canvas.scale(pose.eyeScale, pose.eyeScale * pose.eyeScaleY);
    canvas.translate(-170, -168);
    if (happy) {
      _strokePath(canvas, _quad(112, 174, 132, 150, 152, 174), 9.5, _ink);
      _strokePath(canvas, _quad(188, 174, 208, 150, 228, 174), 9.5, _ink);
    } else if (closed) {
      _strokePath(canvas, _quad(113, 166, 132, 183, 151, 166), 8.5, _ink);
      _strokePath(canvas, _quad(189, 166, 208, 183, 227, 166), 8.5, _ink);
    } else {
      final ry = 24.5 * (1 - blink * .93);
      for (final cx in [132.0, 208.0]) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(cx, 168), width: 35, height: ry * 2),
          Paint()..color = _ink,
        );
        if (blink < .5) {
          canvas.drawCircle(
            Offset(cx + 6.5, 158),
            6.2,
            Paint()..color = Colors.white,
          );
          canvas.drawCircle(
            Offset(cx - 6.5, 179),
            3,
            Paint()..color = Colors.white.withValues(alpha: .75),
          );
        }
      }
    }
    canvas.restore();

    // Mouth, exactly the preview variants.
    const mouthColor = Color(0xFF8A4B3A);
    if (_tapped ||
        state == MiaCharacterState.idle ||
        state == MiaCharacterState.listening) {
      _strokePath(canvas, _quad(155, 211, 170, 225, 185, 211), 6, mouthColor);
    } else if (state == MiaCharacterState.talking ||
        state == MiaCharacterState.success) {
      final open = state == MiaCharacterState.success
          ? 1.12
          : reduced
          ? .8
          : .65 + math.sin(_t * math.pi * 2 / .6).abs() * .4;
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(170, 217),
          width: 24 * open,
          height: 28 * open,
        ),
        Paint()..color = const Color(0xFF7F1D2D),
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: const Offset(170, 224),
          width: 15 * open,
          height: 11 * open,
        ),
        Paint()..color = _soft,
      );
    } else if (state == MiaCharacterState.sad) {
      _strokePath(canvas, _quad(156, 226, 170, 213, 184, 226), 6, mouthColor);
    } else {
      final r = state == MiaCharacterState.sleep ? 4.7 : 7.5 * (1 - peek * .2);
      canvas.drawCircle(
        const Offset(170, 216),
        r,
        Paint()..color = const Color(0xFF7F1D2D),
      );
    }
  }

  Path _quad(
    double x1,
    double y1,
    double cx,
    double cy,
    double x2,
    double y2,
  ) => Path()
    ..moveTo(x1, y1)
    ..quadraticBezierTo(cx, cy, x2, y2);

  Path _line(double x1, double y1, double x2, double y2) => Path()
    ..moveTo(x1, y1)
    ..lineTo(x2, y2);

  void _strokePath(Canvas c, Path p, double w, Color color) {
    c.drawPath(
      p,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..color = color,
    );
  }

  void _hands(Canvas canvas, _Pose pose) {
    _hand(canvas, const Offset(76, 254), 16 + pose.handLRot, pose.handL, true);
    _hand(
      canvas,
      const Offset(264, 254),
      -16 + pose.handRRot,
      pose.handR,
      false,
    );
  }

  void _hand(
    Canvas canvas,
    Offset center,
    double rotDeg,
    Offset shift,
    bool left,
  ) {
    canvas.save();
    canvas.translate(center.dx + shift.dx, center.dy + shift.dy);
    canvas.rotate(rotDeg * math.pi / 180);
    final rect = Rect.fromCenter(center: Offset.zero, width: 60, height: 78);
    canvas.drawOval(rect, _bodyPaint);
    canvas.drawOval(rect, _rimPaint..strokeWidth = 3);
    final s = left ? 1.0 : -1.0;
    _strokePath(
      canvas,
      _quad(-14 * s, -22, -4 * s, -28, 6 * s, -23),
      3.4,
      _soft.withValues(alpha: .5),
    );
    _strokePath(
      canvas,
      _quad(-18 * s, -6, -7 * s, -12, 4 * s, -7),
      3.4,
      _soft.withValues(alpha: .35),
    );
    canvas.restore();
  }

  void _thinkDots(Canvas canvas) {
    final dots = [
      (const Offset(268, 72), 5.5, 0.0),
      (const Offset(292, 52), 7.5, .18),
      (const Offset(318, 30), 10.0, .36),
    ];
    for (final (pos, r, delay) in dots) {
      final a = reduced
          ? .8
          : .3 + .7 * (math.sin((_t - delay) * math.pi * 2 / 1.1) * .5 + .5);
      canvas.drawCircle(
        pos + Offset(0, reduced ? 0 : -3 * a),
        r,
        Paint()..color = _soft.withValues(alpha: a),
      );
    }
  }

  void _zzz(Canvas canvas) {
    final zs = [
      (const Offset(252, 96), 26.0, 0.0),
      (const Offset(276, 72), 34.0, 1.0),
      (const Offset(304, 44), 44.0, 2.0),
    ];
    for (final (pos, size, delay) in zs) {
      final p = reduced ? .5 : ((_t - delay) % 3) / 3;
      final alpha = p < .35 ? p / .35 : 1 - (p - .35) / .65;
      final tp = TextPainter(
        text: TextSpan(
          text: 'Z',
          style: TextStyle(
            fontSize: size,
            fontWeight: FontWeight.w900,
            color: _soft.withValues(alpha: alpha.clamp(0, 1)),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, pos + Offset(0, 6 - p * 20));
    }
  }

  void _burst(Canvas canvas) {
    final p = reduced ? .5 : (_t % 1.15) / 1.15;
    final alpha = p < .25
        ? p / .25
        : p > .7
        ? 1 - (p - .7) / .3
        : 1.0;
    for (final pos in const [
      Offset(64, 92),
      Offset(298, 88),
      Offset(46, 188),
      Offset(312, 194),
      Offset(95, 38),
    ]) {
      _petalAt(canvas, pos, 1, alpha * .9, pos.dx);
    }
  }

  void _fallingPetals(Canvas canvas) {
    final cycle = _tapped ? .95 : 1.15;
    final p = reduced
        ? .5
        : _tapped
        ? (tapAge / cycle).clamp(0, 1)
        : (_t % cycle) / cycle;
    const data = [
      (-52.0, 30.0, -150.0, 0.0),
      (48.0, 26.0, 140.0, .06),
      (-34.0, 58.0, -90.0, .12),
      (36.0, 62.0, 95.0, .18),
      (-64.0, -6.0, -190.0, .09),
      (62.0, -2.0, 180.0, .15),
    ];
    for (final (dx, dy, rot, delay) in data) {
      final local = ((p * cycle - delay) / cycle).clamp(0.0, 1.0);
      if (local <= 0) continue;
      final eased = Curves.easeOut.transform(local);
      final alpha = local < .16 ? local / .16 : 1 - local;
      _petalAt(
        canvas,
        Offset(222 + dx * eased, 38 + dy * eased),
        .55 + eased * .5,
        alpha,
        rot * eased,
      );
    }
  }

  void _petalAt(
    Canvas canvas,
    Offset pos,
    double scale,
    double alpha,
    double rotDeg,
  ) {
    if (alpha <= 0) return;
    canvas.save();
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(rotDeg * math.pi / 180);
    canvas.scale(scale);
    final petal = Path()
      ..moveTo(0, 0)
      ..cubicTo(-6, -2, -8, -8, -5, -13)
      ..cubicTo(-3, -15, 0, -15, 0, -12)
      ..cubicTo(0, -15, 3, -15, 5, -13)
      ..cubicTo(8, -8, 6, -2, 0, 0)
      ..close();
    canvas.drawPath(
      petal,
      Paint()..color = const Color(0xFFFDA4AF).withValues(alpha: alpha),
    );
    canvas.drawPath(
      petal,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = _crimson.withValues(alpha: alpha),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_MiaPainter old) => true;
}
