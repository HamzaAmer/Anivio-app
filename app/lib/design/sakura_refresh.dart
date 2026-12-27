// Sakura pull-to-refresh, approved preview
// (anivio-sakura-refresh-smooth-preview.html, approved 2026-12-17):
// pull down on the chapters/episodes list and a sakura flower grows
// and turns as the refresh mark — no dashed circle, no arrow — with
// petals falling while the fresh list loads, then a «تم التحديث»
// toast. One CustomPainter for the petals (≤26, transform-only) and
// one for the flower, so the fall stays smooth on device.
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'anivio_palette.dart' show anivioLightMode;
import 'anivio_tokens.dart';
import 'sakura_loading.dart';

/// Wraps a vertical scrollable. Pulling past the top (only while
/// [enabled]) arms the refresh; releasing past the threshold calls
/// [onRefresh], which must return true when fresh data landed.
class SakuraRefresh extends StatefulWidget {
  const SakuraRefresh({
    super.key,
    required this.child,
    required this.onRefresh,
    this.enabled = true,
    this.topInset = 0,
  });

  final Widget child;
  final Future<bool> Function() onRefresh;
  final bool enabled;

  /// Extra space above the flower (safe area / app bar height).
  final double topInset;

  @override
  State<SakuraRefresh> createState() => _SakuraRefreshState();
}

class _SakuraRefreshState extends State<SakuraRefresh>
    with TickerProviderStateMixin {
  static const _threshold = 72.0;

  double _pull = 0;
  bool _dragging = false;
  bool _refreshing = false;
  bool _toast = false;
  bool _toastOk = true;

  /// Drives the flower spin (200°/s, as approved) and petal fall.
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  /// Retract / toast timing after a pull ends.
  late final AnimationController _settle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );

  @override
  void dispose() {
    _spin.dispose();
    _settle.dispose();
    super.dispose();
  }

  double get _progress => (_pull / _threshold).clamp(0.0, 1.0);

  bool _onNotification(ScrollNotification n) {
    if (!widget.enabled || _refreshing) return false;
    if (n.metrics.axis != Axis.vertical) return false;
    // Release is the first notification without drag details after
    // a drag: by ScrollEnd the bounce has already eaten the pull.
    final dragDetails = switch (n) {
      ScrollUpdateNotification u => u.dragDetails,
      OverscrollNotification o => o.dragDetails,
      _ => null,
    };
    if (dragDetails != null) {
      _dragging = true;
    } else if (_dragging && n is! ScrollStartNotification) {
      _dragging = false;
      if (_pull >= _threshold) {
        _startRefresh();
        return false;
      } else if (_pull > 0) {
        _retract();
      }
    }
    if (n is OverscrollNotification && n.dragDetails != null) {
      // Clamping physics (Android): overscroll is negative when
      // pulling down past the top edge.
      if (n.overscroll < 0) {
        setState(() => _pull = (_pull - n.overscroll * 0.55).clamp(0, 140));
      } else if (_pull > 0) {
        setState(() => _pull = (_pull - n.overscroll).clamp(0, 140));
      }
    } else if (n is ScrollUpdateNotification) {
      // Bouncing physics (iOS): pixels go below the top extent.
      final over = n.metrics.minScrollExtent - n.metrics.pixels;
      if (n.dragDetails != null && (over > 0 || _pull > 0)) {
        setState(() => _pull = (over * 0.8).clamp(0, 140));
      }
    }
    return false;
  }

  Future<void> _startRefresh() async {
    setState(() {
      _refreshing = true;
      _pull = _threshold;
    });
    if (!MediaQuery.disableAnimationsOf(context)) _spin.repeat();
    var ok = false;
    try {
      ok = await widget.onRefresh();
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    _spin.stop();
    setState(() {
      _refreshing = false;
      _toast = true;
      _toastOk = ok;
    });
    _retract();
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    if (mounted) setState(() => _toast = false);
  }

  void _retract() {
    final from = _pull;
    _settle
      ..reset()
      ..forward();
    void tick() {
      if (!mounted) return;
      setState(
        () => _pull = from * (1 - Curves.easeOut.transform(_settle.value)),
      );
      if (_settle.isCompleted) _settle.removeListener(tick);
    }

    _settle.addListener(tick);
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final showPetals = !reduceMotion && (_refreshing || _progress >= 0.85);
    return NotificationListener<ScrollNotification>(
      onNotification: _onNotification,
      child: Stack(
        children: [
          widget.child,
          if (showPetals)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _spin,
                  builder: (_, _) => CustomPaint(
                    painter: SakuraPetalsPainter(
                      _spin.value,
                      light: anivioLightMode,
                    ),
                  ),
                ),
              ),
            ),
          if (_pull > 2 || _refreshing)
            Positioned(
              top: widget.topInset + 6 + _pull * 0.55,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedBuilder(
                      animation: _spin,
                      builder: (_, _) {
                        final turn = _refreshing
                            ? _spin.value
                            : _progress * 0.5;
                        final scale =
                            0.55 +
                            0.45 * Curves.easeOutBack.transform(_progress);
                        return Transform.rotate(
                          angle: turn * 2 * math.pi,
                          child: Transform.scale(
                            scale: scale,
                            child: CustomPaint(
                              size: const Size(76, 76),
                              painter: SakuraFlowerPainter(
                                light: anivioLightMode,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                    if (!_refreshing)
                      Text(
                        _progress >= 1 ? 'اترك للتحديث' : 'اسحب للتحديث',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s12,
                          fontWeight: FontWeight.w700,
                          color: AnivioColour.faint,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Positioned(
            bottom: 108,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: AnimatedOpacity(
                  opacity: _toast ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AnivioColour.panel,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: AnivioColour.accent.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Text(
                      _toastOk
                          ? 'تم التحديث'
                          : 'تعذّر التحديث — جرّب مرة ثانية',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s13,
                        fontWeight: FontWeight.w800,
                        color: AnivioColour.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
