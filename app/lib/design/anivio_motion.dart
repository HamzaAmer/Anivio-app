import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoPageRoute;
import 'package:flutter/widgets.dart';

import 'anivio_palette.dart' show anivioLightMode;

/// The one page transition: a 300ms slide with the iOS edge swipe-back
/// gesture (CupertinoPageRoute), used for every pushed screen so navigation
/// never feels instant and back is always a swipe away. Simple motion only:
/// no pulse, no enlargement.
class AnivioPageRoute<T> extends CupertinoPageRoute<T> {
  AnivioPageRoute({
    required super.builder,
    super.settings,
    super.fullscreenDialog,
  });

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 300);

  /// Opaque page background + clip: the incoming page never lets the
  /// previous page's header ghost through the top strip mid-slide
  /// (device bug 2026-12-15, home header overlapping Discover), and
  /// nothing paints outside the page bounds. Both directions.
  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // App appearance, not the phone's: a light-mode phone running
    // Anivio dark flashed a cream strip on every push (IPA #41).
    final dark = !anivioLightMode;
    return ClipRect(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: dark ? const Color(0xFF050505) : const Color(0xFFF6F3EE),
          ),
          super.buildTransitions(context, animation, secondaryAnimation, child),
        ],
      ),
    );
  }
}

/// Tab-switch entrance: a subtle 300ms fade with an 8px rise, replayed when
/// [tab] changes. The child keeps its identity (and scroll state); only its
/// opacity and offset animate.
class AnivioTabTransition extends StatelessWidget {
  const AnivioTabTransition({
    super.key,
    required this.tab,
    required this.child,
  });
  final int tab;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      key: ValueKey<int>(tab),
      tween: Tween<double>(begin: 0, end: 1),
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, t, child) => Opacity(
        opacity: 0.35 + 0.65 * t,
        child: Transform.translate(
          offset: Offset(0, 8 * (1 - t)),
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
      scale: _down ? widget.scale : 1,
      duration: Duration(milliseconds: _down ? 90 : 180),
      curve: _down ? Curves.easeOut : Curves.easeOutCubic,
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
    this.duration = const Duration(milliseconds: 420),
    this.delay = Duration.zero,
    this.curve = Curves.easeOutCubic,
    this.from = const Offset(0, 12),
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
