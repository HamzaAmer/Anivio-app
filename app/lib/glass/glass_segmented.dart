import 'dart:ui' show ImageFilter;

import 'package:flutter/physics.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../design/anivio_tokens.dart';
import 'app_glass.dart' show liquidGlassN;
import 'native_glass.dart' show NativeGlassBackground, nativeGlassActive;

/// Liquid Glass segmented menu with a sliding lens — the same language as
/// the bottom bar, for every menu/list selector in the app: details tabs,
/// episode sort/filter, season filters, home/library chips, appearance
/// segments. On iOS 26+ with Liquid Glass on, track and lens are Apple's
/// own glass material (platform views); elsewhere a drawn frosted track
/// with a crimson lens keeps the same shape and motion.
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
  });

  final List<String> labels;
  final int selected;
  final ValueChanged<int> onPick;
  final double height;
  final double? fontSize;
  final List<String>? counts;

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

  @override
  void didUpdateWidget(GlassSegmented old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected && !_dragging)
      _springTo(widget.selected);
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

  void _touch(double x, double w, bool rtl) {
    final slot = w / widget.labels.length;
    var f = rtl ? (w - x) / slot - 0.5 : x / slot - 0.5;
    f = f.clamp(0.0, widget.labels.length - 1.0);
    setState(() => _dragFraction = f);
    final i = f.round();
    if (i != widget.selected) widget.onPick(i);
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

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final slot = w / widget.labels.length;
        final f = _fraction;
        double lensLeftFor(double ff) =>
            rtl ? w - slot * (ff + 1) + 3 : slot * ff + 3;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            _press.animateTo(1, curve: Curves.easeOutBack);
            _touch(d.localPosition.dx, w, rtl);
          },
          onTapUp: (_) => _end(),
          onTapCancel: _end,
          onHorizontalDragStart: (d) {
            _dragging = true;
            _press.animateTo(1, curve: Curves.easeOutBack);
            _touch(d.localPosition.dx, w, rtl);
          },
          onHorizontalDragUpdate: (d) => _touch(d.localPosition.dx, w, rtl),
          onHorizontalDragEnd: (_) => _end(),
          onHorizontalDragCancel: _end,
          child: SizedBox(
            height: widget.height,
            child: Stack(
              children: [
                // Track: native glass, or drawn frost.
                Positioned.fill(
                  child: NativeGlassBackground(
                    radius: widget.height / 2,
                    fallback: ClipRRect(
                      borderRadius: BorderRadius.circular(widget.height / 2),
                      child: ValueListenableBuilder<bool>(
                        valueListenable: liquidGlassN,
                        builder: (context, glassOn, _) => BackdropFilter(
                          filter: ImageFilter.blur(
                            sigmaX: glassOn ? 16 : 0.001,
                            sigmaY: glassOn ? 16 : 0.001,
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              // Glass off: approved opaque surface.
                              // Glass on (drawn path): sheen gradient
                              // strong enough to read over #050505.
                              gradient: glassOn
                                  ? LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: dark
                                          ? const [
                                              Color(0x33FFFFFF),
                                              Color(0x14FFFFFF),
                                            ]
                                          : const [
                                              Color(0x59FFFFFF),
                                              Color(0x26FFFFFF),
                                            ],
                                    )
                                  : null,
                              color: glassOn
                                  ? null
                                  : (dark
                                        ? const Color(0xFF141418)
                                        : const Color(0xFFFFFFFF)),
                              borderRadius: BorderRadius.circular(
                                widget.height / 2,
                              ),
                              border: Border.all(
                                color: dark
                                    ? const Color(0x59FFFFFF)
                                    : const Color(0x40000000),
                                width: 1.2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
                // Lens: crimson glass pill, magnifies a touch while held.
                AnimatedBuilder(
                  animation: Listenable.merge([_pos, _press]),
                  builder: (context, child) {
                    final ff = _dragFraction ?? _pos.value;
                    final scale = 1.0 + 0.10 * _press.value;
                    return Positioned(
                      left: lensLeftFor(ff) - (slot - 6) * (scale - 1) / 2,
                      top: 3 - (widget.height - 6) * (scale - 1) / 2,
                      width: (slot - 6) * scale,
                      height: (widget.height - 6) * scale,
                      child: child!,
                    );
                  },
                  child: Transform.scale(
                    scale: 1.0,
                    child: NativeGlassBackground(
                      radius: (widget.height - 6) / 2,
                      crimsonTint: true,
                      interactive: true,
                      fallback: ValueListenableBuilder<bool>(
                        valueListenable: liquidGlassN,
                        builder: (context, glassOn, _) => DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: glassOn
                                ? const LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Color(0x8CFB7185),
                                      Color(0x59E11D48),
                                    ],
                                  )
                                : null,
                            color: glassOn ? null : const Color(0xFFE11D48),
                            borderRadius: BorderRadius.circular(
                              (widget.height - 6) / 2,
                            ),
                            border: Border.all(
                              color: const Color(0x80FFFFFF),
                              width: 1.2,
                            ),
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
                    ),
                  ),
                ),
                // Labels.
                for (var i = 0; i < widget.labels.length; i++)
                  Positioned(
                    left: rtl ? w - slot * (i + 1) : slot * i,
                    top: 0,
                    width: slot,
                    height: widget.height,
                    child: Semantics(
                      button: true,
                      selected: i == widget.selected,
                      label: widget.labels[i],
                      onTap: () => widget.onPick(i),
                      child: ExcludeSemantics(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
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
                                      fontSize:
                                          widget.fontSize ?? AnivioType.s13_5,
                                      fontWeight: FontWeight.w800,
                                      height: 1.3,
                                      color: (f - i).abs() < 0.5
                                          ? const Color(0xFFFFFFFF)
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
                                        color: (f - i).abs() < 0.5
                                            ? const Color(0xFFFFFFFF)
                                            : (dark
                                                  ? const Color(0xB3FFFFFF)
                                                  : const Color(0x99000000)),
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
              ],
            ),
          ),
        );
      },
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
  });

  final String label;
  final bool on;
  final VoidCallback onTap;
  final double height;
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
                builder: (context, glassOn, _) => ClipRRect(
                  borderRadius: BorderRadius.circular(height / 2),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(
                      sigmaX: glassOn ? 16 : 0.001,
                      sigmaY: glassOn ? 16 : 0.001,
                    ),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: glassOn
                            ? LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: on
                                    ? const [
                                        Color(0x8CFB7185),
                                        Color(0x59E11D48),
                                      ]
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
                    ),
                  ),
                ),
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
