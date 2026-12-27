import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'dart:async' show Timer;

import 'package:flutter/widgets.dart';

import 'anivio_ambient.dart';
import '../glass/native_glass.dart'
    show nativeGlassActive, nativeViewsHide, nativeViewsShow;
import 'anivio_palette.dart' show anivioLightMode;

/// The one page transition: approved whole-app animation overlay
/// entrance (.6s fade + gentle rise) over the iOS edge swipe-back
/// gesture (CupertinoPageRoute), used for every pushed screen.
/// Simple motion only: no pulse, no enlargement.
class AnivioPageRoute<T> extends CupertinoPageRoute<T> {
  AnivioPageRoute({
    required super.builder,
    super.settings,
    super.fullscreenDialog,
  });

  @override
  Duration get transitionDuration => const Duration(milliseconds: 380);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 320);

  /// Every page paints its own opaque background + living ambient,
  /// and only the content fades. Fading the whole transparent page
  /// (2026-12-23 device bug) double-exposed both screens for ~1s:
  /// duplicated titles/buttons, unreadable. Now the incoming page
  /// covers the outgoing one from the first frame, its content
  /// fades in over its own ambient, and the Cupertino slide + edge
  /// swipe stay. Both directions (pop reveals by sliding away).
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return ClipRect(
      child: super.buildTransitions(
        context,
        animation,
        secondaryAnimation,
        Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: anivioLightMode
                  ? const Color(0xFFF6F3EE)
                  : const Color(0xFF050505),
            ),
            const AnivioAmbient(),
            // Native platform views (Apple glass buttons/segmented)
            // do not composite under Flutter opacity: fading the
            // page left them at full strength over the outgoing
            // screen — duplicated titles/buttons on details entry
            // (2026-12-26 device video). With native glass on, the
            // Cupertino slide alone carries the transition.
            // While either animation runs, native platform views
            // app-wide swap to drawn placeholders (NativeViewGate):
            // they composite above Flutter's slide/fade and ghosted
            // over the incoming page on every screen. The gate
            // releases the frame the transition settles.
            AnivioTransitionNativeGate(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              child: nativeGlassActive
                  ? child
                  : FadeTransition(
                      opacity: CurvedAnimation(
                        parent: animation,
                        curve: Curves.easeOut,
                      ),
                      child: child,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Holds native platform views hidden while a route transition
/// (push, pop, or being covered by the next route) is animating.
/// Also wraps the two dialog-route sheets (library status, subtitle
/// addon review), whose fade would ghost the native controls under
/// and inside them the same way a page slide did.
class AnivioTransitionNativeGate extends StatefulWidget {
  const AnivioTransitionNativeGate({
    super.key,
    required this.animation,
    this.secondaryAnimation,
    required this.child,
  });
  final Animation<double> animation;
  final Animation<double>? secondaryAnimation;
  final Widget child;
  @override
  State<AnivioTransitionNativeGate> createState() =>
      _AnivioTransitionNativeGateState();
}

class _AnivioTransitionNativeGateState
    extends State<AnivioTransitionNativeGate> {
  bool _held = false;
  bool get _animating =>
      widget.animation.status == AnimationStatus.forward ||
      widget.animation.status == AnimationStatus.reverse ||
      widget.secondaryAnimation?.status == AnimationStatus.forward ||
      widget.secondaryAnimation?.status == AnimationStatus.reverse;
  void _sync() {
    final want = _animating;
    if (want == _held) return;
    _held = want;
    // Synchronous: post-frame application painted one ghost frame
    // of native views over the incoming page. Hiding is now a
    // native isHidden push, safe in the same frame.
    if (want) {
      nativeViewsHide();
    } else {
      nativeViewsShow();
    }
  }

  @override
  void initState() {
    super.initState();
    widget.animation.addStatusListener(_onStatus);
    widget.secondaryAnimation?.addStatusListener(_onStatus);
    _sync();
  }

  void _onStatus(AnimationStatus _) => _sync();

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    widget.secondaryAnimation?.removeStatusListener(_onStatus);
    if (_held) {
      _held = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => nativeViewsShow());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Holds native platform views as drawn placeholders while the
/// wrapped scrollable is actively scrolling: platform views lag
/// Flutter scroll transforms by a frame and ghost/duplicate the
/// header (Hamza's details scroll). Released on scroll end, so
/// native controls are real at rest.
class AnivioScrollNativeGate extends StatefulWidget {
  const AnivioScrollNativeGate({super.key, required this.child});
  final Widget child;
  @override
  State<AnivioScrollNativeGate> createState() => _AnivioScrollNativeGateState();
}

class _AnivioScrollNativeGateState extends State<AnivioScrollNativeGate> {
  bool _held = false;
  bool _applied = false;
  Timer? _idle;

  void _set(bool want) {
    if (want == _held) return;
    _held = want;
    if (_held && !_applied) {
      _applied = true;
      nativeViewsHide();
    } else if (!_held && _applied) {
      _applied = false;
      nativeViewsShow();
    }
  }

  @override
  void dispose() {
    _idle?.cancel();
    if (_held && _applied) {
      _held = false;
      _applied = false;
      nativeViewsShow();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // Hold through momentum: every update (incl. ballistic)
        // cancels the idle release; release only 300ms after the
        // last update AND scroll end, synchronously, no post-frame.
        if (n is ScrollStartNotification || n is ScrollUpdateNotification) {
          _idle?.cancel();
          _set(true);
        } else if (n is ScrollEndNotification) {
          _idle?.cancel();
          _idle = Timer(const Duration(milliseconds: 300), () => _set(false));
        }
        return false;
      },
      child: widget.child,
    );
  }
}

/// Approved animation easing cubic-bezier(.22,1,.36,1), shared by
/// every entrance/transition in the whole-app animation preview.
const anivioEase = Cubic(0.22, 1, 0.36, 1);

/// Tab-switch entrance (approved preview .screen.active): 550ms
/// crossfade + 14px gentle rise, replayed when [tab] changes. The
/// child keeps its identity (and scroll state); only opacity and
/// offset animate — compositor work, no layout per frame.
class AnivioTabTransition extends StatefulWidget {
  const AnivioTabTransition({
    super.key,
    required this.tab,
    required this.child,
  });
  final int tab;
  final Widget child;
  @override
  State<AnivioTabTransition> createState() => _AnivioTabTransitionState();
}

class _AnivioTabTransitionState extends State<AnivioTabTransition> {
  // One held hide per entrance: rapid tab taps restart the tween
  // without stacking hides, and dispose releases it — a leaked count
  // would leave every native control a placeholder forever.
  bool _held = false;
  bool _applied = false;

  void _release() {
    if (!_held) return;
    _held = false;
    if (_applied) {
      _applied = false;
      nativeViewsShow();
    }
  }

  @override
  void didUpdateWidget(AnivioTabTransition old) {
    super.didUpdateWidget(old);
    if (old.tab != widget.tab &&
        !_held &&
        !MediaQuery.disableAnimationsOf(context)) {
      // Crossfade would ghost native views over the new tab.
      _held = true;
      if (!_applied) {
        _applied = true;
        nativeViewsHide();
      }
    }
  }

  @override
  void dispose() {
    if (_held && _applied) {
      _held = false;
      _applied = false;
      WidgetsBinding.instance.addPostFrameCallback((_) => nativeViewsShow());
    } else {
      _held = false;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tab = widget.tab;
    final child = widget.child;
    if (MediaQuery.disableAnimationsOf(context) || nativeGlassActive) {
      // Opacity/transform ancestors over hybrid-composed native
      // views duplicate content while scrolling (Fruits Basket
      // details video, b2baa23). Native glass = no fade/rise.
      _release();
      return child;
    }
    return TweenAnimationBuilder<double>(
      key: ValueKey<int>(tab),
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 550),
      curve: anivioEase,
      onEnd: _release,
      builder: (context, t, child) => Opacity(
        opacity: t,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - t)),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Press feedback for any tappable surface: a short scale down while the finger
/// is on it, and a softer return when it lifts. The scale is small on purpose
/// (0.97) so it reads as the surface giving way, not as a bounce.
class AnivioPressable extends StatefulWidget {
  const AnivioPressable({
    super.key,
    required this.child,
    this.onTap,
    this.behavior = HitTestBehavior.opaque,
    this.scale = 0.97,
    this.semanticLabel,
    this.selected,
    this.toggled,
    this.expandHitTarget = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final HitTestBehavior behavior;
  final double scale;

  /// Screen-reader label. When set, the child's own semantics are
  /// excluded so the control announces once, as one button. When
  /// null, visible text inside still announces, under a button node.
  final String? semanticLabel;

  /// Selected state (tabs, chips, filters) for assistive tech.
  final bool? selected;

  /// Toggled state (switch-like controls) for assistive tech.
  final bool? toggled;

  /// Grow the hit area to at least 44x44 without changing the
  /// painted child (centred). For small icon buttons where the
  /// surrounding layout has room.
  final bool expandHitTarget;

  @override
  State<AnivioPressable> createState() => _AnivioPressableState();
}

class _AnivioPressableState extends State<AnivioPressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down == v) return;
    setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    // A Listener rather than onTapDown: the scale starts the moment the finger
    // lands, instead of waiting out the tap deadline.
    Widget child = AnimatedScale(
      scale: nativeGlassActive ? 1 : (_down ? widget.scale : 1),
      // Approved preview press: .25s ease both ways.
      duration: const Duration(milliseconds: 250),
      curve: anivioEase,
      child: widget.child,
    );
    if (widget.expandHitTarget) {
      child = ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
        child: Center(widthFactor: 1, heightFactor: 1, child: child),
      );
    }
    return Semantics(
      button: true,
      enabled: widget.onTap != null,
      label: widget.semanticLabel,
      selected: widget.selected,
      toggled: widget.toggled,
      onTap: widget.onTap,
      child: Listener(
        onPointerDown: widget.onTap == null ? null : (_) => _set(true),
        onPointerUp: widget.onTap == null ? null : (_) => _set(false),
        onPointerCancel: widget.onTap == null ? null : (_) => _set(false),
        child: GestureDetector(
          behavior: widget.behavior,
          onTap: widget.onTap,
          child: widget.semanticLabel == null
              ? child
              : ExcludeSemantics(child: child),
        ),
      ),
    );
  }
}

/// Runs an entrance the first time its child scrolls into view: fade, a short
/// rise, and whatever the builder draws with the same progress, so a row and
/// the bar inside it move together.
class AnivioReveal extends StatefulWidget {
  const AnivioReveal({
    super.key,
    required this.builder,
    this.duration = const Duration(milliseconds: 800),
    this.delay = Duration.zero,
    this.curve = anivioEase,
    this.from = const Offset(0, 16),
    this.fade = true,
  });

  /// Draws the child for progress [t] in 0..1.
  final Widget Function(BuildContext context, double t) builder;
  final Duration duration;
  final Duration delay;
  final Curve curve;

  /// Where the child starts, in logical pixels, before it settles at rest.
  final Offset from;

  /// Whether the child also fades. A bar that fills on reveal does not need it.
  final bool fade;

  @override
  State<AnivioReveal> createState() => _AnivioRevealState();
}

class _AnivioRevealState extends State<AnivioReveal>
    with SingleTickerProviderStateMixin {
  final GlobalKey _key = GlobalKey();
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  bool _started = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (nativeGlassActive) return widget.builder(context, 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_started || !mounted) return;
      final box = _key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final top = box.localToGlobal(Offset.zero).dy;
      if (top < MediaQuery.of(context).size.height - 24) {
        _started = true;
        if (widget.delay == Duration.zero) {
          _c.forward();
        } else {
          Future<void>.delayed(widget.delay, () {
            if (mounted) _c.forward();
          });
        }
      }
    });
    return KeyedSubtree(
      key: _key,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, _) {
          final t = widget.curve.transform(_c.value.clamp(0.0, 1.0));
          return Opacity(
            opacity: widget.fade ? t.clamp(0.0, 1.0) : 1,
            child: Transform.translate(
              offset: Offset(
                widget.from.dx * (1 - t),
                widget.from.dy * (1 - t),
              ),
              child: widget.builder(context, t),
            ),
          );
        },
      ),
    );
  }
}

/// Mia's gentle float (approved preview miaBob): -5px over 5.5s,
/// ease-in-out alternate. Transform only; pauses offscreen and
/// under reduced motion.
class AnivioBob extends StatefulWidget {
  const AnivioBob({super.key, required this.child});
  final Widget child;
  @override
  State<AnivioBob> createState() => _AnivioBobState();
}

class _AnivioBobState extends State<AnivioBob>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5500),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final run =
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (run && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!run) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) => Transform.translate(
        offset: Offset(0, -5 * Curves.easeInOut.transform(_c.value)),
        child: child,
      ),
      child: widget.child,
    );
  }
}
