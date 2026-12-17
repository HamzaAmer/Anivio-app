// The cold-start opening: the approved anivio-app-opening-preview,
// implemented exactly, nothing invented.
//
// Sakura petals in three depth planes spiral in on curved paths while
// the raw logo eclipses open from the red sun at its heart (54%/38%,
// soft feathered radial mask, blur sharpening, scale settling), twin
// rings pulse out, one light sweep crosses the logo's own alpha shape,
// the welcome lands letter by letter with no buttons, then the splash
// pushes through (scale 1.055, fade) while home settles in underneath
// and the capsule and Mia rise last. Geometry and timings are the
// preview's own (392-wide phone, GSAP timeline in seconds); the
// deterministic rnd() choreography is reused so every cold start
// flies the same petals. It always plays in full, then enters home
// by itself — no tap-to-skip (user 2026-12-15). Reduced
// motion: the final logo and welcome static, a plain fade, then home.
//
// The child (the shell) is built underneath from the first frame, so
// data and session loading are unaffected; it only becomes visible
// and interactive when the opening hands over at 2.99s.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../design/anivio_design_system.dart';
import '../design/anivio_logo.dart';

/// How home is handed over when the opening finishes.
enum LaunchEnterStyle {
  /// The preview's entrance: home settles from a breath of scale,
  /// capsule and Mia rise last.
  stagger,

  /// Reduced motion: plain fades only, no movement, no delays.
  plain,

  /// No splash at all (first run): home is simply there.
  instant,
}

/// The preview's one ease for screen transitions:
/// cubic-bezier(.22,.8,.28,1).
const Cubic _ease = Cubic(0.22, 0.8, 0.28, 1);

// GSAP eases, as the preview's timeline names them. Power1 is
// quadratic, Power2 cubic, Power3 quartic.
double _power2Out(double t) => 1 - math.pow(1 - t, 3).toDouble();
double _power3Out(double t) => 1 - math.pow(1 - t, 4).toDouble();
double _power2InOut(double t) =>
    t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3).toDouble() / 2;
double _sineIn(double t) => 1 - math.cos(t * math.pi / 2);
double _sineOut(double t) => math.sin(t * math.pi / 2);
double _sineInOut(double t) => -(math.cos(math.pi * t) - 1) / 2;
double _expoOut(double t) => t >= 1 ? 1 : 1 - math.pow(2, -10 * t).toDouble();
double _backOut(double t, double s) {
  final u = t - 1;
  return 1 + (s + 1) * u * u * u + s * u * u;
}

double _clamp01(double v) => v.clamp(0.0, 1.0);
double _lerp(double a, double b, double t) => a + (b - a) * t;

/// Eased progress of the segment starting at [start] seconds, lasting
/// [duration] seconds, at timeline time [t] seconds.
double _seg(
  double t,
  double start,
  double duration,
  double Function(double) ease,
) => ease(_clamp01((t - start) / duration));

/// The preview's deterministic pseudo-random, so every replay
/// choreographs identically: frac(sin(i*127.1 + k*311.7) * 43758.5453).
double _rnd(int i, int k) {
  final x = math.sin(i * 127.1 + k * 311.7) * 43758.5453;
  return x - x.floorToDouble();
}

class LaunchSplash extends StatefulWidget {
  const LaunchSplash({super.key, this.onDone, this.onEnterHome});

  /// Called once the splash has left and can leave the tree.
  final VoidCallback? onDone;

  /// Called when home should enter (2.99s, the reduced-motion fade,
  /// or a tap), with how it should enter.
  final void Function(LaunchEnterStyle style)? onEnterHome;

  @override
  State<LaunchSplash> createState() => _LaunchSplashState();
}

class _LaunchSplashState extends State<LaunchSplash>
    with TickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: AnivioOpening.totalMs),
  );
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: AnivioOpening.reducedFadeMs),
  );
  final List<Timer> _timers = [];
  ui.Image? _logo;
  bool _started = false;
  bool _reduced = false;
  bool _entered = false;
  bool _finished = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    // The raw logo, decoded once so the reveal mask and the shine can
    // be painted against its real alpha — at display size, not the
    // source's 2048px: the mark shows at 218 logical px, and sampling
    // the full image through the blur, mask and shine layers every
    // frame hitched right as the petals gathered and the shine and
    // welcome blurs started (~1.3s, device 2026-12-15). Same pixels
    // on screen, a fraction of the per-frame cost.
    final mq = MediaQuery.of(context);
    final s = (mq.size.width / AnivioOpening.referenceWidth).clamp(0.75, 1.25);
    final targetWidth = (AnivioOpening.logoWidth * s * mq.devicePixelRatio)
        .ceil();
    ui
        .instantiateImageCodec(anivioLogoBytes, targetWidth: targetWidth)
        .then((codec) async {
          final frame = await codec.getNextFrame();
          if (!mounted) {
            frame.image.dispose();
            return;
          }
          setState(() => _logo = frame.image);
        })
        .catchError((Object _) {});
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) {
      // Final logo static, then a plain fade into home.
      _timers.add(
        Timer(const Duration(milliseconds: AnivioOpening.reducedHoldMs), () {
          if (!mounted || _finished) return;
          _enter(LaunchEnterStyle.plain);
          _fade.forward().whenComplete(_finish);
        }),
      );
    } else {
      _timers.add(
        Timer(const Duration(milliseconds: AnivioOpening.homeEnterMs), () {
          if (mounted && !_finished) _enter(LaunchEnterStyle.stagger);
        }),
      );
      _c.forward().whenComplete(_finish);
    }
  }

  void _enter(LaunchEnterStyle style) {
    if (_entered) return;
    _entered = true;
    widget.onEnterHome?.call(style);
  }

  void _finish() {
    if (_finished || !mounted) return;
    _finished = true;
    widget.onDone?.call();
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    _c.dispose();
    _fade.dispose();
    _logo?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // The splash overlays the shell, so it sits outside the shell's
    // Material: without its own Material/DefaultTextStyle ancestor the
    // welcome texts inherit MaterialApp's debug style (yellow double
    // underline) on device. Transparency keeps the approved look exact.
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(
        style: const TextStyle(decoration: TextDecoration.none),
        child: AnimatedBuilder(
          animation: Listenable.merge([_c, _fade]),
          builder: (context, _) {
            final frame = _reduced
                ? _Frame.reduced()
                : _Frame.at(_c.value * AnivioOpening.totalMs / 1000);
            final opacity = _reduced ? 1 - _fade.value : frame.exitOpacity;
            final scale = _reduced ? 1.0 : frame.exitScale;
            // Until the exit, opacity is 1 and scale is 1: wrapping
            // the whole screen in Opacity/Transform anyway would
            // composite a full-screen layer every frame for nothing.
            final content = ColoredBox(
              color: AnivioColors.background,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = constraints.biggest;
                  final s = (size.width / AnivioOpening.referenceWidth).clamp(
                    0.75,
                    1.25,
                  );
                  // Each plane repaint-isolated: the welcome's
                  // text and blurs never repaint for the
                  // painters, the static vignette paints once.
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: CustomPaint(
                          painter: _OpeningBackPainter(frame, _logo, s),
                        ),
                      ),
                      _Welcome(frame: frame, scale: s),
                      IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(
                            painter: _OpeningFrontPainter(frame, s),
                          ),
                        ),
                      ),
                      const IgnorePointer(
                        child: RepaintBoundary(
                          child: CustomPaint(painter: _VignettePainter()),
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
            if (opacity >= 1 && scale == 1) return content;
            return Opacity(
              opacity: _clamp01(opacity),
              child: Transform.scale(scale: scale, child: content),
            );
          },
        ),
      ),
    );
  }
}

/// Every animated value of the preview timeline at one instant, in
/// reference pixels (392-wide phone) and seconds.
class _Frame {
  _Frame.at(double t) : reduced = false, t = t {
    glowOpacity = _seg(t, 0.1, 1.2, _power2Out);
    glowScale = _lerp(0.94, 1, glowOpacity);

    // The orb breathes: in, swell, settle.
    if (t < 1.15) {
      final u = _seg(t, 0, 1.15, _power2Out);
      orbScale = _lerp(0.5, 1.05, u);
      orbOpacity = _lerp(0, 0.95, u);
    } else if (t < 1.77) {
      final u = _seg(t, 1.15, 0.62, _sineInOut);
      orbScale = _lerp(1.05, 1.13, u);
      orbOpacity = _lerp(0.95, 0.78, u);
    } else {
      final u = _seg(t, 1.77, 0.55, _sineInOut);
      orbScale = _lerp(1.13, 1.0, u);
      orbOpacity = _lerp(0.78, 0.88, u);
    }
    // Parallax: the logo rises at 1.3s, the orb lags behind it.
    final rise = _seg(t, 1.3, 0.8, _power3Out);
    wrapY = _lerp(0, -34, rise);
    orbY = _lerp(0, 18, rise);

    if (t < 1.3) {
      final u = _seg(t, 0.66, 0.8, _power2Out);
      shadowOpacity = _lerp(0, 0.85, u);
      shadowScaleX = _lerp(0.6, 1, u);
    } else {
      shadowOpacity = _lerp(0.85, 0.5, rise);
      shadowScaleX = _lerp(1, 0.8, rise);
    }

    // The eclipse reveal from the heart.
    final revealU = _seg(t, 0.52, 0.92, _power3Out);
    reveal = _lerp(AnivioOpening.revealFrom, AnivioOpening.revealTo, revealU);
    logoScale = _lerp(1.065, 1, revealU);
    logoY = _lerp(12, 0, revealU);
    logoBlur = _lerp(16, 0, revealU);
    logoBrightness = _lerp(0.55, 1, revealU);
    logoSaturate = _lerp(1.3, 1, revealU);

    // The sun at the heart ignites, then expands away.
    if (t < 0.58) {
      final u = _seg(t, 0.42, 0.22, _power2Out);
      heartOpacity = u;
      heartScale = _lerp(0.3, 1.15, u);
    } else {
      final u = _seg(t, 0.58, 0.72, _power3Out);
      heartOpacity = 1 - u;
      heartScale = _lerp(1.15, 7.5, u);
    }

    ring1Opacity = t < 1.18 ? 0 : 0.5 * (1 - _seg(t, 1.18, 0.85, _power2Out));
    ring1Scale = _lerp(0.58, 1.52, _seg(t, 1.18, 0.85, _power2Out));
    ring2Opacity = t < 1.34 ? 0 : 0.42 * (1 - _seg(t, 1.34, 0.85, _power2Out));
    ring2Scale = _lerp(0.58, 1.34, _seg(t, 1.34, 0.85, _power2Out));

    shinePosition = _lerp(1.3, -1.3, _seg(t, 1.28, 0.7, _power2InOut));
    shineOpacity = t < 1.28 ? 0 : 1 - _seg(t, 1.94, 0.2, _expoOut);

    greetU = _seg(t, 1.38, 0.55, _power3Out);
    titleU = _seg(t, 1.44, 0.72, _power3Out);
    letterU = [
      for (var i = 0; i < 6; i++)
        _seg(t, 1.44 + i * 0.05, 0.55, (x) => _backOut(x, 2.2)),
    ];
    subU = _seg(t, 1.62, 0.6, _power3Out);

    // Hold: every approved motion finishes on its preview timing,
    // then the finished logo and welcome rest 750ms longer before
    // the exit (user 2026-12-15) so the craft visibly lands.
    final exit = _seg(
      t,
      AnivioOpening.exitStartMs / 1000,
      AnivioOpening.exitMs / 1000,
      _power2InOut,
    );
    exitOpacity = 1 - exit;
    exitScale = _lerp(1, 1.055, exit);
  }

  /// Reduced motion: the preview's showFinalLogo — final logo static,
  /// orb and glow lit, welcome in place, no petals.
  _Frame.reduced() : reduced = true, t = 0 {
    glowOpacity = 1;
    glowScale = 1;
    orbScale = 1;
    orbOpacity = 0.85;
    orbY = 0;
    wrapY = 0;
    shadowOpacity = 0.8;
    shadowScaleX = 1;
    reveal = 120;
    logoScale = 1;
    logoY = 0;
    logoBlur = 0;
    logoBrightness = 1;
    logoSaturate = 1;
    heartOpacity = 0;
    heartScale = 1;
    ring1Opacity = 0;
    ring1Scale = 1;
    ring2Opacity = 0;
    ring2Scale = 1;
    shinePosition = 1.3;
    shineOpacity = 0;
    greetU = 1;
    titleU = 1;
    letterU = const [1, 1, 1, 1, 1, 1];
    subU = 1;
    exitOpacity = 1;
    exitScale = 1;
  }

  final bool reduced;
  final double t;
  late final double glowOpacity, glowScale;
  late final double orbScale, orbOpacity, orbY, wrapY;
  late final double shadowOpacity, shadowScaleX;
  late final double reveal, logoScale, logoY, logoBlur;
  late final double logoBrightness, logoSaturate;
  late final double heartOpacity, heartScale;
  late final double ring1Opacity, ring1Scale, ring2Opacity, ring2Scale;
  late final double shinePosition, shineOpacity;
  late final double greetU, titleU, subU;
  late final List<double> letterU;
  late final double exitOpacity, exitScale;
}

/// Logo geometry at a given screen size: 218 wide at the 392 reference,
/// top at 20.5% of the height, raw aspect, never distorted.
class _Geom {
  _Geom(this.size, this.s, double wrapY) {
    logoW = AnivioOpening.logoWidth * s;
    logoH = logoW * AnivioOpening.logoAspect;
    logoRect = Rect.fromLTWH(
      (size.width - logoW) / 2,
      size.height * AnivioOpening.logoTopFraction + wrapY * s,
      logoW,
      logoH,
    );
  }

  final Size size;
  final double s;
  late final double logoW, logoH;
  late final Rect logoRect;

  Offset get heart => Offset(
    logoRect.left + AnivioOpening.heartX * logoW,
    logoRect.top + AnivioOpening.heartY * logoH,
  );

  /// Petals and motes fly around 50% / 35% of the screen.
  Offset get petalOrigin => Offset(size.width / 2, size.height * 0.35);
}

/// An elliptical radial gradient, as a CSS radial-gradient with
/// separate horizontal and vertical radii.
void _radialEllipse(
  Canvas canvas,
  Offset center,
  double radiusX,
  double radiusY,
  List<Color> colors,
  List<double> stops,
) {
  canvas.save();
  canvas.translate(center.dx, center.dy);
  canvas.scale(1, radiusY / radiusX);
  canvas.drawCircle(
    Offset.zero,
    radiusX,
    Paint()..shader = ui.Gradient.radial(Offset.zero, radiusX, colors, stops),
  );
  canvas.restore();
}

Color _alpha(Color c, double a) => c.withValues(alpha: _clamp01(a));

/// Back plane: crimson glow, far petals and motes behind the mark,
/// orb, shadow, the masked logo, its shine, the heart, the rings.
class _OpeningBackPainter extends CustomPainter {
  _OpeningBackPainter(this.frame, this.logo, this.s);

  final _Frame frame;
  final ui.Image? logo;
  final double s;

  @override
  void paint(Canvas canvas, Size size) {
    final g = _Geom(size, s, frame.wrapY);
    _glow(canvas, size);
    if (!frame.reduced) {
      _drawPetals(canvas, g, _backPetals, frame.t, s);
      _motes(canvas, g);
    }
    _orbAndShadow(canvas, g);
    _logo(canvas, g);
    _heartAndRings(canvas, g);
  }

  void _glow(Canvas canvas, Size size) {
    if (frame.glowOpacity <= 0) return;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(frame.glowScale);
    canvas.translate(-size.width / 2, -size.height / 2);
    _radialEllipse(
      canvas,
      Offset(size.width / 2, size.height * 0.34),
      350 * s,
      310 * s,
      [
        _alpha(AnivioColors.accent, 0.30 * frame.glowOpacity),
        _alpha(AnivioColors.accent, 0),
      ],
      const [0, 0.68],
    );
    _radialEllipse(
      canvas,
      Offset(size.width / 2, size.height * 1.14),
      500 * s,
      370 * s,
      [
        _alpha(AnivioColors.accent, 0.15 * frame.glowOpacity),
        _alpha(AnivioColors.accent, 0),
      ],
      const [0, 0.68],
    );
    canvas.restore();
  }

  void _orbAndShadow(Canvas canvas, _Geom g) {
    // Shadow under the mark: left/right 12%, bottom -30, height 34.
    final shadowRect = Rect.fromLTWH(
      g.logoRect.left + 0.12 * g.logoW,
      g.logoRect.bottom - 4 * s,
      0.76 * g.logoW,
      34 * s,
    );
    canvas.save();
    canvas.translate(shadowRect.center.dx, shadowRect.center.dy);
    canvas.scale(frame.shadowScaleX, 1);
    canvas.translate(-shadowRect.center.dx, -shadowRect.center.dy);
    _radialEllipse(
      canvas,
      shadowRect.center,
      shadowRect.width / 2,
      shadowRect.height / 2,
      [
        _alpha(AnivioColors.accent, 0.34 * frame.shadowOpacity),
        _alpha(Colors.black, 0.55 * frame.shadowOpacity),
        _alpha(Colors.black, 0),
      ],
      const [0, 0.55, 0.72],
    );
    canvas.restore();

    // Orb: inset -58 around the logo, breathing, parallax-lagged.
    final orbRect = g.logoRect
        .inflate(AnivioOpening.orbInset * s)
        .translate(0, frame.orbY * s);
    canvas.save();
    canvas.translate(orbRect.center.dx, orbRect.center.dy);
    canvas.scale(frame.orbScale);
    canvas.translate(-orbRect.center.dx, -orbRect.center.dy);
    _radialEllipse(
      canvas,
      orbRect.center,
      orbRect.width / 2,
      orbRect.height / 2,
      [
        _alpha(AnivioColors.accent, 0.40 * frame.orbOpacity),
        _alpha(AnivioColors.accent, 0.15 * frame.orbOpacity),
        _alpha(AnivioColors.accent, 0),
      ],
      const [0, 0.46, 0.70],
    );
    canvas.restore();
  }

  void _logo(Canvas canvas, _Geom g) {
    final image = logo;
    if (image == null) return;
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );

    // The mark itself: scale settling, blur sharpening, brightness and
    // saturation easing home, eclipsed open by the soft radial mask.
    canvas.save();
    final center = g.logoRect.center + Offset(0, frame.logoY * s);
    canvas.translate(center.dx, center.dy);
    canvas.scale(frame.logoScale);
    canvas.translate(-g.logoRect.center.dx, -g.logoRect.center.dy);
    canvas.saveLayer(g.logoRect.inflate(24 * s), Paint());
    final paint = Paint()
      ..filterQuality = FilterQuality.high
      ..colorFilter = ColorFilter.matrix(
        _brightnessSaturate(frame.logoBrightness, frame.logoSaturate),
      );
    if (frame.logoBlur > 0.05) {
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: frame.logoBlur * s / 2,
        sigmaY: frame.logoBlur * s / 2,
        tileMode: TileMode.decal,
      );
    }
    canvas.drawImageRect(image, src, g.logoRect, paint);
    _revealMask(canvas, g);
    canvas.restore();
    canvas.restore();

    // One light sweep, masked to the logo's own alpha shape.
    if (frame.shineOpacity > 0) {
      canvas.saveLayer(
        g.logoRect,
        Paint()..color = _alpha(Colors.black, frame.shineOpacity),
      );
      canvas.drawRect(g.logoRect, Paint()..shader = _shineShader(g));
      canvas.drawImageRect(
        image,
        src,
        g.logoRect,
        Paint()
          ..blendMode = BlendMode.dstIn
          ..filterQuality = FilterQuality.high,
      );
      canvas.restore();
    }
  }

  /// CSS mask: radial-gradient(circle at 54% 38%, #000 reveal%,
  /// transparent reveal+24%). Circle percentages resolve against
  /// sqrt(w² + h²) / sqrt(2).
  void _revealMask(Canvas canvas, _Geom g) {
    final ref = math.sqrt(g.logoW * g.logoW + g.logoH * g.logoH) / math.sqrt2;
    final outer = (frame.reveal + AnivioOpening.revealSoftEdge) / 100 * ref;
    if (outer <= 0) {
      canvas.drawRect(
        g.logoRect.inflate(24 * s),
        Paint()..blendMode = BlendMode.dstOut,
      );
      return;
    }
    final innerFraction =
        (frame.reveal.clamp(0, double.infinity) /
                (frame.reveal + AnivioOpening.revealSoftEdge))
            .clamp(0.0, 1.0);
    final centerAlpha = frame.reveal >= 0
        ? 1.0
        : (frame.reveal + AnivioOpening.revealSoftEdge) /
              AnivioOpening.revealSoftEdge;
    canvas.drawRect(
      g.logoRect.inflate(24 * s),
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = ui.Gradient.radial(
          g.heart,
          outer,
          [
            _alpha(Colors.black, centerAlpha),
            _alpha(Colors.black, centerAlpha),
            _alpha(Colors.black, 0),
          ],
          [0, innerFraction, 1],
        ),
    );
  }

  /// CSS: linear-gradient(115deg, transparent 36%, white .46 50%,
  /// transparent 64%), background-size 260% 100%, position sweeping
  /// 130% -> -130%.
  ui.Shader _shineShader(_Geom g) {
    final w = g.logoW, h = g.logoH;
    final bgW = 2.6 * w;
    final offsetX = (w - bgW) * frame.shinePosition;
    final angle = 115 * math.pi / 180;
    final dir = Offset(math.sin(angle), -math.cos(angle));
    final center = Offset(
      g.logoRect.left + offsetX + bgW / 2,
      g.logoRect.center.dy,
    );
    final half = (bgW * dir.dx.abs() + h * dir.dy.abs()) / 2;
    return ui.Gradient.linear(
      center - dir * half,
      center + dir * half,
      [
        _alpha(Colors.white, 0),
        _alpha(Colors.white, 0.46),
        _alpha(Colors.white, 0),
      ],
      const [0.36, 0.5, 0.64],
    );
  }

  void _heartAndRings(Canvas canvas, _Geom g) {
    if (frame.heartOpacity > 0) {
      final r = 13 * s * frame.heartScale;
      canvas.drawCircle(
        g.heart,
        r,
        Paint()
          ..shader = ui.Gradient.radial(
            g.heart,
            r,
            [
              _alpha(AnivioOpening.heartCore, frame.heartOpacity),
              _alpha(AnivioColors.accentSoft, 0.9 * frame.heartOpacity),
              _alpha(AnivioColors.accent, 0.35 * frame.heartOpacity),
              _alpha(AnivioColors.accent, 0),
            ],
            const [0, 0.34, 0.62, 0.74],
          ),
      );
    }
    final ringCenter = Offset(
      g.logoRect.left + 0.5 * g.logoW,
      g.logoRect.top + 0.46 * g.logoH,
    );
    void ring(double opacity, double scale, double borderAlpha) {
      if (opacity <= 0) return;
      canvas.drawCircle(
        ringCenter,
        AnivioOpening.ringSize / 2 * s * scale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 * s
          ..color = _alpha(AnivioColors.accentSoft, borderAlpha * opacity),
      );
    }

    ring(frame.ring1Opacity, frame.ring1Scale, 0.55);
    ring(frame.ring2Opacity, frame.ring2Scale, 0.28);
  }

  void _motes(Canvas canvas, _Geom g) {
    for (var i = 0; i < _motesSpec.length; i++) {
      final m = _motesSpec[i];
      final u = _seg(frame.t, i * 0.03, 1.7, _sineOut);
      final fade = 1 - _seg(frame.t, 1.62 + i * 0.02, 0.55, _sineIn);
      final opacity = 0.65 * u * fade;
      if (opacity <= 0) continue;
      final pos =
          g.petalOrigin +
          Offset(_lerp(m.sx, m.ex, u), _lerp(m.sy, m.ey, u)) * s;
      final r = m.size * s / 2 * _lerp(0.5, 1, u);
      canvas.drawCircle(
        pos,
        r,
        Paint()
          ..shader = ui.Gradient.radial(
            pos,
            r,
            [
              _alpha(AnivioOpening.heartCore, 0.95 * opacity),
              _alpha(AnivioColors.accentSoft, 0),
            ],
            const [0, 0.7],
          ),
      );
    }
  }

  @override
  bool shouldRepaint(_OpeningBackPainter old) =>
      old.frame.t != frame.t ||
      old.frame.reduced != frame.reduced ||
      old.logo != logo ||
      old.s != s;
}

/// Front plane: near petals crossing in front of the mark.
class _OpeningFrontPainter extends CustomPainter {
  _OpeningFrontPainter(this.frame, this.s);

  final _Frame frame;
  final double s;

  @override
  void paint(Canvas canvas, Size size) {
    if (frame.reduced) return;
    _drawPetals(canvas, _Geom(size, s, frame.wrapY), _frontPetals, frame.t, s);
  }

  @override
  bool shouldRepaint(_OpeningFrontPainter old) =>
      old.frame.t != frame.t || old.s != s;
}

/// radial-gradient(120% 88% at 50% 42%, transparent 52%, black .72).
class _VignettePainter extends CustomPainter {
  const _VignettePainter();

  @override
  void paint(Canvas canvas, Size size) {
    _radialEllipse(
      canvas,
      Offset(size.width / 2, size.height * 0.42),
      size.width * 1.2,
      size.height * 0.88,
      [_alpha(Colors.black, 0), _alpha(Colors.black, 0.72)],
      const [0.52, 1],
    );
  }

  @override
  bool shouldRepaint(_VignettePainter old) => false;
}

void _drawPetals(
  Canvas canvas,
  _Geom g,
  List<_Petal> petals,
  double t,
  double s,
) {
  for (final p in petals) {
    final state = p.at(t);
    if (state == null) continue;
    canvas.save();
    final pos = g.petalOrigin + state.pos * s;
    canvas.translate(pos.dx, pos.dy);
    canvas.rotate(state.rotation);
    // rotationY flip: the petal foreshortens and mirrors as it turns.
    canvas.scale(state.scale * math.cos(state.rotationY), state.scale);
    final size = p.size * s;
    canvas.scale(size / 100);
    final paint = Paint()
      // Cached: the gradient is constant in petal-local coordinates,
      // so recreating 40 shaders a frame was pure allocation churn.
      ..shader = p.pale ? _petalShaderPale : _petalShaderDeep
      ..colorFilter = ColorFilter.matrix([
        p.brightness, 0, 0, 0, 0, //
        0, p.brightness, 0, 0, 0, //
        0, 0, p.brightness, 0, 0, //
        0, 0, 0, state.opacity, 0, //
      ]);
    if (p.blurSigma > 0) {
      paint.maskFilter = ui.MaskFilter.blur(
        ui.BlurStyle.normal,
        p.blurSigma * s / size * 100,
      );
    }
    canvas.drawPath(_petalPath, paint);
    canvas.restore();
  }
}

final ui.Shader _petalShaderPale = ui.Gradient.linear(
  const Offset(-50, 50),
  const Offset(50, -50),
  const [AnivioOpening.petalPaleFrom, AnivioOpening.petalPaleTo],
  const [0, 1],
);
final ui.Shader _petalShaderDeep = ui.Gradient.linear(
  const Offset(-50, 50),
  const Offset(50, -50),
  const [
    AnivioOpening.petalDeep,
    AnivioColors.accentSoft,
    AnivioOpening.petalPale,
  ],
  const [0, 0.55, 1],
);

/// The sakura petal of the preview's SVG, centred on the origin:
/// M50 98 C30 78 16 58 18 36 C20 18 32 6 44 2 L50 15 L56 2
/// C68 6 80 18 82 36 C84 58 70 78 50 98 Z (in a 100 box).
final Path _petalPath = Path()
  ..moveTo(0, 48)
  ..cubicTo(-20, 28, -34, 8, -32, -14)
  ..cubicTo(-30, -32, -18, -44, -6, -48)
  ..lineTo(0, -35)
  ..lineTo(6, -48)
  ..cubicTo(18, -44, 30, -32, 32, -14)
  ..cubicTo(34, 8, 20, 28, 0, 48)
  ..close();

/// One petal's flight, precomputed from the preview's formulas.
class _Petal {
  _Petal({
    required this.size,
    required this.pale,
    required this.blurSigma,
    required this.brightness,
    required this.start,
    required this.control,
    required this.end,
    required this.out,
    required this.rotation0,
    required this.rotationDelta,
    required this.rotationDelta2,
    required this.rotationY0,
    required this.rotationYDelta,
    required this.scale0,
    required this.opacity,
    required this.delay,
    required this.duration,
    required this.scatterStart,
  });

  final double size;
  final bool pale;
  final double blurSigma;
  final double brightness;
  final Offset start, control, end, out;
  final double rotation0, rotationDelta, rotationDelta2;
  final double rotationY0, rotationYDelta;
  final double scale0, opacity, delay, duration, scatterStart;

  ({
    Offset pos,
    double rotation,
    double rotationY,
    double scale,
    double opacity,
  })?
  at(double t) {
    if (t < delay) return null;
    final u = _seg(t, delay, duration, _power3Out);
    // Quadratic Bézier through the preview's curved-path midpoint.
    final a = Offset.lerp(start, control, u)!;
    final b = Offset.lerp(control, end, u)!;
    var pos = Offset.lerp(a, b, u)!;
    var rotation = rotation0 + rotationDelta * u;
    var rotationY = rotationY0 + rotationYDelta * u;
    var scale = _lerp(scale0, 1, u);
    var opacity = this.opacity * u;
    // Release: outward drift, gravity pulls down, fade.
    final v = _seg(t, scatterStart, 1.02, _power2Out);
    if (v > 0) {
      pos = Offset.lerp(end, out, v)!;
      rotation = rotation0 + rotationDelta + rotationDelta2 * v;
      rotationY = rotationY0 + rotationYDelta * (1 + 0.7 * v);
      scale = _lerp(1, 0.85, v);
      opacity = this.opacity * (1 - v);
    }
    if (opacity <= 0) return null;
    return (
      pos: pos,
      rotation: rotation,
      rotationY: rotationY,
      scale: scale,
      opacity: opacity,
    );
  }
}

List<_Petal> _buildLayer({
  required int count,
  required int seed,
  required double minSize,
  required double maxSize,
  required int nearEvery,
  required double dist,
  required double distVar,
  required double ring,
  required double ringVar,
  required double opacity,
  required double delay,
  required double stagger,
  required double duration,
  required double scatter,
  required double out,
  required double outVar,
  required double blurSigma,
  required double brightness,
}) {
  const deg = math.pi / 180;
  return [
    for (var i = 0; i < count; i++)
      () {
        final near = nearEvery != 0 && i % nearEvery == 0;
        final size =
            (minSize + _rnd(seed + i, 1) * (maxSize - minSize))
                .roundToDouble() +
            (near ? 7 : 0);
        final ang = _rnd(seed + i, 2) * math.pi * 2;
        final d = dist + _rnd(seed + i, 3) * distVar;
        final start = Offset(math.cos(ang) * d, math.sin(ang) * d * 1.28);
        final ringAng = ang + 2.5 + _rnd(seed + i, 4) * 1.1;
        final ringR = ring + _rnd(seed + i, 5) * ringVar;
        final end = Offset(
          math.cos(ringAng) * ringR,
          math.sin(ringAng) * ringR * 0.84,
        );
        final mid = Offset(
          (start.dx + end.dx) / 2 + -start.dy * 0.38,
          (start.dy + end.dy) / 2 + start.dx * 0.38,
        );
        // Bézier control so the curve passes through the midpoint.
        final control = mid * 2 - (start + end) / 2;
        final flip =
            (_rnd(seed + i, 6) > 0.5 ? 1 : -1) *
            (170 + _rnd(seed + i, 7) * 190);
        final outAng = ringAng + (_rnd(seed + i, 12) - 0.5) * 1.15;
        final outDist = out + _rnd(seed + i, 13) * outVar;
        return _Petal(
          size: size,
          pale: _rnd(seed + i, 21) > 0.72,
          blurSigma: near ? 1.3 / 2 : blurSigma,
          brightness: brightness,
          start: start,
          control: control,
          end: end,
          out: Offset(
            math.cos(outAng) * outDist,
            math.sin(outAng) * outDist * 0.78 + 96 + _rnd(seed + i, 14) * 140,
          ),
          rotation0: (_rnd(seed + i, 8) * 280 - 140) * deg,
          rotationDelta: (190 + _rnd(seed + i, 11) * 230) * deg,
          rotationDelta2: (150 + _rnd(seed + i, 15) * 280) * deg,
          rotationY0: (_rnd(seed + i, 9) * 150 - 75) * deg,
          rotationYDelta: flip * deg,
          scale0: 0.75 + _rnd(seed + i, 10) * 0.5,
          opacity: opacity,
          delay: delay + i * stagger,
          duration: duration,
          scatterStart: scatter + i * stagger * 0.9,
        );
      }(),
  ];
}

/// Far plane: 26 small dim soft petals behind the mark.
final List<_Petal> _backPetals = _buildLayer(
  count: AnivioOpening.backPetals,
  seed: 0,
  minSize: 6,
  maxSize: 13,
  nearEvery: 0,
  dist: 215,
  distVar: 185,
  ring: 58,
  ringVar: 72,
  opacity: 0.62,
  delay: 0,
  stagger: 0.011,
  duration: 1.02,
  scatter: 1.24,
  out: 155,
  outVar: 165,
  blurSigma: 0.7 / 2,
  brightness: 0.82,
);

/// Near plane: 14 larger petals crossing the foreground, every fourth
/// nearer still (+7, blurred).
final List<_Petal> _frontPetals = _buildLayer(
  count: AnivioOpening.frontPetals,
  seed: 100,
  minSize: 12,
  maxSize: 21,
  nearEvery: 4,
  dist: 235,
  distVar: 170,
  ring: 38,
  ringVar: 66,
  opacity: 0.96,
  delay: 0.07,
  stagger: 0.021,
  duration: 0.96,
  scatter: 1.3,
  out: 175,
  outVar: 175,
  blurSigma: 0,
  brightness: 1,
);

class _Mote {
  const _Mote(this.sx, this.sy, this.ex, this.ey, this.size);
  final double sx, sy, ex, ey, size;
}

/// 18 dust motes drifting upward through the glow.
final List<_Mote> _motesSpec = [
  for (var i = 0; i < AnivioOpening.motes; i++)
    () {
      final ang = _rnd(300 + i, 2) * math.pi * 2;
      final dist = 36 + _rnd(300 + i, 3) * 150;
      final sx = math.cos(ang) * dist;
      final sy = math.sin(ang) * dist * 0.9;
      return _Mote(
        sx,
        sy,
        sx + (_rnd(300 + i, 4) - 0.5) * 56,
        sy - 34 - _rnd(300 + i, 5) * 52,
        3 + (_rnd(300 + i, 1) * 5).roundToDouble(),
      );
    }(),
];

/// Brightness × saturation colour matrix, as the CSS filter pair.
List<double> _brightnessSaturate(double brightness, double saturate) {
  final s = saturate;
  const r = 0.2126, g = 0.7152, b = 0.0722;
  final m = <double>[
    r + (1 - r) * s, g - g * s, b - b * s, //
    r - r * s, g + (1 - g) * s, b - b * s, //
    r - r * s, g - g * s, b + (1 - b) * s, //
  ];
  return [
    m[0] * brightness, m[1] * brightness, m[2] * brightness, 0, 0, //
    m[3] * brightness, m[4] * brightness, m[5] * brightness, 0, 0, //
    m[6] * brightness, m[7] * brightness, m[8] * brightness, 0, 0, //
    0, 0, 0, 1, 0, //
  ];
}

/// The welcome: greet, the brand letters landing one by one as their
/// tracking contracts, and the sub line. No buttons.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.frame, required this.scale});

  final _Frame frame;
  final double scale;

  Widget _rise(double u, double fromY, double blur, Widget child) {
    // Landed: plain child, no opacity/transform layers left behind.
    Widget w = u >= 1
        ? child
        : Opacity(
            opacity: _clamp01(u),
            child: Transform.translate(
              offset: Offset(0, fromY * (1 - u) * scale),
              child: child,
            ),
          );
    final sigma = blur * (1 - _clamp01(u)) * scale / 2;
    if (sigma > 0.05) {
      w = ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: w,
      );
    }
    return w;
  }

  @override
  Widget build(BuildContext context) {
    final s = scale;
    const letters = ['A', 'n', 'i', 'v', 'i', 'o'];
    return Positioned(
      left: 30 * s,
      right: 30 * s,
      bottom: AnivioOpening.welcomeBottom * s,
      // Boundary inside the Positioned (parent data stays valid).
      child: RepaintBoundary(
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _rise(
                frame.greetU,
                14,
                5,
                Text(
                  'أهلاً بك في',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioFonts.arabic,
                    fontSize: AnivioOpening.greetSize * s,
                    fontWeight: FontWeight.w700,
                    color: AnivioColors.muted,
                  ),
                ),
              ),
              SizedBox(height: 2 * s),
              Opacity(
                opacity: _clamp01(frame.titleU),
                child: Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < letters.length; i++)
                        _rise(
                          frame.letterU[i],
                          20,
                          6,
                          Transform.rotate(
                            angle: -7 * math.pi / 180 * (1 - frame.letterU[i]),
                            child: Text(
                              letters[i],
                              style: TextStyle(
                                fontFamily: AnivioFonts.arabic,
                                fontSize: AnivioOpening.titleSize * s,
                                fontWeight: FontWeight.w900,
                                height: 1.12,
                                letterSpacing:
                                    _lerp(0.16, 0.01, frame.titleU) *
                                    AnivioOpening.titleSize *
                                    s,
                                color: i == 0
                                    ? AnivioColors.accentSoft
                                    : AnivioColors.ink,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(height: 10 * s),
              _rise(
                frame.subU,
                18,
                5,
                Text(
                  'أنمي ومانجا ومانهوا بترجمة عربية،\n'
                  'ومكتبتك وتقدمك معك وين ما كنت.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioFonts.arabic,
                    fontSize: AnivioOpening.subSize * s,
                    fontWeight: FontWeight.w500,
                    height: 1.75,
                    color: AnivioColors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Publishes the opening's hand-over to the shell, so the capsule and
/// Mia can rise last exactly as the preview's home does.
class LaunchEntranceScope extends InheritedWidget {
  const LaunchEntranceScope({
    super.key,
    required this.entered,
    required this.style,
    required super.child,
  });

  final bool entered;
  final LaunchEnterStyle style;

  static LaunchEntranceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LaunchEntranceScope>();

  @override
  bool updateShouldNotify(LaunchEntranceScope old) =>
      entered != old.entered || style != old.style;
}

/// A shell-chrome entrance tied to the opening: hidden until home
/// enters, then rising after [delay] (capsule .5s, Mia .68s in the
/// preview). Plain under reduced motion, absent without a gate.
class LaunchEntranceReveal extends StatefulWidget {
  const LaunchEntranceReveal({
    super.key,
    required this.delay,
    required this.dy,
    required this.child,
  });

  final Duration delay;
  final double dy;
  final Widget child;

  @override
  State<LaunchEntranceReveal> createState() => _LaunchEntranceRevealState();
}

class _LaunchEntranceRevealState extends State<LaunchEntranceReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
  );
  Timer? _timer;
  bool _settled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = LaunchEntranceScope.maybeOf(context);
    if (scope == null ||
        (scope.entered && scope.style == LaunchEnterStyle.instant)) {
      _settle();
      return;
    }
    if (!scope.entered || _settled) return;
    _settled = true;
    if (scope.style == LaunchEnterStyle.plain) {
      _c.duration = const Duration(milliseconds: 350);
      _c.forward();
    } else {
      _timer = Timer(widget.delay, () {
        if (mounted) _c.forward();
      });
    }
  }

  void _settle() {
    _settled = true;
    _timer?.cancel();
    _c.value = 1;
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = LaunchEntranceScope.maybeOf(context);
    final plain = scope?.style == LaunchEnterStyle.plain;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _ease.transform(_c.value);
        return Opacity(
          opacity: _clamp01(t),
          child: Transform.translate(
            offset: Offset(0, plain ? 0 : widget.dy * (1 - t)),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Puts the opening over [child] for a cold start, then drops it.
/// [splash] is false on a first run, where the walkthrough opens
/// instead. The child is built underneath from the first frame and
/// enters as the preview's home does when the opening completes.
class LaunchGate extends StatefulWidget {
  const LaunchGate({super.key, required this.child, this.splash = true});
  final Widget child;
  final bool splash;

  @override
  State<LaunchGate> createState() => _LaunchGateState();
}

class _LaunchGateState extends State<LaunchGate>
    with SingleTickerProviderStateMixin {
  late bool _splash = widget.splash;
  late bool _entered = !widget.splash;
  late LaunchEnterStyle _style = widget.splash
      ? LaunchEnterStyle.stagger
      : LaunchEnterStyle.instant;

  /// Home's own entrance: opacity .6s, scale/translate .75s.
  late final AnimationController _home = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 750),
    value: widget.splash ? 0 : 1,
  );

  @override
  void dispose() {
    _home.dispose();
    super.dispose();
  }

  void _onEnterHome(LaunchEnterStyle style) {
    if (!mounted) return;
    setState(() {
      _entered = true;
      _style = style;
    });
    switch (style) {
      case LaunchEnterStyle.stagger:
        _home.forward();
      case LaunchEnterStyle.plain:
        _home.duration = const Duration(milliseconds: 350);
        _home.forward();
      case LaunchEnterStyle.instant:
        _home.value = 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final plain = _style == LaunchEnterStyle.plain;
    return LaunchEntranceScope(
      entered: _entered,
      style: _style,
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !_entered,
              child: ExcludeSemantics(
                excluding: !_entered,
                child: AnimatedBuilder(
                  animation: _home,
                  builder: (context, child) {
                    final t = _ease.transform(_home.value);
                    final opacity = plain
                        ? t
                        : _ease.transform(_clamp01(_home.value * 750 / 600));
                    final scale = plain ? 1.0 : _lerp(1.035, 1, t);
                    return Opacity(
                      opacity: _clamp01(opacity),
                      child: Transform(
                        alignment: Alignment.center,
                        transform:
                            Matrix4.translationValues(
                              0,
                              plain ? 0 : 12 * (1 - t),
                              0,
                            ) *
                            Matrix4.diagonal3Values(scale, scale, 1),
                        child: child,
                      ),
                    );
                  },
                  // The shell loads and rebuilds underneath; its
                  // repaints must not drag the opening's layers with
                  // them (and the opening's frames not the shell's).
                  child: RepaintBoundary(child: widget.child),
                ),
              ),
            ),
          ),
          if (_splash)
            Positioned.fill(
              child: LaunchSplash(
                onEnterHome: _onEnterHome,
                onDone: () {
                  if (mounted) setState(() => _splash = false);
                },
              ),
            ),
        ],
      ),
    );
  }
}
