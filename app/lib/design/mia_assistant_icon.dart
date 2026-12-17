/// Mia — ANIVIO's living AI companion icon.
///
/// A reusable, dependency-free Flutter component. Mia is rendered as layered
/// artwork (her portrait asset) plus lightweight vector overlays painted with
/// [CustomPainter]: breathing, blinking, sakura sparkles, listening rings,
/// thinking particles, speaking activity and a success celebration.
///
/// Usage:
/// ```dart
/// MiaAssistantIcon(
///   state: MiaState.idle,
///   size: 56,
///   onTap: () => openMia(context),
/// )
/// ```
///
/// Change [state] from the parent; transitions crossfade smoothly.
/// For [MiaState.speaking], feed [speechLevel] (0..1) from your TTS/STT
/// amplitude to drive mouth/activity intensity.
library;

import 'dart:async' show Timer;
import 'dart:convert' show base64Decode;
import 'dart:typed_data' show Uint8List;

import 'mia_artwork.dart';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';

/// Visual states Mia can be in.
enum MiaState { idle, tapped, listening, thinking, speaking, success }

/// ANIVIO palette used by Mia.
abstract final class MiaColors {
  static const background = Color(0xFF050505);
  static const surface = Color(0xFF101013);
  static const surfaceRaised = Color(0xFF17171C);
  static const crimson = Color(0xFFE11D48);
  static const crimsonSoft = Color(0xFFFB7185);
  static const burgundy = Color(0xFF7F1D2D);
  static const pinkHighlight = Color(0xFFF9A8C9);
  static const ink = Color(0xFFF5F3F4);
  static const muted = Color(0xFFA7A3AB);
}

class MiaAssistantIcon extends StatefulWidget {
  const MiaAssistantIcon({
    super.key,
    this.state = MiaState.idle,
    this.size = 56,
    this.onTap,
    this.speechLevel = 0,
    this.assetPath = 'assets/mia/mia.webp',
    this.reducedMotion,
    this.semanticLabel = 'ميا، مساعدة Anivio',
  });

  /// Current assistant state. Changing it animates smoothly.
  final MiaState state;

  /// Diameter of the medallion. Recognizable down to ~24 logical pixels.
  final double size;

  /// Called when Mia is tapped. A playful reaction plays first.
  final VoidCallback? onTap;

  /// 0..1 speech amplitude for [MiaState.speaking].
  final double speechLevel;

  /// Mia's portrait artwork. Falls back to a painted sakura medallion
  /// if the asset is missing, so the widget never breaks a build.
  final String assetPath;

  /// Overrides the platform reduced-motion setting when non-null.
  final bool? reducedMotion;

  final String semanticLabel;

  @override
  State<MiaAssistantIcon> createState() => _MiaAssistantIconState();
}

final Uint8List _miaBytes = base64Decode(miaArtworkBase64);

class _MiaAssistantIconState extends State<MiaAssistantIcon>
    with TickerProviderStateMixin {
  late final AnimationController _breath = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  )..repeat(reverse: true);

  late final AnimationController _blink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );

  late final AnimationController _stateFx = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  late final AnimationController _tapFx = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 520),
  );

  double _blinkAmount = 0;
  bool _blinking = false;

  bool get _reduced =>
      widget.reducedMotion ??
      MediaQuery.maybeDisableAnimationsOf(context) ??
      false;

  @override
  void initState() {
    super.initState();
    _scheduleBlink();
    if (_isLooping(widget.state)) _stateFx.repeat();
  }

  bool _isLooping(MiaState s) =>
      s == MiaState.listening ||
      s == MiaState.thinking ||
      s == MiaState.speaking;

  @override
  void didUpdateWidget(MiaAssistantIcon old) {
    super.didUpdateWidget(old);
    if (old.state != widget.state) {
      _stateFx
        ..stop()
        ..reset();
      if (_isLooping(widget.state)) {
        _stateFx.repeat();
      } else if (widget.state == MiaState.success ||
          widget.state == MiaState.tapped) {
        _stateFx.forward();
      }
      SemanticsService.announce(
        _stateLabel(widget.state),
        Directionality.of(context),
      );
    }
  }

  String _stateLabel(MiaState s) => switch (s) {
    MiaState.idle => 'ميا جاهزة',
    MiaState.tapped => 'ميا',
    MiaState.listening => 'ميا تستمع',
    MiaState.thinking => 'ميا تفكر',
    MiaState.speaking => 'ميا تتكلم',
    MiaState.success => 'تم بنجاح',
  };

  Timer? _blinkTimer;

  void _scheduleBlink() {
    _blinkTimer?.cancel();
    _blinkTimer = Timer(
      Duration(milliseconds: 2400 + math.Random().nextInt(2600)),
      () async {
        if (!mounted) return;
        if (!_reduced) {
          _blinking = true;
          await _blink.forward();
          await _blink.reverse();
          _blinking = false;
        }
        if (mounted) _scheduleBlink();
      },
    );
  }

  void _handleTap() {
    if (!_reduced) _tapFx.forward(from: 0);
    widget.onTap?.call();
  }

  @override
  void dispose() {
    _blinkTimer?.cancel();
    _breath.dispose();
    _blink.dispose();
    _stateFx.dispose();
    _tapFx.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size;
    return Semantics(
      button: widget.onTap != null,
      label: widget.semanticLabel,
      child: GestureDetector(
        onTap: widget.onTap == null ? null : _handleTap,
        child: AnimatedBuilder(
          animation: Listenable.merge([_breath, _blink, _stateFx, _tapFx]),
          builder: (context, _) {
            _blinkAmount = _blinking ? _blink.value : 0;
            final breath = _reduced
                ? 0.0
                : Curves.easeInOut.transform(_breath.value);
            final tap = Curves.easeOutBack.transform(_tapFx.value);
            final scale = 1 + breath * 0.012 + tap * 0.05;
            final lift = -breath * size * 0.012;
            final tilt = switch (widget.state) {
              MiaState.thinking => -0.035,
              MiaState.listening => 0.02,
              MiaState.speaking =>
                math.sin(_stateFx.value * math.pi * 4) * 0.012,
              _ => 0.0,
            };

            return SizedBox(
              width: size,
              height: size,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  // Listening / speaking rings behind the medallion.
                  if (widget.state == MiaState.listening ||
                      widget.state == MiaState.speaking)
                    CustomPaint(
                      size: Size.square(size * 1.5),
                      painter: _RingsPainter(
                        progress: _stateFx.value,
                        intensity: widget.state == MiaState.speaking
                            ? 0.35 + widget.speechLevel.clamp(0, 1) * 0.65
                            : 0.55,
                        reduced: _reduced,
                      ),
                    ),
                  Transform.translate(
                    offset: Offset(0, lift),
                    child: Transform.rotate(
                      angle: _reduced ? 0 : tilt,
                      child: Transform.scale(
                        scale: _reduced ? 1 : scale,
                        child: _MiaMedallion(
                          size: size,
                          assetPath: widget.assetPath,
                          blink: _reduced ? 0 : _blinkAmount,
                          state: widget.state,
                        ),
                      ),
                    ),
                  ),
                  // Particles / sparkles / celebration above the medallion.
                  if (widget.state == MiaState.thinking ||
                      widget.state == MiaState.success ||
                      widget.state == MiaState.tapped ||
                      _tapFx.isAnimating)
                    IgnorePointer(
                      child: CustomPaint(
                        size: Size.square(size * 1.6),
                        painter: _ParticlesPainter(
                          progress: _tapFx.isAnimating
                              ? _tapFx.value
                              : _stateFx.value,
                          celebratory:
                              widget.state == MiaState.success ||
                              widget.state == MiaState.tapped ||
                              _tapFx.isAnimating,
                          reduced: _reduced,
                        ),
                      ),
                    ),
                  // Speaking activity bars.
                  if (widget.state == MiaState.speaking)
                    Positioned(
                      bottom: -size * 0.08,
                      child: _SpeechBars(
                        level: widget.speechLevel.clamp(0, 1),
                        phase: _stateFx.value,
                        size: size,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Mia's portrait inside a liquid-glass medallion with blink eyelids.
class _MiaMedallion extends StatelessWidget {
  const _MiaMedallion({
    required this.size,
    required this.assetPath,
    required this.blink,
    required this.state,
  });

  final double size;
  final String assetPath;
  final double blink;
  final MiaState state;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: const RadialGradient(
          center: Alignment(-0.35, -0.45),
          radius: 1.15,
          colors: [Color(0xFF2A0E16), MiaColors.background],
        ),
        border: Border.all(
          color: MiaColors.crimson.withValues(alpha: 0.35),
          width: math.max(1, size * 0.022),
        ),
        boxShadow: [
          BoxShadow(
            color: MiaColors.crimson.withValues(alpha: 0.10),
            blurRadius: size * 0.14,
            offset: Offset(0, size * 0.05),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              _miaBytes,
              fit: BoxFit.cover,
              alignment: const Alignment(0, -0.25),
              errorBuilder: (_, __, ___) =>
                  const CustomPaint(painter: _FallbackSakuraPainter()),
            ),
            // Soft glass sheen.
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(alpha: 0.14),
                    Colors.transparent,
                    MiaColors.crimson.withValues(alpha: 0.08),
                  ],
                  stops: const [0, 0.45, 1],
                ),
              ),
            ),
            // Eyelids: two soft ellipses over the eyes while blinking.
            if (blink > 0.01)
              CustomPaint(painter: _EyelidPainter(amount: blink)),
            // Success warmth.
            if (state == MiaState.success)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(
                    colors: [
                      MiaColors.pinkHighlight.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _EyelidPainter extends CustomPainter {
  const _EyelidPainter({required this.amount});
  final double amount;

  @override
  void paint(Canvas canvas, Size size) {
    // Eye positions relative to the cropped portrait (tune per asset).
    final paint = Paint()..color = const Color(0xFFF3D9CF);
    for (final cx in [0.40, 0.60]) {
      final rect = Rect.fromCenter(
        center: Offset(size.width * cx, size.height * 0.46),
        width: size.width * 0.17,
        height: size.height * 0.11 * amount,
      );
      canvas.drawOval(rect, paint);
    }
  }

  @override
  bool shouldRepaint(_EyelidPainter old) => old.amount != amount;
}

class _RingsPainter extends CustomPainter {
  const _RingsPainter({
    required this.progress,
    required this.intensity,
    required this.reduced,
  });
  final double progress;
  final double intensity;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final base = size.width / 3;
    for (var i = 0; i < 2; i++) {
      final t = reduced ? 0.35 : (progress + i * 0.5) % 1;
      final radius = base * (1.04 + t * 0.34);
      final alpha = (1 - t) * 0.35 * intensity;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..color = MiaColors.crimsonSoft.withValues(alpha: alpha),
      );
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) =>
      old.progress != progress || old.intensity != intensity;
}

class _ParticlesPainter extends CustomPainter {
  const _ParticlesPainter({
    required this.progress,
    required this.celebratory,
    required this.reduced,
  });
  final double progress;
  final bool celebratory;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    if (reduced) return;
    final center = size.center(Offset.zero);
    final count = celebratory ? 10 : 6;
    for (var i = 0; i < count; i++) {
      final angle = (i / count) * math.pi * 2 + i * 0.7;
      final drift = celebratory
          ? Curves.easeOut.transform(progress)
          : (progress + i / count) % 1;
      final radius = size.width * (0.30 + drift * (celebratory ? 0.20 : 0.10));
      final pos =
          center +
          Offset(
            math.cos(angle) * radius,
            math.sin(angle) * radius - drift * size.height * 0.06,
          );
      final alpha = (celebratory ? 1 - progress : math.sin(drift * math.pi))
          .clamp(0, 1);
      final r =
          size.width * (celebratory ? 0.016 : 0.012) * (0.7 + (i % 3) * 0.25);
      // Sakura petal: small rotated ellipse.
      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(angle + drift * 2);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: r * 2.2, height: r * 1.3),
        Paint()
          ..color = (i.isEven ? MiaColors.crimsonSoft : MiaColors.pinkHighlight)
              .withValues(alpha: alpha * 0.9),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ParticlesPainter old) => old.progress != progress;
}

class _SpeechBars extends StatelessWidget {
  const _SpeechBars({
    required this.level,
    required this.phase,
    required this.size,
  });
  final double level;
  final double phase;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < 5; i++)
          Container(
            width: math.max(2, size * 0.045),
            height:
                size *
                0.10 *
                (0.35 +
                    level *
                        (0.45 +
                            0.55 *
                                math.sin(phase * math.pi * 6 + i * 1.3).abs())),
            margin: EdgeInsets.symmetric(horizontal: size * 0.018),
            decoration: BoxDecoration(
              color: MiaColors.crimsonSoft,
              borderRadius: BorderRadius.circular(size * 0.03),
            ),
          ),
      ],
    );
  }
}

/// Painted fallback if the portrait asset is unavailable: a crimson sakura
/// on deep black, still recognizably Mia's mark.
class _FallbackSakuraPainter extends CustomPainter {
  const _FallbackSakuraPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = MiaColors.background);
    final center = size.center(Offset.zero);
    for (var i = 0; i < 5; i++) {
      final angle = -math.pi / 2 + i * math.pi * 2 / 5;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(angle);
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(0, -size.height * 0.20),
          width: size.width * 0.30,
          height: size.height * 0.42,
        ),
        Paint()..color = MiaColors.crimson.withValues(alpha: 0.9),
      );
      canvas.restore();
    }
    canvas.drawCircle(
      center,
      size.width * 0.055,
      Paint()..color = MiaColors.pinkHighlight,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
