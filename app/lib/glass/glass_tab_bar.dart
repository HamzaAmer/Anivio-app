import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'package:material_ui/material_ui.dart' show Theme;

import '../data/nav_colour.dart';
import '../design/anivio_design_system.dart';
import '../theme/app_theme.dart';
import 'app_glass.dart';

class _Tab {
  const _Tab(this.key, this.icon, this.label);
  final String key;
  final String icon;

  /// His bar's own Arabic label, taken from his file, not from the app's
  /// string table: الرئيسية، الموسم، المجتمع، مكتبتي، المزيد.
  final String label;
}

const _tabs = [
  _Tab('home', 'house', 'الرئيسية'),
  _Tab('season', 'calendar-days', 'الموسم'),
  _Tab('community', 'messages-square', 'المجتمع'),
  _Tab('library', 'library-big', 'مكتبتي'),
  _Tab('more', 'ellipsis', 'المزيد'),
];

/// Bottom navigation: the approved floating capsule (radius 26) with a
/// crimson 64px lens that slides between tabs; drag moves it with the finger,
/// release springs it to the nearest tab. Simple motion only: nothing grows
/// or pulses on press. The surface is solid black by default; turning
/// Liquid Glass on in Appearance frosts it in the chosen style
/// (داكن/متوازن/حيوي) — over the glassy colour as plain glass, over a
/// solid colour as a frosted tint of that colour, so the toggle and the
/// style always show. Must sit inside an [AppGlassLayer].
class GlassTabBar extends StatefulWidget {
  const GlassTabBar({
    super.key,
    required this.index,
    required this.onChanged,
    this.showLabels = true,
    this.indexEpoch = 0,
  });
  final int index;
  final ValueChanged<int> onChanged;

  /// Labels under the icons. His bar carries them at 10.5, weight 700.
  final bool showLabels;

  /// Bump to force the lens back onto [index] after a tap the shell refused,
  /// such as a tab whose screen does not exist yet.
  final int indexEpoch;

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar>
    with TickerProviderStateMixin {
  static const _spring = SpringDescription(
    mass: 1,
    stiffness: 260,
    damping: 17,
  );
  late final AnimationController _pos; // fraction in reading order (0..4)
  bool _dragging = false;

  /// Native Apple Liquid Glass (iOS 26+) replaces the drawn capsule when
  /// the setting is on; Android, older iOS and glass-off keep the drawn
  /// capsule exactly as approved.
  static const _glassChannel = MethodChannel('anivio/native-glass');
  bool _nativeSupported = false;
  MethodChannel? _nativeChannel;

  @override
  void initState() {
    super.initState();
    _pos = AnimationController.unbounded(
      vsync: this,
      value: widget.index.toDouble(),
    );
    if (!kIsWeb && Platform.isIOS) {
      _glassChannel
          .invokeMethod<bool>('isSupported')
          .then((v) {
            if (mounted && v == true) setState(() => _nativeSupported = true);
          })
          .catchError((_) {});
    }
  }

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    if (old.index != widget.index || old.indexEpoch != widget.indexEpoch) {
      _nativeChannel?.invokeMethod('setIndex', widget.index).catchError((_) {});
    }
    if (old.indexEpoch != widget.indexEpoch) {
      _settle(widget.index);
      return;
    }
    if (old.index != widget.index &&
        !_dragging &&
        (_pos.value - widget.index).abs() > 0.02 &&
        !_pos.isAnimating) {
      _settle(widget.index);
    }
  }

  // Long trips use a firmer spring: with the soft one the orb overshot the bar's
  // far edge and was clipped there (the glitch on far-left to far-right moves).
  static const _springLong = SpringDescription(
    mass: 1,
    stiffness: 300,
    damping: 26,
  );

  void _settle(int to) {
    final far = (to - _pos.value).abs() > 1.5;
    _pos.animateWith(
      SpringSimulation(
        far ? _springLong : _spring,
        _pos.value,
        to.toDouble(),
        _pos.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _pos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    if (_nativeSupported) {
      return ValueListenableBuilder<bool>(
        valueListenable: liquidGlassN,
        builder: (context, glassOn, _) {
          if (!glassOn) return _drawnBar(context, rtl);
          final dark = Theme.of(context).brightness == Brightness.dark;
          return SizedBox(
            height: 70,
            child: UiKitView(
              viewType: 'anivio/native-glass-tab-bar',
              creationParams: <String, Object?>{
                'index': widget.index,
                'rtl': rtl,
                'dark': dark,
              },
              creationParamsCodec: const StandardMessageCodec(),
              onPlatformViewCreated: (id) {
                final ch = MethodChannel('anivio/native-glass-tab-bar/$id');
                _nativeChannel = ch;
                ch.setMethodCallHandler((call) async {
                  if (call.method == 'onSelect' && call.arguments is int) {
                    widget.onChanged(call.arguments as int);
                  }
                });
              },
            ),
          );
        },
      );
    }
    return _drawnBar(context, rtl);
  }

  Widget _drawnBar(BuildContext context, bool rtl) {
    // Brightness from the app theme, never the platform: the app is dark by
    // default even on a light-mode phone, so a platform-light capsule on the
    // black app was the bug.
    final b = Theme.of(context).brightness;
    // The approved capsule: radius 26, height 70 with padding 5, and a
    // 64px-wide lens 58 tall inset 6. The lens is NOT clipped, so it runs
    // over the bar's rounded ends the way his does.
    const barH = 70.0;
    const barRadius = AnivioCapsule.radius;
    const pad = 5.0;
    const lensW = AnivioCapsule.lensWidth;
    const lensH = 58.0; // inset 6 top and bottom in his bar
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final slot = (w - pad * 2) / _tabs.length;
        double dir(double f) => rtl ? -f : f;
        // left edge of the slot for reading-order fraction f
        double slotLeft(double f) =>
            rtl ? (w - pad - slot) - f * slot : pad + f * slot;

        return SizedBox(
          height: barH,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) {
              final x = d.localPosition.dx;
              final f = rtl ? (w - pad - x) / slot : (x - pad) / slot;
              final i = f.floor().clamp(0, _tabs.length - 1);
              widget.onChanged(i);
              _settle(i);
            },
            onHorizontalDragStart: (_) {
              _dragging = true;
              _pos.stop();
            },
            onHorizontalDragUpdate: (d) {
              _pos.value = (_pos.value + dir(d.delta.dx) / slot).clamp(
                -0.15,
                _tabs.length - 1 + 0.15,
              );
            },
            onHorizontalDragEnd: (_) {
              _dragging = false;
              final i = _pos.value.round().clamp(0, _tabs.length - 1);
              widget.onChanged(i);
              _settle(i);
            },
            // The glass is clipped to the stadium; the lens and the icons are
            // not, because his lens runs over the rounded ends.
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // The capsule surface. Solid by default (black unless the
                // user picked dark/crimson in Appearance). Liquid Glass
                // on frosts whichever colour is chosen — plain glass for
                // the glassy colour, a frosted tint of the solid colour
                // otherwise — in the Appearance style, so both the
                // toggle and داكن/متوازن/حيوي visibly apply.
                Positioned.fill(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(barRadius),
                    child: AnimatedBuilder(
                      animation: Listenable.merge([
                        navColourN,
                        liquidGlassN,
                        liquidGlassStyleN,
                      ]),
                      builder: (context, _) {
                        final fill = navBarFill(navColourN.value);
                        if (!liquidGlassN.value) {
                          return ColoredBox(color: fill ?? navSwatchBlack);
                        }
                        final style = liquidGlassStyleN.value;
                        return Stack(
                          children: [
                            Positioned.fill(
                              child: FrostedBase(
                                radius: barRadius,
                                brightness: b,
                                style: style,
                                base: fill,
                              ),
                            ),
                            if (style == 2)
                              Positioned.fill(
                                child: LiquidGlass(
                                  appearance: AppGlass.neutral(
                                    b,
                                    style: style,
                                    base: fill,
                                  ),
                                  shape: LiquidRoundedSuperellipse(
                                    borderRadius: barRadius,
                                  ),
                                  child: const SizedBox.expand(),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
                // Crimson lens, solid, no shadow, the way his resolves.
                AnimatedBuilder(
                  animation: _pos,
                  builder: (context, _) {
                    final f = _pos.value.clamp(-0.08, _tabs.length - 1 + 0.08);
                    final ow = lensW < slot ? lensW : slot;
                    const oh = lensH;
                    final cx = slotLeft(f) + slot / 2;
                    return Positioned(
                      left: cx - ow / 2,
                      top: (barH - oh) / 2,
                      width: ow,
                      height: oh,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(oh / 2),
                          color: AppColors.crimson,
                          border: Border.all(
                            color: AppColors.crimsonLight.withValues(
                              alpha: 0.55,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                // Icons and labels above the glass.
                for (var i = 0; i < _tabs.length; i++)
                  Positioned(
                    left: slotLeft(i.toDouble()),
                    top: 0,
                    width: slot,
                    height: barH,
                    child: Semantics(
                      button: true,
                      selected: i == widget.index,
                      label: _tabs[i].label,
                      onTap: () {
                        widget.onChanged(i);
                        _settle(i);
                      },
                      child: ExcludeSemantics(
                        child: AnimatedBuilder(
                          animation: Listenable.merge([
                            _pos,
                            navColourN,
                            liquidGlassN,
                            liquidGlassStyleN,
                          ]),
                          builder: (context, _) {
                            final on = (_pos.value - i).abs() < 0.5;
                            // Icon ink follows the surface actually painted:
                            // solid fills and dark glass carry white icons;
                            // light glass (a pale frosted tint in light
                            // mode) carries ink. The fill is composited over
                            // the app background to judge it.
                            final base = navBarFill(navColourN.value);
                            final Color surface;
                            if (!liquidGlassN.value) {
                              surface = base ?? navSwatchBlack;
                            } else {
                              final fill = liquidGlassSpec(
                                style: liquidGlassStyleN.value,
                                brightness: b,
                                base: base,
                              ).fill;
                              surface = Color.alphaBlend(
                                fill,
                                b == Brightness.dark
                                    ? const Color(0xFF050505)
                                    : const Color(0xFFF6F3EE),
                              );
                            }
                            final ink = surface.computeLuminance() > 0.35
                                ? AppColors.lightInk
                                : const Color(0xFFFFFFFF);
                            final color = on
                                ? const Color(0xFFFFFFFF)
                                : ink.withValues(alpha: 0.62);
                            final icon = SvgPicture.asset(
                              'assets/hero/${_tabs[i].icon}.svg',
                              width: 23,
                              height: 23,
                              colorFilter: ColorFilter.mode(
                                color,
                                BlendMode.srcIn,
                              ),
                            );
                            if (!widget.showLabels) return Center(child: icon);
                            // .bottomnav button: icon over a 10.5 label, gap 2.
                            return Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                icon,
                                const SizedBox(height: 2),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    _tabs[i].label,
                                    maxLines: 1,
                                    softWrap: false,
                                    style: TextStyle(
                                      color: color,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w700,
                                      decoration: TextDecoration.none,
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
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
