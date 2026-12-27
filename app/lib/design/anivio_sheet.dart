import 'dart:ui' show ImageFilter;

import 'package:flutter/physics.dart'
    show SpringDescription, SpringSimulation, Tolerance;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, MaterialType, Theme;

import '../glass/app_glass.dart' show liquidGlassN;
import '../glass/native_glass.dart'
    show NativeGlassBackground, nativeGlassActive;

/// A sheet body's fill, glass-aware: Liquid Glass on, the approved
/// opaque fill goes translucent so [AnivioSheetGlass]'s backdrop blur
/// shows through it (the sheet reads as glass, its text stays full
/// strength — fading the whole sheet with Opacity washed the labels
/// and native controls inside ignored it anyway). Glass off: the
/// fill is returned untouched, the approved opaque sheet.
Color anivioSheetFill(Color opaque) {
  if (!liquidGlassN.value) return opaque;
  final light = opaque.computeLuminance() > 0.5;
  // 0.60 let buttons/tabs behind read through the rating sheet
  // (Hamza); glass sheen stays, content behind no longer legible.
  return opaque.withValues(alpha: light ? 0.94 : 0.96);
}

/// The glass material behind one sheet body: backdrop blur of the app
/// behind the sheet, a translucent tint, top sheen and rim. Pair with
/// [anivioSheetFill] on the body's own decoration — blur behind an
/// opaque fill is invisible, which is why sheets read as slabs.
/// Glass off: [child] untouched.
class AnivioSheetGlass extends StatelessWidget {
  const AnivioSheetGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.vertical(top: Radius.circular(28)),
    this.forceDark = false,
  });
  final Widget child;
  final BorderRadius borderRadius;

  /// Always-dark sheet bodies (reader) pin the dark glass whatever
  /// the app theme is.
  final bool forceDark;
  @override
  Widget build(BuildContext context) {
    final dark = forceDark || Theme.of(context).brightness == Brightness.dark;
    return ValueListenableBuilder<bool>(
      valueListenable: liquidGlassN,
      builder: (context, glassOn, child) => glassOn && !nativeGlassActive
          ? Stack(
              children: [
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: borderRadius,
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 42, sigmaY: 42),
                      child: ColoredBox(
                        color: dark
                            ? const Color(0x14FFFFFF)
                            : const Color(0x33FFFFFF),
                      ),
                    ),
                  ),
                ),
                child!,
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: borderRadius,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: dark
                              ? const [Color(0x1FFFFFFF), Color(0x00FFFFFF)]
                              : const [Color(0x40FFFFFF), Color(0x00FFFFFF)],
                          stops: const [0, 0.35],
                        ),
                        border: Border(
                          top: BorderSide(
                            color: dark
                                ? const Color(0x59FFFFFF)
                                : const Color(0x2E000000),
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            )
          : glassOn && nativeGlassActive
          ? NativeGlassBackground(
              radius: 28,
              forceDark: forceDark,
              fallback: child!,
              child: child,
            )
          : child!,
      child: child,
    );
  }
}

/// How many modal bottom sheets are open right now, app-wide.
///
/// The capsule bar and Mia are shell chrome drawn over the Navigator
/// (see new_shell.dart), so a sheet built inside a screen — which is
/// how every sheet in this app is built; there is no
/// showModalBottomSheet anywhere — renders underneath them and its
/// lower options sit hidden behind the bar. The shell listens to this
/// count and slides the chrome away while any sheet is open, so the
/// sheet is the topmost thing on screen and every option is reachable.
final ValueNotifier<int> anivioOpenSheetCount = ValueNotifier<int>(0);

/// True while episode/chapter multi-select is active: Mia and the
/// bottom bar hide (Hamza), the selection panel sits at the bottom
/// edge instead of floating over rows/Mia.
final ValueNotifier<bool> anivioSelectionMode = ValueNotifier<bool>(false);

/// Reports selection mode to the shell while mounted.
class AnivioSelectionGate extends StatefulWidget {
  const AnivioSelectionGate({super.key, required this.child});
  final Widget child;
  @override
  State<AnivioSelectionGate> createState() => _AnivioSelectionGateState();
}

class _AnivioSelectionGateState extends State<AnivioSelectionGate> {
  bool _disposed = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) anivioSelectionMode.value = true;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      anivioSelectionMode.value = false;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Extra bottom lift for floating Mia while a compact bar sits above
/// the capsule (chapter multi-select, approved preview): Mia rises
/// above that bar instead of covering it. 0 = her usual spot.
final ValueNotifier<double> anivioMiaLift = ValueNotifier<double>(0);

/// While mounted, lifts floating Mia by [lift] logical px.
class AnivioMiaLift extends StatefulWidget {
  const AnivioMiaLift({super.key, required this.lift, required this.child});
  final double lift;
  final Widget child;
  @override
  State<AnivioMiaLift> createState() => _AnivioMiaLiftState();
}

class _AnivioMiaLiftState extends State<AnivioMiaLift> {
  bool _disposed = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) anivioMiaLift.value = widget.lift;
    });
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (anivioMiaLift.value == widget.lift) anivioMiaLift.value = 0;
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Dismiss callbacks of the sheets currently open, innermost last.
///
/// Sheets are built inside their screens, not as routes, so the
/// Android back gesture cannot reach them through the Navigator:
/// the shell asks here first and closes the top sheet instead of
/// popping the screen under it (or exiting the app).
final List<void Function()> _sheetDismissStack = [];

/// Closes the innermost open sheet, if any. True when one closed.
bool anivioDismissTopSheet() {
  if (_sheetDismissStack.isEmpty) return false;
  _sheetDismissStack.last();
  return true;
}

/// Animated close for the sheet a descendant sits in: option taps
/// inside a sheet call this instead of removing the sheet / popping
/// its route directly, so the sheet slides away (scrim fading with
/// it) and only then is [AnivioSheetDrag.onDismiss] called. Removing
/// a sheet in the same frame as the tap was the weird exit Hamza
/// filmed on the library-status sheet (2026-12-27): the sheet
/// vanished or faded in place while the scrim lingered behind it.
class AnivioSheetScope extends InheritedWidget {
  const AnivioSheetScope({
    super.key,
    required this.close,
    required super.child,
  });

  final Future<void> Function() close;

  @override
  bool updateShouldNotify(AnivioSheetScope old) => close != old.close;
}

/// Slides the enclosing sheet away, then dismisses it. False when
/// [context] is not inside a sheet (nothing was closed).
Future<bool> anivioCloseSheet(BuildContext context) async {
  final scope = context.getInheritedWidgetOfExactType<AnivioSheetScope>();
  if (scope == null) return false;
  await scope.close();
  return true;
}

/// Wraps one open bottom sheet (or the search voice overlay, which has
/// the same bottom-anchored cancel control) and reports it to
/// [anivioOpenSheetCount] for as long as it is mounted. Mounting is
/// the signal, so closing the sheet, popping its route, or switching
/// away all release the chrome with no per-screen bookkeeping.
///
/// The count changes after the frame: a sheet mounts while its screen
/// is rebuilding, and notifying the shell synchronously would call
/// setState during build. One frame later the chrome starts its usual
/// 300ms slide/fade, and it ignores pointers from that moment, so
/// sheet options are tappable even while it is still sliding away.
class AnivioSheetChromeGate extends StatefulWidget {
  const AnivioSheetChromeGate({super.key, required this.child, this.onDismiss});

  final Widget child;

  /// How the Android back gesture closes this sheet, when it is not
  /// a route the Navigator can pop (dialog-route sheets leave this
  /// null: back pops their route instead).
  final void Function()? onDismiss;

  @override
  State<AnivioSheetChromeGate> createState() => _AnivioSheetChromeGateState();
}

class _AnivioSheetChromeGateState extends State<AnivioSheetChromeGate> {
  bool _counted = false;
  bool _disposed = false;

  void _dismiss() => widget.onDismiss?.call();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Opened and closed within one frame: never counted, nothing to
      // release.
      if (_disposed) return;
      _counted = true;
      anivioOpenSheetCount.value++;
      if (widget.onDismiss != null) _sheetDismissStack.add(_dismiss);
    });
  }

  @override
  void dispose() {
    _disposed = true;
    if (_counted) {
      _counted = false;
      _sheetDismissStack.remove(_dismiss);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        anivioOpenSheetCount.value--;
      });
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Drag distance (logical px) past which a sheet dismisses instead of
/// springing back, and the downward fling velocity that dismisses at
/// any distance. Shared by every sheet so the gesture feels the same
/// app-wide.
const double anivioSheetDismissDistance = 96;
const double anivioSheetDismissVelocity = 650;

/// The dismissible body of a bottom sheet: drag down and it follows
/// the finger; release past [anivioSheetDismissDistance] (or fling
/// down) and it slides away and calls [onDismiss]; release short of
/// that and it springs back. Simple motion only — a short ease, no
/// bounce, pulse, or grow.
///
/// The drag works from anywhere on the sheet surface — handle,
/// header, body, buttons, fields — via a pointer [Listener] that
/// never joins the gesture arena (taps/fields/switches/sliders are
/// untouched). It engages on a downward drag while any inner
/// vertical scrollable is at its top; a mid-list scroll still
/// scrolls the list.
///
/// [confirmDismiss] may veto a dismissal (return false): the sheet
/// springs back and stays open. Sheets whose fields keep their draft
/// in the screen's controllers do not need it — closing and
/// reopening shows the draft again, so nothing typed is lost.
class AnivioSheetDrag extends StatefulWidget {
  const AnivioSheetDrag({
    super.key,
    required this.onDismiss,
    required this.child,
    this.confirmDismiss,
    this.onOffsetChanged,
    this.forceDark = false,
  });

  final VoidCallback onDismiss;
  final Future<bool> Function()? confirmDismiss;
  final Widget child;

  /// Forwarded to [AnivioSheetGlass] (always-dark sheet bodies).
  final bool forceDark;

  /// Reports how visible the sheet is, 0 (fully below the edge) to
  /// 1 (at rest), through entrance, drag and exit alike, so a
  /// surrounding scrim fades exactly with the sheet — never snapping
  /// off after it, never lingering behind it.
  final ValueChanged<double>? onOffsetChanged;

  @override
  State<AnivioSheetDrag> createState() => _AnivioSheetDragState();
}

class _AnivioSheetDragState extends State<AnivioSheetDrag>
    with TickerProviderStateMixin {
  /// Drag/spring offset in px. A notifier, not setState: every drag
  /// frame used to rebuild the whole sheet subtree (and, through
  /// onOffsetChanged, the layer + scrim too) — the rise/drag
  /// stutter Hamza reported on Mia settings (2026-12-27). Now only
  /// the transform and the scrim colour listen.
  final ValueNotifier<double> _offsetN = ValueNotifier<double>(0);
  double get _offset => _offsetN.value;
  bool _settling = false;
  final GlobalKey _bodyKey = GlobalKey();
  late final AnimationController _anim = AnimationController.unbounded(
    vsync: this,
  );

  /// Entrance: fraction of the sheet's own height still below the
  /// edge, 1 -> 0 over 340ms easeOutCubic (no bounce, exact
  /// landing — a spring's asymptotic tail kept drifting pixels
  /// past 350ms).
  /// A fraction, never a measured pixel distance: the measured
  /// height changed mid-flight (480 fallback, then the real height)
  /// and the rise distance jumped between frames, tearing the sheet
  /// as it rose; and the fixed 180px start that replaced it popped
  /// a tall sheet in already 60% visible (Hamza, 2026-12-27). The
  /// fraction always starts exactly one sheet-height down, whatever
  /// the sheet measures, with no measurement at all.
  late final AnimationController _enter = AnimationController.unbounded(
    vsync: this,
    value: 1,
  );

  bool get _animationsOff => WidgetsBinding
      .instance
      .platformDispatcher
      .accessibilityFeatures
      .disableAnimations;

  @override
  void initState() {
    super.initState();
    _enter.addListener(_reportVisibility);
    if (_animationsOff) {
      _enter.value = 0;
    } else {
      _enter.animateTo(
        0,
        duration: const Duration(milliseconds: 340),
        curve: Curves.easeOutCubic,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reportVisibility();
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    _enter.dispose();
    _offsetN.dispose();
    super.dispose();
  }

  void _setOffset(double value) {
    final next = value < 0 ? 0.0 : value;
    if (next == _offset) return;
    _offsetN.value = next;
    _reportVisibility();
  }

  void _reportVisibility() {
    final height = _sheetHeight;
    final hidden = _offset + _enter.value * height;
    widget.onOffsetChanged?.call((1 - hidden / height).clamp(0.0, 1.0));
  }

  double get _sheetHeight {
    final box = _bodyKey.currentContext?.findRenderObject() as RenderBox?;
    final h = box?.size.height ?? 0;
    return h > 0 ? h : 480;
  }

  /// Velocity-aware spring settle: the sheet keeps the finger's speed
  /// and decelerates into place instead of snapping over a fixed
  /// duration (device feedback 2026-12-15: dismissal felt abrupt
  /// against the app's smoothness). Near-critically damped — no bounce.
  Future<void> _springTo(double target, double velocity) async {
    final sim = SpringSimulation(
      const SpringDescription(mass: 1, stiffness: 700, damping: 53),
      _offset,
      target,
      velocity,
      // 1.5px is invisible; a tighter tolerance kept the sheet
      // (and its scrim, blocking taps) alive ~0.7s in the spring's
      // asymptotic tail long after it had left the screen.
      tolerance: const Tolerance(distance: 1.5, velocity: 15),
    );
    void tick() => _setOffset(_anim.value);
    _anim.addListener(tick);
    try {
      await _anim.animateWith(sim);
    } finally {
      _anim.removeListener(tick);
    }
    _setOffset(target);
  }

  Future<void> dismissAnimated([double velocity = 0]) async {
    if (_settling) return;
    _settling = true;
    final confirm = widget.confirmDismiss;
    if (confirm != null && !await confirm()) {
      _settling = false;
      await _springTo(0, velocity);
      return;
    }
    if (!mounted) return;
    if (_animationsOff) {
      widget.onDismiss();
      return;
    }
    // Dismissed mid-entrance: fold the rise still remaining into
    // the drag offset so the sheet leaves from exactly where it is,
    // with no jump when the entrance stops.
    if (_enter.value > 0) {
      final remaining = _enter.value * _sheetHeight;
      _enter.stop();
      _enter.value = 0;
      _setOffset(_offset + remaining);
    }
    // A slow drag past the threshold still leaves gently, never
    // snaps; the extra 16px clears the sheet's shadow/margin so
    // nothing of it is left peeking when onDismiss removes it.
    await _springTo(_sheetHeight + 16, velocity < 700 ? 700 : velocity);
    if (mounted) widget.onDismiss();
  }

  Future<void> _springBack(double velocity) async {
    if (_settling || _offset == 0) return;
    _settling = true;
    await _springTo(0, velocity);
    _settling = false;
  }

  void _release(double velocity) {
    if (_offset > anivioSheetDismissDistance ||
        velocity > anivioSheetDismissVelocity) {
      dismissAnimated(velocity);
    } else {
      _springBack(velocity);
    }
  }

  // Drag-from-anywhere (user 2026-12-15: «خلي السحب من اي مكان يغلق
  // اي ورقة»): a Listener observes the pointer without joining the
  // gesture arena, so taps, text fields, switches and sliders keep
  // working exactly as before. The sheet engages only on a real
  // downward drag while any inner vertical scrollable is at its top
  // (or reaches its top mid-gesture); scrolling content down from
  // mid-list still scrolls the list, never the sheet.
  int? _pointer;
  double _startY = 0;
  double _startX = 0;
  double _lastY = 0;
  double _engageBaseY = 0;
  double? _topReachedY;
  bool _engaged = false;
  bool _scrollAtTop = true;
  final List<(Duration, double)> _samples = [];

  bool _onScrollNotification(ScrollNotification n) {
    if (n.metrics.axis != Axis.vertical) return false;
    final atTop = n.metrics.pixels <= n.metrics.minScrollExtent + 0.5;
    if (atTop && !_scrollAtTop && _pointer != null && !_engaged) {
      _topReachedY = _lastY;
    }
    _scrollAtTop = atTop;
    return false;
  }

  void _pointerDown(PointerDownEvent e) {
    if (_settling || _pointer != null) return;
    _pointer = e.pointer;
    _startY = _lastY = e.position.dy;
    _startX = e.position.dx;
    _topReachedY = null;
    _engaged = false;
    _samples
      ..clear()
      ..add((e.timeStamp, e.position.dy));
  }

  void _pointerMove(PointerMoveEvent e) {
    if (e.pointer != _pointer || _settling) return;
    _lastY = e.position.dy;
    _samples.add((e.timeStamp, e.position.dy));
    if (_samples.length > 8) _samples.removeAt(0);
    if (!_engaged) {
      if (!_scrollAtTop) return;
      final base = _topReachedY ?? _startY;
      // Downward-dominant only: a sideways swipe (chip rows, sliders,
      // text selection) that drifts down must not become a dismissal.
      if (e.position.dy - base > 12 &&
          e.position.dy - base > (e.position.dx - _startX).abs()) {
        _engaged = true;
        _engageBaseY = base + 12;
      } else {
        return;
      }
    }
    _setOffset(e.position.dy - _engageBaseY);
  }

  double get _velocity {
    if (_samples.length < 2) return 0;
    final (t0, y0) = _samples.first;
    final (t1, y1) = _samples.last;
    final dt = (t1 - t0).inMicroseconds / 1e6;
    return dt <= 0 ? 0 : (y1 - y0) / dt;
  }

  void _pointerUp(PointerEvent e) {
    if (e.pointer != _pointer) return;
    final engaged = _engaged;
    final velocity = _velocity;
    _pointer = null;
    _engaged = false;
    if (engaged && !_settling) _release(velocity);
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScrollNotification,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: _pointerUp,
        onPointerCancel: _pointerUp,
        child: AnimatedBuilder(
          animation: Listenable.merge([_enter, _offsetN]),
          builder: (context, child) {
            // Translate only, NO opacity: opacity over the sheet's
            // BackdropFilter + native platform views painted a lagging
            // rectangular band / duplicated content while dragging
            // (remove + library-status sheets, Hamza 2026-12-27).
            // Hybrid composition moves native views with the
            // transform exactly; nothing is hidden or swapped.
            return Transform.translate(
              offset: Offset(0, _offsetN.value),
              child: FractionalTranslation(
                translation: Offset(0, _enter.value),
                child: child,
              ),
            );
          },
          // The sheet body paints once into its own layer; rising /
          // dragging then moves the layer instead of repainting the
          // whole body (native glass controls included) per frame.
          child: RepaintBoundary(
            child: KeyedSubtree(
              key: _bodyKey,
              // Liquid Glass on: every sheet (layer and dialog-route
              // alike, they all pass through here) gets the glass
              // material behind its body; bodies paint anivioSheetFill
              // so the blur shows through. Off: untouched.
              child: AnivioSheetScope(
                close: dismissAnimated,
                child: AnivioSheetGlass(
                  forceDark: widget.forceDark,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps the focused field inside a sheet visible while the keyboard
/// rises. There is no Scaffold anywhere in this app, so nothing
/// resizes for the keyboard by itself: the sheet is lifted by the
/// keyboard inset (see [AnivioSheetLayer] and the few sheets built
/// outside it), which shrinks the sheet's scroll viewport from below.
/// The framework does not re-scroll the caret when the inset changes,
/// so a field near the sheet's bottom would end up clipped below the
/// fold — the create-room sheet's fields vanished that way. On every
/// inset increase this scrolls the nearest scrollable just enough to
/// bring the focused field back above the fold, with a small margin;
/// a field already visible does not move, so nothing jumps.
class AnivioSheetKeyboardReveal extends StatefulWidget {
  const AnivioSheetKeyboardReveal({super.key, required this.child});

  final Widget child;

  @override
  State<AnivioSheetKeyboardReveal> createState() =>
      _AnivioSheetKeyboardRevealState();
}

class _AnivioSheetKeyboardRevealState extends State<AnivioSheetKeyboardReveal> {
  double _lastInset = 0;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (inset > _lastInset) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
    _lastInset = inset;
    return widget.child;
  }

  void _reveal() {
    if (!mounted) return;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return;
    // Only fields inside this sheet: a field on the screen behind it
    // must not scroll the sheet.
    if (focusContext
            .findAncestorStateOfType<_AnivioSheetKeyboardRevealState>() !=
        this) {
      return;
    }
    final scrollable = Scrollable.maybeOf(focusContext);
    if (scrollable == null) return;
    final position = scrollable.position;
    if (position.axis != Axis.vertical || !position.hasContentDimensions) {
      return;
    }
    final viewport = scrollable.context.findRenderObject() as RenderBox?;
    final field = focusContext.findRenderObject() as RenderBox?;
    if (viewport == null || field == null || !field.hasSize) return;
    final viewportRect = viewport.localToGlobal(Offset.zero) & viewport.size;
    final fieldRect = field.localToGlobal(Offset.zero) & field.size;
    const margin = 24.0;
    var target = position.pixels;
    if (fieldRect.bottom + margin > viewportRect.bottom) {
      target += fieldRect.bottom + margin - viewportRect.bottom;
    } else if (fieldRect.top - margin < viewportRect.top) {
      target -= viewportRect.top - (fieldRect.top - margin);
    } else {
      return;
    }
    position.jumpTo(
      target.clamp(position.minScrollExtent, position.maxScrollExtent),
    );
  }
}

/// One whole bottom-sheet layer: scrim + sheet, dismissible the same
/// way everywhere — tap the empty area, or drag the sheet down (see
/// [AnivioSheetDrag]). Includes [AnivioSheetChromeGate], so the
/// capsule bar and Mia hide while it is open.
///
/// The sheet is anchored to the bottom edge at full width; a sheet
/// that wants side/bottom insets keeps its own margin inside
/// [child], exactly as it did inside its old Align/Positioned.
///
/// Keyboard: the sheet sits on top of the keyboard (its bottom edge
/// is the keyboard inset, which animates frame by frame, so the sheet
/// rides up with it) and its height is capped to the space left above
/// the keyboard, so a tall sheet scrolls instead of sliding under the
/// notch. Sheets must not add the keyboard inset to their own bottom
/// padding on top of this — that double-counts and floats the sheet.
/// [AnivioSheetKeyboardReveal] keeps the focused field in view.
class AnivioSheetLayer extends StatefulWidget {
  const AnivioSheetLayer({
    super.key,
    required this.onDismiss,
    required this.child,
    this.scrimColor = const Color(0x9E000000),
    this.scrimBlur = false,
    this.confirmDismiss,
    this.forceDark = false,
  });

  final VoidCallback onDismiss;
  final Future<bool> Function()? confirmDismiss;
  final Widget child;

  /// The dim behind the sheet; fades as the sheet is dragged away.
  final Color scrimColor;

  /// The reference's 3px backdrop blur over the scrim, where the
  /// screen's sheet already had it.
  final bool scrimBlur;

  /// Always-dark sheet bodies (reader) pin the dark glass whatever
  /// the app theme is.
  final bool forceDark;

  @override
  State<AnivioSheetLayer> createState() => _AnivioSheetLayerState();
}

class _AnivioSheetLayerState extends State<AnivioSheetLayer> {
  /// Sheet visibility (0..1) for the scrim fade, reported by the
  /// drag through entrance, drag and exit. A notifier so a frame
  /// repaints only the scrim colour, never the sheet subtree. The
  /// scrim has no animation of its own: it is a pure function of
  /// where the sheet is, so the two can never drift apart — the
  /// old fixed-480px fade left the scrim lingering after a short
  /// sheet was gone and cut it early under a tall one.
  final ValueNotifier<double> _visibilityN = ValueNotifier<double>(0);
  final GlobalKey<_AnivioSheetDragState> _dragKey = GlobalKey();

  @override
  void dispose() {
    _visibilityN.dispose();
    super.dispose();
  }

  Future<void> _scrimTap() async {
    // Same spring dismissal as a drag — never an instant vanish.
    await _dragKey.currentState?.dismissAnimated();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    // Space above the keyboard, keeping clear of the notch while the
    // keyboard is up. Without a keyboard the cap is the full height,
    // exactly as before.
    final maxSheetHeight =
        media.size.height -
        keyboard -
        (keyboard > 0 ? media.viewPadding.top + 12 : 0);
    final scrim = ValueListenableBuilder<double>(
      valueListenable: _visibilityN,
      builder: (context, visibility, _) => ColoredBox(
        color: widget.scrimColor.withValues(
          alpha:
              widget.scrimColor.a * Curves.easeOutCubic.transform(visibility),
        ),
      ),
    );
    // Transparent Material + decoration-free default text style: a
    // sheet mounted outside a Material (a dialog route on the root
    // Navigator is the known case) otherwise inherits the framework's
    // fallback text style — yellow underlines under every label.
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle.merge(
        style: const TextStyle(decoration: TextDecoration.none),
        child: AnivioSheetChromeGate(
          onDismiss: _scrimTap,
          child: Stack(
            children: [
              Positioned.fill(
                child: Semantics(
                  button: true,
                  label: 'إغلاق',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _scrimTap,
                    child: widget.scrimBlur && !nativeGlassActive
                        ? ClipRect(
                            child: BackdropFilter(
                              filter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                              child: scrim,
                            ),
                          )
                        : scrim,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: keyboard,
                child: AnivioSheetDrag(
                  key: _dragKey,
                  forceDark: widget.forceDark,
                  onDismiss: widget.onDismiss,
                  confirmDismiss: widget.confirmDismiss,
                  onOffsetChanged: (v) => _visibilityN.value = v,
                  child: AnivioSheetKeyboardReveal(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: maxSheetHeight < 0 ? 0 : maxSheetHeight,
                      ),
                      child: widget.child,
                    ),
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

/// Whole-app keyboard reveal (device defect 2026-12-23: keyboard
/// covered the forgot-password email field; same class everywhere).
/// No Scaffold/resize anywhere in the app, so on every keyboard
/// inset increase this scrolls the focused field's nearest
/// scrollable just enough to bring the field — plus room for the
/// action button under it — above the keyboard. Fields already
/// visible (search header, Mia composer, lifted sheets) do not
/// move, so nothing jumps and nothing double-lifts.
class AnivioKeyboardReveal extends StatefulWidget {
  const AnivioKeyboardReveal({super.key, required this.child});
  final Widget child;
  @override
  State<AnivioKeyboardReveal> createState() => _AnivioKeyboardRevealState();
}

class _AnivioKeyboardRevealState extends State<AnivioKeyboardReveal> {
  double _lastInset = 0;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    if (inset > _lastInset) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal(inset));
    }
    _lastInset = inset;
    return widget.child;
  }

  void _reveal(double inset) {
    if (!mounted) return;
    final focusContext = FocusManager.instance.primaryFocus?.context;
    if (focusContext == null) return;
    final scrollable = Scrollable.maybeOf(focusContext);
    if (scrollable == null) return;
    final position = scrollable.position;
    if (position.axis != Axis.vertical || !position.hasContentDimensions) {
      return;
    }
    final field = focusContext.findRenderObject() as RenderBox?;
    if (field == null || !field.hasSize) return;
    final fieldRect = field.localToGlobal(Offset.zero) & field.size;
    final visibleBottom = MediaQuery.of(context).size.height - inset;
    // Field + the button under it (forgot-password send, login…).
    const margin = 96.0;
    if (fieldRect.bottom + margin <= visibleBottom) return;
    final target = (position.pixels + fieldRect.bottom + margin - visibleBottom)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target == position.pixels) return;
    position.animateTo(
      target,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
    );
  }
}
