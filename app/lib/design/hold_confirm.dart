// Hold-to-confirm for important confirmations, approved preview
// (anivio-hold-confirm-variants-preview.html, variant 2 chosen
// 2026-12-19): press and hold 2.2s — the sakura flower fills petal
// by petal inside a progress ring while the button fills — release
// early and the progress drains back and nothing happens. On
// completion a simple sakura fountain bursts up from the flower and
// the petals rain back down swaying, then [onConfirmed] fires.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'anivio_tokens.dart';
import 'sakura_loading.dart';

/// A destructive/important confirmation that only fires after a
/// full 2.2-second press-and-hold, with the approved sakura flower
/// fill and fountain (variant 2). A plain tap does nothing.
/// Screen-reader and keyboard activation start a cancellable countdown
/// instead; activating again or leaving focus cancels the countdown.
class HoldConfirmButton extends StatefulWidget {
  const HoldConfirmButton({
    super.key,
    required this.label,
    required this.onConfirmed,
    this.enabled = true,
    this.busy = false,
    this.busyLabel,
  });

  /// The action being confirmed, e.g. «حذف حسابي نهائياً». Shown on
  /// the button after «اضغط مطوّلاً لـ…» while idle is too long for
  /// some labels, so the button shows [label] and the hint under the
  /// flower carries the hold instruction.
  final String label;
  final VoidCallback onConfirmed;
  final bool enabled;
  final bool busy;
  final String? busyLabel;

  @override
  State<HoldConfirmButton> createState() => _HoldConfirmButtonState();
}

class _HoldConfirmButtonState extends State<HoldConfirmButton>
    with TickerProviderStateMixin {
  static const _holdDuration = Duration(milliseconds: 2200);

  /// Fill time, as approved.
  late final AnimationController _hold = AnimationController(
    vsync: this,
    duration: _holdDuration,
    reverseDuration: const Duration(milliseconds: 650),
  );

  /// The variant-2 fountain: petals burst up, then rain down.
  late final AnimationController _fountain = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  );

  bool _done = false;
  bool _touchHolding = false;
  bool _accessibleHolding = false;
  bool _focused = false;
  Timer? _fireTimer;
  Timer? _accessibleTimer;

  bool get _active => widget.enabled && !widget.busy && !_done;

  @override
  void didUpdateWidget(covariant HoldConfirmButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled ||
        widget.busy ||
        oldWidget.label != widget.label ||
        (oldWidget.busy && !widget.busy)) {
      _reset();
    }
  }

  void _reset() {
    _fireTimer?.cancel();
    _fireTimer = null;
    _accessibleTimer?.cancel();
    _accessibleTimer = null;
    _touchHolding = false;
    _accessibleHolding = false;
    _done = false;
    _hold.reset();
    _fountain.reset();
  }

  @override
  void dispose() {
    _fireTimer?.cancel();
    _accessibleTimer?.cancel();
    _hold.dispose();
    _fountain.dispose();
    super.dispose();
  }

  void _start() {
    if (!_active) return;
    HapticFeedback.selectionClick();
    _hold.forward(from: 0);
  }

  void _startTouch() {
    if (!_active) return;
    _accessibleTimer?.cancel();
    _accessibleTimer = null;
    _accessibleHolding = false;
    _touchHolding = true;
    _start();
  }

  void _cancelTouch() {
    if (!_touchHolding) return;
    _touchHolding = false;
    _stop();
  }

  void _completeTouch() {
    if (_touchHolding) _complete();
  }

  // Assistive activation starts the same countdown. Activating again or
  // moving accessibility focus away cancels it before confirmation.
  void _toggleAccessible() {
    if (!_active) return;
    if (_accessibleHolding) {
      _stop();
      return;
    }
    _touchHolding = false;
    setState(() => _accessibleHolding = true);
    _start();
    _accessibleTimer = Timer(_hold.duration!, _complete);
  }

  void _cancelAccessible() {
    if (_accessibleHolding) _stop();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (!_active || event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _toggleAccessible();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape && _accessibleHolding) {
      _stop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _stop() {
    if (_done) return;
    _accessibleTimer?.cancel();
    _accessibleTimer = null;
    if (_accessibleHolding) setState(() => _accessibleHolding = false);
    if (_hold.isAnimating || _hold.value > 0) _hold.reverse();
  }

  void _complete() {
    if (!_active) return;
    _accessibleTimer?.cancel();
    _accessibleTimer = null;
    _touchHolding = false;
    _accessibleHolding = false;
    setState(() => _done = true);
    _hold.value = 1;
    HapticFeedback.mediumImpact();
    if (!MediaQuery.disableAnimationsOf(context)) {
      _fountain.forward(from: 0);
    }
    // Let the fountain be seen before the action lands (the sheet
    // usually closes on confirm). Reduced motion fires at once.
    final delay = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 950);
    _fireTimer = Timer(delay, () {
      _fireTimer = null;
      if (mounted && widget.enabled && !widget.busy) widget.onConfirmed();
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      enabled: _active,
      focusable: true,
      focused: _focused,
      excludeSemantics: true,
      label: widget.label,
      hint: _accessibleHolding
          ? 'جارٍ التأكيد، فعّل مرة ثانية للإلغاء'
          : 'فعّل لبدء التأكيد خلال ثانيتين تقريبًا، وفعّل مرة ثانية للإلغاء',
      onTap: _active ? _toggleAccessible : null,
      onLongPress: _active ? _toggleAccessible : null,
      onDidLoseAccessibilityFocus: _cancelAccessible,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: AnimatedBuilder(
                  animation: _hold,
                  builder: (_, _) {
                    final p = _hold.value;
                    return SizedBox(
                      width: 92,
                      height: 92,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          CustomPaint(
                            size: const Size.square(92),
                            painter: _HoldRingPainter(p),
                          ),
                          Transform.rotate(
                            angle: p * 0.9,
                            child: Transform.scale(
                              scale: 0.82 + 0.18 * p,
                              child: CustomPaint(
                                size: const Size.square(76),
                                painter: _HoldFlowerPainter(p),
                              ),
                            ),
                          ),
                          if (p > 0 && !_done)
                            Positioned(
                              bottom: 2,
                              child: Text(
                                '${(p * 100).round()}%',
                                textDirection: TextDirection.ltr,
                                style: TextStyle(
                                  fontFamily: AnivioType.latinFace,
                                  fontSize: AnivioType.s12,
                                  fontWeight: FontWeight.w900,
                                  color: AnivioColour.accent2,
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 4),
              AnimatedBuilder(
                animation: _hold,
                builder: (_, _) => Text(
                  _done
                      ? 'تم التأكيد ✓'
                      : _accessibleHolding
                      ? 'جارٍ التأكيد… فعّل مرة ثانية للإلغاء'
                      : _hold.value > 0
                      ? 'كمّل ضاغط… ما تفلّتش'
                      : 'اضغط مطوّلاً للتأكيد — الفلتان يلغي',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s12_5,
                    fontWeight: FontWeight.w700,
                    color: AnivioColour.muted,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Focus(
                canRequestFocus: _active,
                includeSemantics: false,
                onKeyEvent: _onKey,
                onFocusChange: (focused) {
                  setState(() => _focused = focused);
                  if (!focused) _cancelAccessible();
                },
                child: RawGestureDetector(
                  behavior: HitTestBehavior.opaque,
                  excludeFromSemantics: true,
                  gestures: {
                    LongPressGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          LongPressGestureRecognizer
                        >(
                          () => LongPressGestureRecognizer(
                            duration: _holdDuration,
                          ),
                          (recognizer) {
                            recognizer.onLongPressDown = (_) => _startTouch();
                            recognizer.onLongPressCancel = _cancelTouch;
                            recognizer.onLongPress = _completeTouch;
                            recognizer.onLongPressEnd = (_) => _cancelTouch();
                          },
                        ),
                  },
                  child: AnimatedBuilder(
                    animation: _hold,
                    builder: (_, _) {
                      final p = _hold.value;
                      return Container(
                        constraints: const BoxConstraints(minHeight: 56),
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: widget.enabled
                              ? const Color(0xFF2A1118)
                              : const Color(0xFF3A1420),
                          borderRadius: BorderRadius.circular(
                            AnivioShape.r_btn,
                          ),
                          border: Border.all(
                            color: AnivioColour.accent2.withValues(
                              alpha: _focused ? 1 : 0.55,
                            ),
                            width: _focused ? 2 : 1,
                          ),
                        ),
                        child: Stack(
                          children: [
                            // Button fill, from the start edge (right in RTL).
                            Positioned.fill(
                              child: Transform.scale(
                                scaleX: _done ? 1 : p,
                                alignment: AlignmentDirectional.centerStart,
                                child: const DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Color(0xFFBE123C),
                                        AnivioColour.accent,
                                        Color(0xFFFB7185),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 14,
                                ),
                                child: widget.busy
                                    ? SakuraLoading.inline(
                                        size: 20,
                                        label: widget.busyLabel,
                                        labelStyle: TextStyle(
                                          fontFamily: AnivioType.arabicFace,
                                          fontSize: AnivioType.s15,
                                          fontWeight: FontWeight.w900,
                                          color: const Color(0xFFFFFFFF),
                                        ),
                                      )
                                    : Text(
                                        _done ? 'تم التأكيد ✓' : widget.label,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontFamily: AnivioType.arabicFace,
                                          fontSize: AnivioType.s15,
                                          fontWeight: FontWeight.w900,
                                          color: widget.enabled
                                              ? const Color(0xFFFFFFFF)
                                              : const Color(0xFF8A5A68),
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
          // Variant 2 fountain, over the flower, never blocking touch.
          if (!reduceMotion)
            Positioned(
              top: -70,
              left: -40,
              right: -40,
              height: 340,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _fountain,
                  builder: (_, _) => _fountain.value == 0
                      ? const SizedBox.shrink()
                      : CustomPaint(painter: _FountainPainter(_fountain.value)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Progress ring around the flower (preview .ring).
class _HoldRingPainter extends CustomPainter {
  const _HoldRingPainter(this.p);
  final double p;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = AnivioColour.accent.withValues(alpha: 0.18);
    canvas.drawArc(rect.deflate(3), 0, math.pi * 2, false, track);
    if (p <= 0) return;
    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = AnivioColour.accent2;
    canvas.drawArc(rect.deflate(3), -math.pi / 2, math.pi * 2 * p, false, arc);
  }

  @override
  bool shouldRepaint(_HoldRingPainter old) => old.p != p;
}

/// The approved flower fill: five petals, dark until their fifth of
/// the hold arrives, then lit crimson one by one.
class _HoldFlowerPainter extends CustomPainter {
  const _HoldFlowerPainter(this.p);
  final double p;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final s = size.width / 100;
    Path petal() => Path()
      ..moveTo(50 * s, 50 * s)
      ..cubicTo(38 * s, 34 * s, 40 * s, 14 * s, 46 * s, 6 * s)
      ..lineTo(50 * s, 12 * s)
      ..lineTo(54 * s, 6 * s)
      ..cubicTo(60 * s, 14 * s, 62 * s, 34 * s, 50 * s, 50 * s)
      ..close();

    final lit = Paint()
      ..shader = const RadialGradient(
        center: Alignment(0, -0.24),
        radius: 0.65,
        colors: [Color(0xFFFFE4E6), Color(0xFFFDA4AF), Color(0xFFE11D48)],
        stops: [0, 0.55, 1],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    final dark = Paint()..color = const Color(0xFF3A2028);

    for (var i = 0; i < 5; i++) {
      final on = p >= (i + 1) / 5 - 0.001;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(i * 72 * math.pi / 180);
      canvas.translate(-c.dx, -c.dy);
      canvas.drawPath(
        petal(),
        on ? (i == 0 ? (Paint()..color = AnivioColour.accent) : lit) : dark,
      );
      if (i == 0 && on) {
        canvas.drawCircle(
          Offset(c.dx, size.height * 0.09),
          size.width * 0.04,
          Paint()..color = const Color(0xFFFFF1F2),
        );
      }
      canvas.restore();
    }
    canvas.drawCircle(
      c,
      size.width * 0.09,
      Paint()..color = const Color(0xFFFFF1F2),
    );
    canvas.drawCircle(
      c,
      size.width * 0.055,
      Paint()..color = AnivioColour.accent,
    );
  }

  @override
  bool shouldRepaint(_HoldFlowerPainter old) => old.p != p;
}

/// Variant 2 — sakura fountain: 36 petals burst upward from the
/// flower, arc over, then rain back down swaying and tumbling.
class _FountainPainter extends CustomPainter {
  const _FountainPainter(this.t);
  final double t;

  static final Path _petal = Path()
    ..moveTo(0, -9)
    ..cubicTo(7, -6, 8, 3, 0, 10)
    ..cubicTo(-8, 3, -7, -6, 0, -9)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    // Flower centre inside this overlay (top -70, flower at 46).
    final origin = Offset(size.width / 2, 116);
    final paint = Paint();
    for (var i = 0; i < 36; i++) {
      final seed = (i * 0.6180339887) % 1.0;
      final seed2 = (i * 0.7548776662) % 1.0;
      final delay = seed2 * 0.08;
      final local = ((t - delay) / (1 - delay)).clamp(0.0, 1.0);
      if (local <= 0) continue;
      // Up fast (first 38%), then fall with sway.
      final up = Curves.easeOut.transform((local / 0.38).clamp(0.0, 1.0));
      final fallT = ((local - 0.38) / 0.62).clamp(0.0, 1.0);
      final fall = Curves.easeIn.transform(fallT);
      final height = 120 + seed * 90;
      final spread = (seed2 - 0.5) * 2 * (40 + seed * 130);
      final sway = math.sin(fallT * 6 + seed * 6.28) * 22 * fallT;
      final x = origin.dx + spread * up + sway;
      final y = origin.dy - height * up + (height + 190 + seed2 * 90) * fall;
      final alpha = local < 0.06
          ? local / 0.06
          : (1 - fallT * 0.9).clamp(0.0, 1.0);
      paint.color = Color.lerp(
        const Color(0xFFFDA4AF),
        AnivioColour.accent,
        seed,
      )!.withValues(alpha: 0.9 * alpha);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(seed * 6.28 + local * 7.5);
      final scale = 0.55 + seed2 * 0.65;
      canvas.scale(
        scale * (0.35 + 0.65 * math.cos(local * 10 + seed * 6.28).abs()),
        scale,
      );
      canvas.drawPath(_petal, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_FountainPainter old) => old.t != t;
}
