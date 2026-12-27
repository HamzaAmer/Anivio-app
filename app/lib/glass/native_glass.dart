import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show Factory, kIsWeb;
import 'package:flutter/gestures.dart'
    show
        HorizontalDragGestureRecognizer,
        OneSequenceGestureRecognizer,
        TapGestureRecognizer;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import 'app_glass.dart' show liquidGlassN;

/// True only on iOS 26+, where Apple's own Liquid Glass material exists.
/// Asked once, cached for the app's life; everywhere else stays false and
/// the drawn surfaces remain exactly as approved.
final ValueNotifier<bool> nativeGlassSupportedN = ValueNotifier<bool>(false);
bool _asked = false;

void ensureNativeGlassSupport() {
  if (_asked || kIsWeb || !Platform.isIOS) return;
  _asked = true;
  const MethodChannel('anivio/native-glass')
      .invokeMethod<bool>('isSupported')
      .then((v) {
        if (v == true) nativeGlassSupportedN.value = true;
      })
      .catchError((_) {});
}

/// Whether native glass should paint right now: supported device and the
/// Appearance Liquid Glass toggle on. Glass off = approved flat surfaces.
bool get nativeGlassActive => nativeGlassSupportedN.value && liquidGlassN.value;

/// >0 while a route/tab transition is animating. Native platform
/// views do not composite under Flutter opacity/transforms the way
/// drawn widgets do: during a push/pop they stayed at full strength
/// over the incoming page — duplicated titles, chips and switches
/// ghosting everywhere (Hamza's 2026-12-26 video, every screen).
/// While this is up, every native control swaps to a same-size drawn
/// placeholder; the real Apple view returns the frame the transition
/// settles. Layout never moves, nothing overlaps.
final ValueNotifier<int> nativeViewsHiddenN = ValueNotifier<int>(0);

/// Separate hold for tab/segmented switches. The segmented control
/// itself is exempt from this hold: unmounting it on every pick
/// killed Apple's lens mid-animation and its async remount painted
/// a second lens over the new tab (details tabs still overlapping,
/// Hamza 2026-12-27). Every other native view swaps to its drawn
/// placeholder until the switch settles.
final ValueNotifier<bool> nativeViewsTabHoldN = ValueNotifier<bool>(false);

void nativeViewsHide() => nativeViewsHiddenN.value++;
void nativeViewsShow() {
  if (nativeViewsHiddenN.value > 0) nativeViewsHiddenN.value--;
}

/// Registry of every mounted native view's channel. Gates hide the
/// REAL UIView (`isHidden`) instead of unmounting the platform view:
/// unmount/remount is asynchronous on iOS — the old view painted a
/// frame over the new content and the remounted lens duplicated
/// (details tabs, Hamza 2026-12-27, after three gating rounds).
/// Mounted-but-hidden views move with Flutter exactly, return the
/// same frame the gate releases, and never re-create.
class _NativeViewEntry {
  _NativeViewEntry(this.channel, {required this.exemptFromTabHold});
  final MethodChannel channel;
  final bool exemptFromTabHold;
  bool? sentHidden;
}

final Set<_NativeViewEntry> _nativeViewEntries = {};
bool _nativeGateListening = false;

bool _nativeEntryHidden(_NativeViewEntry e) =>
    nativeViewsHiddenN.value > 0 ||
    (nativeViewsTabHoldN.value && !e.exemptFromTabHold);

void _pushNativeGate() {
  for (final e in _nativeViewEntries) {
    final hidden = _nativeEntryHidden(e);
    if (e.sentHidden == hidden) continue;
    e.sentHidden = hidden;
    e.channel.invokeMethod('setHidden', hidden).catchError((_) {});
  }
}

/// Called by every native control when its platform view is created;
/// returns the unregister callback for dispose. The current gate
/// state is pushed immediately, so a view created mid-transition or
/// mid-scroll starts hidden under its placeholder, never ghosting.
VoidCallback registerNativeViewChannel(
  MethodChannel channel, {
  bool exemptFromTabHold = false,
}) {
  if (!_nativeGateListening) {
    _nativeGateListening = true;
    nativeViewsHiddenN.addListener(_pushNativeGate);
    nativeViewsTabHoldN.addListener(_pushNativeGate);
  }
  final entry = _NativeViewEntry(channel, exemptFromTabHold: exemptFromTabHold);
  _nativeViewEntries.add(entry);
  _pushNativeGate();
  return () => _nativeViewEntries.remove(entry);
}

/// Same-size drawn stand-in painted UNDER the (mounted, hidden)
/// native view while a gate is up. The child never unmounts.
class NativeViewGate extends StatelessWidget {
  const NativeViewGate({
    super.key,
    required this.child,
    this.placeholder,
    this.exemptFromTabHold = false,
  });
  final Widget child;
  final Widget? placeholder;
  final bool exemptFromTabHold;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([nativeViewsHiddenN, nativeViewsTabHoldN]),
    builder: (context, child) {
      final hidden =
          nativeViewsHiddenN.value > 0 ||
          (nativeViewsTabHoldN.value && !exemptFromTabHold);
      return Stack(
        fit: StackFit.passthrough,
        children: [
          if (hidden)
            Positioned.fill(
              child:
                  placeholder ??
                  DecoratedBox(
                    decoration: BoxDecoration(
                      // Translucent white vanishes on light; ink there.
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0x1FFFFFFF)
                          : const Color(0x1A000000),
                      borderRadius: const BorderRadius.all(Radius.circular(22)),
                    ),
                  ),
            ),
          child!,
        ],
      );
    },
    child: child,
  );
}

/// Scroll/tab gates REMOVED (Hamza's One Piece video, 2026-12-27,
/// frame-checked): the drawn stand-ins do not look like the native
/// controls — buttons lost their icons, the details tabs became
/// separate pills instead of one capsule — so every scroll visibly
/// swapped native→stand-in→native, which reads as duplication.
/// Exactly one rendering must exist at any frame: the native view
/// itself, scrolling with the content (hybrid composition moves
/// platform views with Flutter's layer tree). The hide registry
/// stays only for route/sheet transitions, where Flutter opacity
/// would otherwise leave native views at full strength.
class NativeScrollGate extends StatelessWidget {
  const NativeScrollGate({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

/// No-op: tab/segmented switches keep native views mounted and
/// visible; keep-alive tab content prevents remount ghosts.
void nativeViewsHoldBriefly([int ms = 700]) {}

/// Translucent glass background behind [child].
///
/// Why not a native platform view here: a UiKitView glassEffect cannot
/// refract the Flutter content beneath it — the platform view composites
/// as its own layer, so Apple's material sampled nothing of the app and
/// rendered as milky grey opaque pills, and a crimson tint at 0.55-0.72
/// became a solid blob covering icons/labels (Hamza's device video).
/// Flutter's BackdropFilter blurs the real app content behind the
/// surface, so the glass is genuinely transparent. Native glassEffect
/// remains only in the bottom capsule, where icons/labels/lens all live
/// inside the same native view and composite correctly.
/// When glass is inactive, [fallback] paints instead.
class NativeGlassBackground extends StatefulWidget {
  const NativeGlassBackground({
    super.key,
    required this.radius,
    required this.child,
    required this.fallback,
    this.crimsonTint = false,
    this.interactive = false,
    this.forceDark = false,
  });
  final double radius;
  final Widget child;
  final Widget fallback;
  final bool crimsonTint;
  final bool interactive;

  /// Always-dark surfaces (reader chrome/sheets, player) pin the
  /// dark glass + dark tint whatever the app theme is; their text
  /// and icons are white in both themes.
  final bool forceDark;
  @override
  State<NativeGlassBackground> createState() => _NativeGlassBackgroundState();
}

class _NativeGlassBackgroundState extends State<NativeGlassBackground> {
  MethodChannel? _channel;
  bool? _sentDark;

  /// Cached in build/didChangeDependencies: Theme.of is not legal
  /// from the platform-view-created callback that also pushes.
  bool _dark = true;

  /// Theme flip re-schemes the mounted surface over its channel —
  /// never a remount (platform-view teardown under live content is
  /// the ghost/duplicate class this file keeps avoiding).
  void _pushDark() {
    if (!mounted || _channel == null || _sentDark == _dark) return;
    _sentDark = _dark;
    _channel?.invokeMethod('setDark', _dark).catchError((_) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dark = widget.forceDark || Theme.of(context).brightness == Brightness.dark;
    _pushDark();
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ensureNativeGlassSupport();
    _dark = widget.forceDark || Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: Listenable.merge([nativeGlassSupportedN, liquidGlassN]),
      builder: (context, _) {
        if (!nativeGlassActive) return widget.fallback;
        // Original Apple glassEffect surface (Hamza 2026-12-27:
        // remove filter/backdrop glass). No BackdropFilter, no
        // drawn sheen/border over it.
        return Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: UiKitView(
                  viewType: 'anivio/native-glass-surface',
                  creationParams: <String, Object?>{
                    'radius': widget.radius,
                    'dark': _dark,
                    'crimson': widget.crimsonTint,
                    'interactive': widget.interactive,
                  },
                  creationParamsCodec: const StandardMessageCodec(),
                  onPlatformViewCreated: (id) {
                    _channel = MethodChannel('anivio/native-glass-surface/$id');
                    _sentDark = null;
                    _pushDark();
                  },
                ),
              ),
            ),
            widget.child,
          ],
        );
      },
    );
  }
}

/// Apple's own UISwitch as a platform view (iOS). Null elsewhere so the
/// caller keeps the drawn switch on Android/web.
class NativeAppleSwitch extends StatefulWidget {
  const NativeAppleSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.label,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? label;
  @override
  State<NativeAppleSwitch> createState() => _NativeAppleSwitchState();
}

class _NativeAppleSwitchState extends State<NativeAppleSwitch> {
  MethodChannel? _channel;
  VoidCallback? _unregister;
  bool _dark = true;
  @override
  void dispose() {
    _unregister?.call();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  void _push() {
    _channel
        ?.invokeMethod('setValue', <String, Object?>{
          'value': widget.value,
          'enabled': widget.onChanged != null,
          'dark': _dark,
        })
        .catchError((_) {});
  }

  @override
  void didUpdateWidget(NativeAppleSwitch old) {
    super.didUpdateWidget(old);
    _push();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dark = widget.dark || Theme.of(context).brightness == Brightness.dark;
    // Theme flip: re-scheme the mounted switch, never remount it.
    _push();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 51,
      height: 44,
      child: NativeViewGate(
        placeholder: Align(
          alignment: Alignment.center,
          child: Container(
            width: 51,
            height: 31,
            decoration: BoxDecoration(
              color: widget.value
                  ? const Color(0xFFE11D48)
                  : (Theme.of(context).brightness == Brightness.dark
                        ? const Color(0xFF3A3A3C)
                        : const Color(0xFFC9BFC6)),
              borderRadius: BorderRadius.circular(16),
            ),
          ),
        ),
        child: UiKitView(
          viewType: 'anivio/native-switch',
          creationParams: <String, Object?>{
            'value': widget.value,
            'enabled': widget.onChanged != null,
            'label': widget.label,
            'dark': widget.dark || Theme.of(context).brightness == Brightness.dark,
          },
          creationParamsCodec: const StandardMessageCodec(),
          // Claim tap+horizontal drag so Flutter's arena does not steal
          // the thumb drag: the iOS 26 Toggle lens magnifies only while
          // the native view tracks the finger (Hamza: no heavy animation).
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<TapGestureRecognizer>(() => TapGestureRecognizer()),
            Factory<HorizontalDragGestureRecognizer>(
              () => HorizontalDragGestureRecognizer(),
            ),
          },
          onPlatformViewCreated: (id) {
            _channel = MethodChannel('anivio/native-switch/$id')
              ..setMethodCallHandler((call) async {
                if (call.method == 'onChanged') {
                  widget.onChanged?.call(call.arguments == true);
                }
              });
            _unregister = registerNativeViewChannel(_channel!);
            _push();
          },
        ),
      ),
    );
  }
}

/// The state Dart pushes to the native segmented control, at creation
/// and on every change. Titles carry the count inline when there is
/// one (UISegmentedControl shows one plain title per segment);
/// reading order is the label order, with [rtl] putting the first
/// label at the right edge.
Map<String, Object?> nativeSegmentedParams({
  required List<String> labels,
  required int selected,
  required bool rtl,
  required bool dark,
  required double fontSize,
  List<String>? counts,
  List<double>? weights,
  double tintAlpha = 0.45,
  bool enabled = true,
  Set<int> disabledIndices = const {},
}) => <String, Object?>{
  'titles': [
    for (var i = 0; i < labels.length; i++)
      counts == null ? labels[i] : '${labels[i]} ${counts[i]}',
  ],
  'selected': selected,
  'rtl': rtl,
  'dark': dark,
  'fontSize': fontSize,
  'weights': weights,
  'tintAlpha': tintAlpha,
  'enabled': enabled,
  'disabled': disabledIndices.toList()..sort(),
};

/// Apple's own UISegmentedControl as a platform view: on iOS 26 the
/// system draws the Liquid Glass capsule and its sliding, magnifying
/// lens. Mounted only when [nativeGlassActive]; the drawn capsule in
/// GlassSegmented remains the fallback everywhere else. Selection is
/// synced both ways — a native tap reports `onSelect`, and every
/// Dart-side change is pushed back over the view's channel.
class NativeSegmentedControl extends StatefulWidget {
  const NativeSegmentedControl({
    super.key,
    required this.labels,
    required this.selected,
    required this.onPick,
    required this.height,
    required this.fontSize,
    this.counts,
    this.weights,
    this.tintAlpha = 0.45,
    this.enabled = true,
    this.disabledIndices = const {},
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onPick;
  final double height;
  final double fontSize;
  final List<String>? counts;

  /// Flex-grow per segment, as in the approved preview (the wide
  /// «الشخصيات والطاقم» tab grows 1.55). Null keeps equal segments.
  final List<double>? weights;
  final double tintAlpha;

  /// Whole control off (subtitle size while subtitles are hidden) and
  /// individual segments off (720p/1080p under data saver): the
  /// system dims them; Dart also refuses their onSelect.
  final bool enabled;
  final Set<int> disabledIndices;

  @override
  State<NativeSegmentedControl> createState() => _NativeSegmentedControlState();
}

class _NativeSegmentedControlState extends State<NativeSegmentedControl> {
  MethodChannel? _channel;
  VoidCallback? _unregister;
  String? _lastPushed;

  Map<String, Object?> _params(BuildContext context) => nativeSegmentedParams(
    labels: widget.labels,
    selected: widget.selected,
    rtl: Directionality.of(context) == TextDirection.rtl,
    dark: Theme.of(context).brightness == Brightness.dark,
    fontSize: widget.fontSize,
    counts: widget.counts,
    weights: widget.weights,
    tintAlpha: widget.tintAlpha,
    enabled: widget.enabled,
    disabledIndices: widget.disabledIndices,
  );

  void _push() {
    if (!mounted || _channel == null) return;
    final params = _params(context);
    final key = params.toString();
    if (key == _lastPushed) return;
    _lastPushed = key;
    _channel?.invokeMethod('setState', params).catchError((_) {});
  }

  @override
  void didUpdateWidget(NativeSegmentedControl old) {
    super.didUpdateWidget(old);
    _push();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Direction/brightness live in the params, so a theme flip must
    // reach the native control too.
    _push();
  }

  @override
  void dispose() {
    _unregister?.call();
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: NativeViewGate(
        // The control driving the switch stays mounted through it:
        // Apple's lens animates once, never unmounts/remounts into
        // a duplicate. Scroll/route holds still gate it.
        exemptFromTabHold: true,
        placeholder: Builder(
          builder: (context) {
            final dark = Theme.of(context).brightness == Brightness.dark;
            return Row(
              children: [
                for (var i = 0; i < widget.labels.length; i++)
                  Expanded(
                    // Same flex as the native control, so the wide
                    // details tab does not jump width mid-transition.
                    flex: ((widget.weights?[i] ?? 1) * 100).round(),
                    child: Opacity(
                      opacity:
                          widget.enabled && !widget.disabledIndices.contains(i)
                          ? 1
                          : 0.36,
                      child: Container(
                        margin: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: i == widget.selected
                              ? (dark
                                    ? const Color(0x8CE11D48)
                                    : const Color(0xF2E11D48))
                              : (dark
                                    ? const Color(0x14FFFFFF)
                                    : const Color(0x0F000000)),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          widget.counts == null
                              ? widget.labels[i]
                              : '${widget.labels[i]} ${widget.counts![i]}',
                          style: TextStyle(
                            fontSize: widget.fontSize,
                            fontWeight: FontWeight.w700,
                            color: i == widget.selected
                                ? const Color(0xFFFFFFFF)
                                : (dark
                                      ? const Color(0xFFC9C5CC)
                                      : const Color(0x99000000)),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        child: UiKitView(
          viewType: 'anivio/native-segmented-control',
          creationParams: _params(context),
          creationParamsCodec: const StandardMessageCodec(),
          // The lens drags horizontally inside vertical scroll views:
          // claim horizontal drags for the platform view so the system
          // control tracks the finger instead of the page scrolling.
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<TapGestureRecognizer>(() => TapGestureRecognizer()),
            Factory<HorizontalDragGestureRecognizer>(
              () => HorizontalDragGestureRecognizer(),
            ),
          },
          onPlatformViewCreated: (id) {
            _channel = MethodChannel('anivio/native-segmented-control/$id')
              ..setMethodCallHandler((call) async {
                if (call.method == 'onSelect' && call.arguments is int) {
                  final i = call.arguments as int;
                  if (widget.enabled &&
                      i >= 0 &&
                      i < widget.labels.length &&
                      !widget.disabledIndices.contains(i)) {
                    widget.onPick(i);
                  }
                }
              });
            _unregister = registerNativeViewChannel(
              _channel!,
              exemptFromTabHold: true,
            );
            // Sync anything that changed while the view was creating.
            _push();
          },
        ),
      ),
    );
  }
}

/// Apple's own glass UIButton as a platform view (iOS 26). Mounted
/// only when [nativeGlassActive]; callers keep their drawn fallback
/// everywhere else. Title and/or SF Symbol, crimson when
/// [selected]/[prominent].
class NativeGlassButton extends StatefulWidget {
  const NativeGlassButton({
    super.key,
    required this.onTap,
    this.title,
    this.symbol,
    this.selected = false,
    this.prominent = false,
    this.enabled = true,
    this.fontSize = 13.5,
    this.radius = 22,
    this.label,
    this.placeholder,
  });
  final VoidCallback? onTap;
  final String? title;
  final String? symbol;
  final bool selected;
  final bool prominent;
  final bool enabled;
  final double fontSize;
  final double radius;
  final String? label;
  final Widget? placeholder;
  @override
  State<NativeGlassButton> createState() => _NativeGlassButtonState();
}

class _NativeGlassButtonState extends State<NativeGlassButton> {
  MethodChannel? _channel;
  VoidCallback? _unregister;
  String? _lastPushed;
  Map<String, Object?> _params(BuildContext context) => <String, Object?>{
    'title': widget.title,
    'symbol': widget.symbol,
    'selected': widget.selected,
    'prominent': widget.prominent,
    'enabled': widget.enabled && widget.onTap != null,
    'dark': widget.dark || Theme.of(context).brightness == Brightness.dark,
    'fontSize': widget.fontSize,
    'radius': widget.radius,
    'label': widget.label ?? widget.title,
  };
  void _push() {
    if (!mounted || _channel == null) return;
    final params = _params(context);
    final key = params.toString();
    if (key == _lastPushed) return;
    _lastPushed = key;
    _channel?.invokeMethod('setState', params).catchError((_) {});
  }

  @override
  void didUpdateWidget(NativeGlassButton old) {
    super.didUpdateWidget(old);
    _push();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _push();
  }

  @override
  void dispose() {
    _unregister?.call();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Self-bound always: a UiKitView handed infinite width/height
    // (a Row child with only a height, e.g. the details episode
    // filter chip) hangs then kills the app on device — the same
    // crash as the hero pill in cc0fe8f, one screen later. Finite
    // constraints (Expanded, SizedBox) pass through untouched;
    // unbounded axes get an intrinsic estimate from the title.
    return LayoutBuilder(
      builder: (context, constraints) {
        final title = widget.title ?? '';
        final estWidth = title.isEmpty
            ? 44.0
            : 44 +
                  title.length * (widget.fontSize * 0.72) +
                  (widget.symbol == null ? 0 : 26);
        return SizedBox(
          width: constraints.maxWidth.isFinite
              ? constraints.maxWidth
              : estWidth,
          height: constraints.maxHeight.isFinite ? constraints.maxHeight : 44,
          child: NativeViewGate(
            placeholder:
                widget.placeholder ??
                Container(
                  decoration: BoxDecoration(
                    color: widget.prominent || widget.selected
                        ? const Color(0xFFE11D48)
                        : (Theme.of(context).brightness == Brightness.dark
                              ? const Color(0x24FFFFFF)
                              : const Color(0x14000000)),
                    borderRadius: BorderRadius.circular(widget.radius),
                  ),
                  alignment: Alignment.center,
                  child: widget.title == null
                      ? null
                      : Text(
                          widget.title!,
                          style: TextStyle(
                            fontSize: widget.fontSize,
                            fontWeight: FontWeight.w700,
                            color:
                                widget.prominent ||
                                    widget.selected ||
                                    Theme.of(context).brightness ==
                                        Brightness.dark
                                ? const Color(0xFFFFFFFF)
                                : const Color(0xFF23232B),
                          ),
                          maxLines: 1,
                        ),
                ),
            child: UiKitView(
              viewType: 'anivio/native-glass-button',
              creationParams: _params(context),
              creationParamsCodec: const StandardMessageCodec(),
              gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
                Factory<TapGestureRecognizer>(() => TapGestureRecognizer()),
              },
              onPlatformViewCreated: (id) {
                _channel = MethodChannel('anivio/native-glass-button/$id')
                  ..setMethodCallHandler((call) async {
                    if (call.method == 'onTap') widget.onTap?.call();
                  });
                _unregister = registerNativeViewChannel(_channel!);
                _push();
              },
            ),
          ),
        );
      },
    );
  }
}

/// Apple's own UISlider as a platform view (iOS 26 glass thumb).
class NativeGlassSlider extends StatefulWidget {
  const NativeGlassSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onStart,
    this.onEnd,
    this.rtl = true,
    this.dark = false,
  });
  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onStart;
  final ValueChanged<double>? onEnd;
  final bool rtl;

  /// Pin the dark interface style (reader/player sheets are dark in
  /// both app themes).
  final bool dark;
  @override
  State<NativeGlassSlider> createState() => _NativeGlassSliderState();
}

class _NativeGlassSliderState extends State<NativeGlassSlider> {
  MethodChannel? _channel;
  VoidCallback? _unregister;
  bool _dark = true;
  @override
  void didUpdateWidget(NativeGlassSlider old) {
    super.didUpdateWidget(old);
    _channel?.invokeMethod('setValue', widget.value).catchError((_) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dark = widget.dark || Theme.of(context).brightness == Brightness.dark;
    // Theme flip: re-scheme the mounted slider (track included).
    _channel?.invokeMethod('setDark', _dark).catchError((_) {});
  }

  @override
  void dispose() {
    _unregister?.call();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => SizedBox(
        width: c.maxWidth.isFinite ? c.maxWidth : 220,
        height: c.maxHeight.isFinite ? c.maxHeight : 44,
        child: NativeViewGate(
          placeholder: Center(
            child: SizedBox(
              height: 4,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  // Track must read in both appearances.
                  color: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0x59FFFFFF)
                      : const Color(0x33000000),
                  borderRadius: const BorderRadius.all(Radius.circular(2)),
                ),
              ),
            ),
          ),
          child: UiKitView(
            viewType: 'anivio/native-glass-slider',
            creationParams: <String, Object?>{
              'value': widget.value,
              'rtl': widget.rtl,
              'dark': widget.dark || Theme.of(context).brightness == Brightness.dark,
            },
            creationParamsCodec: const StandardMessageCodec(),
            gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
              Factory<HorizontalDragGestureRecognizer>(
                () => HorizontalDragGestureRecognizer(),
              ),
              Factory<TapGestureRecognizer>(() => TapGestureRecognizer()),
            },
            onPlatformViewCreated: (id) {
              _channel = MethodChannel('anivio/native-glass-slider/$id')
                ..setMethodCallHandler((call) async {
                  final v = (call.arguments as num?)?.toDouble();
                  if (v == null) return;
                  switch (call.method) {
                    case 'onStart':
                      widget.onStart?.call(v);
                    case 'onChanged':
                      widget.onChanged(v);
                    case 'onEnd':
                      widget.onEnd?.call(v);
                  }
                });
              _unregister = registerNativeViewChannel(_channel!);
              _channel?.invokeMethod('setDark', _dark).catchError((_) {});
            },
          ),
        ),
      ),
    );
  }
}

/// Round-2 shared native controls. When Liquid Glass is active on
/// iOS 26 these are Apple's own glass UIButton; everywhere else the
/// caller's drawn [fallback] paints exactly as approved. Used for
/// back buttons, icon buttons and pill actions app-wide so no screen
/// keeps a drawn imitation beside native glass.
class GlassCircleButton extends StatelessWidget {
  const GlassCircleButton({
    super.key,
    required this.onTap,
    required this.symbol,
    required this.label,
    required this.fallback,
    this.size = 44,
    this.selected = false,
    this.prominent = false,
  });
  final VoidCallback? onTap;
  final String symbol;
  final String label;
  final Widget fallback;
  final double size;
  final bool selected;

  /// Crimson-tinted prominent glass (resume play/read circles).
  final bool prominent;
  @override
  Widget build(BuildContext context) {
    ensureNativeGlassSupport();
    return AnimatedBuilder(
      animation: Listenable.merge([nativeGlassSupportedN, liquidGlassN]),
      builder: (context, _) => nativeGlassActive
          ? SizedBox(
              width: size,
              height: size,
              child: NativeGlassButton(
                onTap: onTap,
                symbol: symbol,
                label: label,
                selected: selected,
                prominent: prominent,
                fontSize: size * 0.42,
                radius: size / 2,
                placeholder: fallback,
              ),
            )
          : fallback,
    );
  }
}

/// Pill action (mark-all-read, hero/details/sheet buttons).
class GlassPillButton extends StatelessWidget {
  const GlassPillButton({
    super.key,
    required this.onTap,
    required this.title,
    required this.fallback,
    this.symbol,
    this.prominent = false,
    this.selected = false,
    this.height = 44,
    this.fontSize = 14,
    this.width,
  });
  final VoidCallback? onTap;
  final String title;
  final Widget fallback;
  final String? symbol;
  final bool prominent;
  final bool selected;
  final double height;
  final double fontSize;

  /// Explicit width when the title-length estimate is too wide
  /// (small section-head pills like «الكل»/«المزيد»).
  final double? width;
  @override
  Widget build(BuildContext context) {
    ensureNativeGlassSupport();
    return AnimatedBuilder(
      animation: Listenable.merge([nativeGlassSupportedN, liquidGlassN]),
      builder: (context, _) => nativeGlassActive
          ? SizedBox(
              // Bounded width always: a UiKitView in a Row without a
              // width gets infinite constraints and crashes on launch
              // (hero 'في مكتبتي', cc0fe8f). Expanded parents still
              // stretch it to their tight width.
              width:
                  width ?? 44 + title.length * 9.5 + (symbol == null ? 0 : 26),
              height: height,
              child: NativeGlassButton(
                onTap: onTap,
                title: title,
                symbol: symbol,
                prominent: prominent,
                selected: selected,
                fontSize: fontSize,
                radius: height / 2,
              ),
            )
          : fallback,
    );
  }
}

/// Apple's own UISearchTextField (iOS 26 glass search field) as a
/// platform view. Text syncs both ways; Dart keeps the query state.
class NativeGlassSearchField extends StatefulWidget {
  const NativeGlassSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    required this.onSubmitted,
  });
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  @override
  State<NativeGlassSearchField> createState() => _NativeGlassSearchFieldState();
}

class _NativeGlassSearchFieldState extends State<NativeGlassSearchField> {
  MethodChannel? _channel;
  VoidCallback? _unregister;
  bool _fromNative = false;
  bool _dark = true;
  void _sync() {
    if (_fromNative) return;
    _channel
        ?.invokeMethod('setText', widget.controller.text)
        .catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_sync);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dark = widget.dark || Theme.of(context).brightness == Brightness.dark;
    // Theme flip: re-scheme the mounted field, keep its text/focus.
    _channel?.invokeMethod('setDark', _dark).catchError((_) {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_sync);
    _unregister?.call();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => SizedBox(
        width: c.maxWidth.isFinite ? c.maxWidth : 220,
        height: c.maxHeight.isFinite ? c.maxHeight : 48,
        child: NativeViewGate(
          placeholder: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0x1FFFFFFF)
                  : const Color(0x14000000),
              borderRadius: BorderRadius.circular(24),
            ),
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsetsDirectional.only(start: 16),
            child: Text(
              widget.hint,
              style: TextStyle(
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFFA7A3AB)
                    : const Color(0xFF5D545F),
              ),
            ),
          ),
          child: UiKitView(
            viewType: 'anivio/native-search-field',
            creationParams: <String, Object?>{
              'text': widget.controller.text,
              'hint': widget.hint,
              'dark': widget.dark || Theme.of(context).brightness == Brightness.dark,
            },
            creationParamsCodec: const StandardMessageCodec(),
            gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
              Factory<TapGestureRecognizer>(() => TapGestureRecognizer()),
            },
            onPlatformViewCreated: (id) {
              _channel = MethodChannel('anivio/native-search-field/$id')
                ..setMethodCallHandler((call) async {
                  final v = call.arguments as String? ?? '';
                  if (call.method == 'onChanged') {
                    _fromNative = true;
                    if (widget.controller.text != v) widget.controller.text = v;
                    _fromNative = false;
                    widget.onChanged(v);
                  } else if (call.method == 'onSubmitted') {
                    widget.onSubmitted(v);
                  }
                });
              _unregister = registerNativeViewChannel(_channel!);
              _channel?.invokeMethod('setDark', _dark).catchError((_) {});
            },
          ),
        ),
      ),
    );
  }
}
