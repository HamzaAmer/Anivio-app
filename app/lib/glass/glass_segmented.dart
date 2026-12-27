import 'dart:ui' show ImageFilter;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../design/anivio_palette.dart' show AnivioLight;
import '../design/anivio_tokens.dart';
import 'app_glass.dart' show liquidGlassN;
import 'native_glass.dart'
    show
        NativeGlassBackground,
        NativeGlassButton,
        NativeSegmentedControl,
        ensureNativeGlassSupport,
        nativeGlassActive,
        nativeGlassSupportedN,
        nativeViewsHoldBriefly;

/// Liquid Glass segmented menu with a sliding lens — the same language as
/// the bottom bar, for every menu/list selector in the app: details tabs,
/// episode sort/filter, season filters, home/library chips, appearance
/// segments. On iOS 26+ with Liquid Glass on this is Apple's own
/// UISegmentedControl (system capsule and lens) as a platform view;
/// glass off, Android and older iOS keep the drawn capsule below.
///
/// Touch-down selects immediately (plain tap works, no hold), dragging
/// slides the lens with the finger and selects as it crosses segments.
/// Reading order: first label is rightmost in RTL.
class GlassSegmented extends StatefulWidget {
  const GlassSegmented({
    super.key,
    required this.labels,
    required this.selected,
    required this.onPick,
    this.height = 44,
    this.fontSize,
    this.counts,
    this.weights,
    this.previewCapsule = false,
    this.enabled = true,
    this.disabledIndices = const {},
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onPick;
  final double height;
  final double? fontSize;
  final List<String>? counts;

  /// Flex-grow per segment, exactly as the approved preview's tab row
  /// (`.tab{flex:1 1 auto}` and `.tab.wide{flex-grow:1.55}`): each
  /// segment's base is its label plus 8px of padding and the free
  /// space is shared by grow weight, so «الشخصيات والطاقم» is the
  /// wide segment and no label is clipped. Null keeps equal segments.
  final List<double>? weights;

  /// The approved sort-arrow preview v3 capsule, verbatim: padding 5,
  /// radius 999, white .10→.04 track over blur 22, crimson lens
  /// .38→.20 inset 5 vertically and 3 inside its segment, resting
  /// #c9c5cc labels, press scale 1.06. The drawn fallback keeps this
  /// look in both glass states; the native control gets the matching
  /// crimson tint alpha.
  final bool previewCapsule;

  /// Whole control / individual segments off (data-saver quality cap,
  /// subtitle size while subtitles are hidden): native dims them via
  /// UISegmentedControl, the drawn capsule dims and refuses the pick.
  final bool enabled;
  final Set<int> disabledIndices;

  @override
  State<GlassSegmented> createState() => _GlassSegmentedState();
}

class _GlassSegmentedState extends State<GlassSegmented>
    with TickerProviderStateMixin {
  double? _dragFraction;
  bool _dragging = false;
  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.selected.toDouble(),
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    value: 0,
  );

  double get _fraction => _dragFraction ?? _pos.value;
  double get _fontSize => widget.fontSize ?? AnivioType.s13_5;

  @override
  void didUpdateWidget(GlassSegmented old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected && !_dragging) {
      _springTo(widget.selected);
    }
  }

  void _springTo(int i) {
    _pos.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 320, damping: 19),
        _pos.value,
        i.toDouble(),
        _pos.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _pos.dispose();
    _press.dispose();
    super.dispose();
  }

  /// Segment widths in reading order for a bar [w] wide. Equal unless
  /// [GlassSegmented.weights] is set, in which case the preview's
  /// flex row is reproduced: label base + 8, free space by grow.
  List<double> _slotWidths(double w) {
    final n = widget.labels.length;
    final pad = widget.previewCapsule ? 5.0 : 0.0;
    final inner = w - pad * 2;
    final weights = widget.weights;
    if (weights == null || weights.length != n) {
      return List.filled(n, inner / n);
    }
    final bases = [
      for (var i = 0; i < n; i++)
        _measure(widget.labels[i], _fontSize) +
            (widget.counts == null ? 8 : 13 + _measure(widget.counts![i], 11)),
    ];
    final baseTotal = bases.fold(0.0, (a, b) => a + b);
    final growTotal = weights.fold(0.0, (a, b) => a + b);
    final free = inner - baseTotal;
    if (free >= 0) {
      return [
        for (var i = 0; i < n; i++) bases[i] + free * weights[i] / growTotal,
      ];
    }
    // Narrower than the labels: flex-shrink proportionally; the
    // FittedBox then scales the label to fit, never clipping it.
    return [for (final b in bases) inner * b / baseTotal];
  }

  double _measure(String text, double fontSize) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.rtl,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  void _touch(double x, List<double> slots, double w, bool rtl) {
    // Reading-order coordinate and segment centres, so the fraction
    // interpolates between centres exactly as the preview's pickAt.
    final rx = rtl ? w - x : x;
    final pad = widget.previewCapsule ? 5.0 : 0.0;
    final centres = <double>[];
    var cursor = pad;
    for (final slot in slots) {
      centres.add(cursor + slot / 2);
      cursor += slot;
    }
    double f;
    if (rx <= centres.first) {
      f = 0;
    } else if (rx >= centres.last) {
      f = centres.length - 1.0;
    } else {
      var i = 0;
      while (rx > centres[i + 1]) {
        i++;
      }
      f = i + (rx - centres[i]) / (centres[i + 1] - centres[i]);
    }
    setState(() => _dragFraction = f);
    final i = f.round();
    if (widget.enabled &&
        !widget.disabledIndices.contains(i) &&
        i != widget.selected) {
      _pick(i);
    }
  }

  void _end() {
    _press.animateTo(0, curve: Curves.easeOutBack);
    final f = _dragFraction;
    setState(() {
      _dragging = false;
      _dragFraction = null;
    });
    if (f != null) {
      _pos.value = f;
      _springTo(widget.selected);
    }
  }

  /// Every segmented switch app-wide holds other native views as
  /// drawn placeholders until the switch settles (details tabs,
  /// appearance, notifications, Mia, quality/speed...). Same-tab
  /// picks are dropped so content never rebuilds under itself.
  void _pick(int i) {
    if (i == widget.selected) return;
    nativeViewsHoldBriefly();
    widget.onPick(i);
  }

  @override
  Widget build(BuildContext context) {
    ensureNativeGlassSupport();
    return AnimatedBuilder(
      animation: Listenable.merge([nativeGlassSupportedN, liquidGlassN]),
      builder: (context, _) {
        if (nativeGlassActive) {
          return NativeSegmentedControl(
            labels: widget.labels,
            selected: widget.selected,
            onPick: _pick,
            height: widget.height,
            fontSize: _fontSize,
            counts: widget.counts,
            weights: widget.weights,
            tintAlpha: widget.previewCapsule ? 0.38 : 0.45,
            enabled: widget.enabled,
            disabledIndices: widget.disabledIndices,
          );
        }
        return _drawn(context);
      },
    );
  }

  Widget _drawn(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final preview = widget.previewCapsule;
    // Selected label: white on the dark crimson lens; ink in
    // light preview mode, where the lens is pale (see _lens).
    final selectedLabel = preview && !dark
        ? AnivioLight.ink
        : const Color(0xFFFFFFFF);
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final slots = _slotWidths(w);
        final pad = preview ? 5.0 : 0.0;
        // Physical left edge of each segment, in reading order.
        final lefts = <double>[];
        var cursor = pad;
        for (final slot in slots) {
          lefts.add(rtl ? w - cursor - slot : cursor);
          cursor += slot;
        }
        // Lens rect for a fractional position: interpolate the slot
        // rect between neighbouring segments, then inset it (preview:
        // 3 inside the segment, 5 from the capsule's top/bottom).
        (double, double) lensRect(double ff) {
          final clamped = ff.clamp(0.0, slots.length - 1.0);
          final i = clamped.floor();
          final t = clamped - i;
          final j = t == 0 || i + 1 >= slots.length ? i : i + 1;
          final left = lefts[i] + (lefts[j] - lefts[i]) * t;
          final width = slots[i] + (slots[j] - slots[i]) * t;
          return (left + 3, width - 6);
        }

        final lensInsetY = preview ? 5.0 : 3.0;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: widget.enabled
              ? (d) {
                  _press.animateTo(1, curve: Curves.easeOutBack);
                  _touch(d.localPosition.dx, slots, w, rtl);
                }
              : null,
          onTapUp: (_) => _end(),
          onTapCancel: _end,
          onHorizontalDragStart: widget.enabled
              ? (d) {
                  _dragging = true;
                  _press.animateTo(1, curve: Curves.easeOutBack);
                  _touch(d.localPosition.dx, slots, w, rtl);
                }
              : null,
          onHorizontalDragUpdate: widget.enabled
              ? (d) => _touch(d.localPosition.dx, slots, w, rtl)
              : null,
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: _end,
          child: SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                // Track: the preview capsule, or native-glass/drawn frost.
                Positioned.fill(child: _track(dark)),
                // Lens: crimson glass pill, magnifies a touch while held
                // (preview scale 1.06).
                AnimatedBuilder(
                  animation: Listenable.merge([_pos, _press]),
                  builder: (context, child) {
                    final (left, width) = lensRect(_fraction);
                    final scale = 1.0 + (preview ? 0.06 : 0.10) * _press.value;
                    final height = widget.height - lensInsetY * 2;
                    return Positioned(
                      left: left - width * (scale - 1) / 2,
                      top: lensInsetY - height * (scale - 1) / 2,
                      width: width * scale,
                      height: height * scale,
                      child: child!,
                    );
                  },
                  child: _lens(dark),
                ),
                // Labels.
                for (var i = 0; i < widget.labels.length; i++)
                  Positioned(
                    left: lefts[i],
                    top: 0,
                    width: slots[i],
                    height: widget.height,
                    child: Semantics(
                      button: true,
                      selected: i == widget.selected,
                      label: widget.labels[i],
                      onTap:
                          widget.enabled && !widget.disabledIndices.contains(i)
                          ? () => _pick(i)
                          : null,
                      child: ExcludeSemantics(
                        // Label colour follows the lens as it springs,
                        // not only the settled selection.
                        child: AnimatedBuilder(
                          animation: _pos,
                          builder: (context, _) => Opacity(
                            opacity:
                                widget.enabled &&
                                    !widget.disabledIndices.contains(i)
                                ? 1
                                : 0.36,
                            child: Center(
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: preview ? 4 : 2,
                                ),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        widget.labels[i],
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        softWrap: false,
                                        style: TextStyle(
                                          fontFamily: AnivioType.arabicFace,
                                          fontSize: _fontSize,
                                          fontWeight: preview
                                              ? FontWeight.w700
                                              : FontWeight.w800,
                                          height: preview ? 1.517 : 1.3,
                                          color: (_fraction - i).abs() < 0.5
                                              ? selectedLabel
                                              : preview
                                              ? (dark
                                                    ? const Color(0xFFC9C5CC)
                                                    : const Color(0x99000000))
                                              : (dark
                                                    ? const Color(0xB3FFFFFF)
                                                    : const Color(0x99000000)),
                                          decoration: TextDecoration.none,
                                        ),
                                      ),
                                      if (widget.counts != null) ...[
                                        const SizedBox(width: 5),
                                        Text(
                                          widget.counts![i],
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: (_fraction - i).abs() < 0.5
                                                ? selectedLabel
                                                : (dark
                                                      ? const Color(0xB3FFFFFF)
                                                      : const Color(
                                                          0x99000000,
                                                        )),
                                            decoration: TextDecoration.none,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _track(bool dark) {
    final radius = widget.height / 2;
    if (widget.previewCapsule) {
      // Preview .tabs verbatim (dark): gradient white .10→.04, border
      // white .16, blur 22, shadow 0 10 30 black .45. Light mode keeps
      // the same capsule with the app's light glass values.
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: const [
            BoxShadow(
              color: Color(0x73000000),
              blurRadius: 30,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: dark
                      ? const [Color(0x1AFFFFFF), Color(0x0AFFFFFF)]
                      : const [Color(0x59FFFFFF), Color(0x26FFFFFF)],
                ),
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: dark
                      ? const Color(0x29FFFFFF)
                      : const Color(0x14000000),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return NativeGlassBackground(
      radius: radius,
      fallback: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: ValueListenableBuilder<bool>(
          valueListenable: liquidGlassN,
          // Glass off: no BackdropFilter at all — a sigma-0.001
          // filter still costs a backdrop saveLayer per chip/track
          // in scrolling rows, for an invisible blur over the
          // opaque fill.
          builder: (context, glassOn, _) {
            final box = DecoratedBox(
              decoration: BoxDecoration(
                // Glass off: approved opaque surface.
                // Glass on (drawn path): sheen gradient
                // strong enough to read over #050505.
                gradient: glassOn
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: dark
                            ? const [Color(0x33FFFFFF), Color(0x14FFFFFF)]
                            : const [Color(0x59FFFFFF), Color(0x26FFFFFF)],
                      )
                    : null,
                color: glassOn
                    ? null
                    : (dark
                          ? const Color(0xFF141418)
                          : const Color(0xFFFFFFFF)),
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: dark
                      ? const Color(0x59FFFFFF)
                      : const Color(0x40000000),
                  width: 1.2,
                ),
              ),
            );
            return glassOn
                ? BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: box,
                  )
                : box;
          },
        ),
      ),
      child: const SizedBox.expand(),
    );
  }

  Widget _lens(bool dark) {
    final radius = (widget.height - (widget.previewCapsule ? 10 : 6)) / 2;
    if (widget.previewCapsule) {
      // Preview .lens verbatim (dark): crimson .38→.20, border
      // #fb7185 .45, shadow 0 4 18 crimson .35. Light mode: a pale
      // crimson wash (selectedFill → deeper wash) carrying the ink
      // selected label, with a softer border/shadow.
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: dark
                ? const [Color(0x61E11D48), Color(0x33E11D48)]
                : const [AnivioLight.selectedFill, Color(0xFFF6DCE2)],
          ),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: dark ? const Color(0x73FB7185) : const Color(0x59E11D48),
          ),
          boxShadow: [
            BoxShadow(
              color: dark ? const Color(0x59E11D48) : const Color(0x2EE11D48),
              blurRadius: 18,
              offset: const Offset(0, 4),
            ),
          ],
        ),
      );
    }
    return NativeGlassBackground(
      radius: radius,
      crimsonTint: true,
      interactive: true,
      fallback: ValueListenableBuilder<bool>(
        valueListenable: liquidGlassN,
        builder: (context, glassOn, _) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: glassOn
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: dark
                        ? [Color(0x8CFB7185), Color(0x59E11D48)]
                        : [Color(0xF2E11D48), Color(0xE6C8103E)],
                  )
                : null,
            color: glassOn ? null : const Color(0xFFE11D48),
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(color: const Color(0x80FFFFFF), width: 1.2),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55E11D48),
                blurRadius: 14,
                offset: Offset(0, 4),
              ),
            ],
          ),
        ),
      ),
      child: const SizedBox.expand(),
    );
  }
}

/// One glass chip for scrolling/wrapping chip rows (season genres, home
/// and library filters): selected = crimson glass lens, resting = clear
/// glass. Same material as [GlassSegmented].
class GlassChip extends StatefulWidget {
  const GlassChip({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
    this.height = 44,
    this.circle = false,
  });

  final String label;
  final bool on;
  final VoidCallback onTap;
  final double height;
  final bool circle;
  @override
  State<GlassChip> createState() => _GlassChipState();
}

class _GlassChipState extends State<GlassChip> {
  bool _pressed = false;
  String get label => widget.label;
  bool get on => widget.on;
  VoidCallback get onTap => widget.onTap;
  double get height => widget.height;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Genuine Apple glass button when Liquid Glass is on (Hamza:
    // كله بزجاج ابل); drawn chip remains everywhere else.
    return AnimatedBuilder(
      animation: Listenable.merge([nativeGlassSupportedN, liquidGlassN]),
      builder: (context, _) {
        if (nativeGlassActive) {
          final tp = TextPainter(
            text: TextSpan(
              text: label,
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                fontWeight: FontWeight.w800,
              ),
            ),
            textDirection: TextDirection.rtl,
          )..layout();
          return SizedBox(
            width: widget.circle ? height : tp.width + 36,
            height: height,
            child: NativeGlassButton(
              title: label,
              selected: on,
              fontSize: 13.5,
              radius: height / 2,
              label: label,
              onTap: onTap,
            ),
          );
        }
        return _drawn(context, dark);
      },
    );
  }

  Widget _drawn(BuildContext context, bool dark) {
    return Semantics(
      button: true,
      selected: on,
      label: label,
      onTap: onTap,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: onTap,
          child: AnimatedScale(
            scale: _pressed ? 1.09 : 1.0,
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            child: NativeGlassBackground(
              radius: height / 2,
              crimsonTint: on,
              interactive: true,
              fallback: ValueListenableBuilder<bool>(
                valueListenable: liquidGlassN,
                // Glass off: no BackdropFilter at all (see the
                // segmented track above).
                builder: (context, glassOn, _) {
                  final box = DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: glassOn
                          ? LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: on
                                  ? (dark
                                        ? const [
                                            Color(0x8CFB7185),
                                            Color(0x59E11D48),
                                          ]
                                        : const [
                                            Color(0xF2E11D48),
                                            Color(0xE6C8103E),
                                          ])
                                  : (dark
                                        ? const [
                                            Color(0x33FFFFFF),
                                            Color(0x14FFFFFF),
                                          ]
                                        : const [
                                            Color(0x59FFFFFF),
                                            Color(0x26FFFFFF),
                                          ]),
                            )
                          : null,
                      color: glassOn
                          ? null
                          : (on
                                ? const Color(0xFFE11D48)
                                : (dark
                                      ? const Color(0xFF141418)
                                      : const Color(0xFFFFFFFF))),
                      borderRadius: BorderRadius.circular(height / 2),
                      border: Border.all(
                        color: on
                            ? const Color(0x80FFFFFF)
                            : (dark
                                  ? const Color(0x59FFFFFF)
                                  : const Color(0x40000000)),
                        width: 1.2,
                      ),
                    ),
                    child: _label(dark),
                  );
                  return ClipRRect(
                    borderRadius: BorderRadius.circular(height / 2),
                    child: glassOn
                        ? BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                            child: box,
                          )
                        : box,
                  );
                },
              ),
              child: _label(dark),
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(bool dark) {
    return Container(
      constraints: BoxConstraints(minHeight: height),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Center(
        widthFactor: 1,
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: on
                ? const Color(0xFFFFFFFF)
                : (dark ? const Color(0xFFD9D4DC) : const Color(0xFF3A353D)),
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
  }
}

/// Whether native glass lenses are painting (for callers that only want
/// the lens treatment when Liquid Glass is on).
bool get glassLensActive => nativeGlassActive;
