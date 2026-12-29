import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;

import 'package:flutter/widgets.dart';

import 'anivio_ambient.dart';
import '../glass/native_glass.dart' show nativeGlassActive, nativeViewsShow;
import 'anivio_palette.dart' show anivioLightMode;

/// The one page transition: 380ms slide/fade (320ms reverse,
/// shortened from .6s in the native-glass ghosting fix) over the
/// iOS edge swipe-back gesture (CupertinoPageRoute), used for
/// every pushed screen.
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
        // No parallax: Cupertino's secondary slide moved the page
        // underneath (home) at 1/3 speed while the top page slid,
        // so BOTH pages' native glass views were transforming at
        // once and hybrid composition tore/duplicated them on the
        // back swipe (details -> home, Hamza 2026-12-27). The page
        // underneath now stays exactly still; only the top page
        // slides, one moving rendering, native glass kept.
        kAlwaysDismissedAnimation,
        Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: anivioLightMode
                  ? const Color(0xFFF6F3EE)
                  : const Color(0xFF050505),
            ),
            // Ambient petals freeze while a transition runs: both
            // pages repainting their living background every frame
            // under the slide starved the compositor and tore.
            _TransitionTickerFreeze(
              animation: animation,
              secondaryAnimation: secondaryAnimation,
              child: const AnivioAmbient(),
            ),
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
              // Own layer: the slide moves the cached page instead
              // of repainting it per frame.
              child: RepaintBoundary(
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
            ),
          ],
        ),
      ),
    );
  }
}

/// Pass-through (2026-12-27, Hamza video): route gate hid native
/// views during push/pop and icon-only placeholders (Home search/
/// bell) are empty, so they vanished; gate count could also leak
/// on pop because secondaryAnimation identity changes with no
/// didUpdateWidget re-subscribe. Native views slide with Flutter's
/// layer tree (hybrid composition, proven by scroll-gate removal):
/// exactly one rendering, icons never disappear, no hero ghost.
class AnivioTransitionNativeGate extends StatelessWidget {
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
  Widget build(BuildContext context) => child;
}

/// Pass-through (2026-12-27): scroll gates swapped native controls
/// for drawn stand-ins that look different (icons lost, tabs split),
/// so every scroll read as duplication in ALL lists. Native views
/// scroll with the content; exactly one rendering at any frame.
class AnivioScrollNativeGate extends StatelessWidget {
  const AnivioScrollNativeGate({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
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
    // No native hide on tab switch: with native glass the build
    // below is instant, and hiding painted one stand-in frame.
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
    // Under native Apple glass the press scale is already 1, so
    // skip AnimatedScale entirely: its Transform layer composites
    // under native platform views on iOS (floating Mia in her
    // outfit vanished behind the hero poster, Hamza).
    Widget child = nativeGlassActive
        ? widget.child
        : AnimatedScale(
            scale: _down ? widget.scale : 1,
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

/// Freezes tickers (ambient petals) while a route transition runs,
/// so the slide gets the whole frame budget; they resume the frame
/// it settles. The child is passed through cached — only the
/// TickerMode flag flips, nothing rebuilds per frame.
class _TransitionTickerFreeze extends StatelessWidget {
  const _TransitionTickerFreeze({
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });
  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([animation, secondaryAnimation]),
      builder: (context, child) => TickerMode(
        enabled:
            animation.status == AnimationStatus.completed &&
            secondaryAnimation.status == AnimationStatus.dismissed,
        child: child!,
      ),
      child: child,
    );
  }
}
