import 'dart:io' show Platform;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart' show kIsWeb;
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
class NativeGlassBackground extends StatelessWidget {
  const NativeGlassBackground({
    super.key,
    required this.radius,
    required this.child,
    required this.fallback,
    this.crimsonTint = false,
    this.interactive = false,
  });

  final double radius;
  final Widget child;
  final Widget fallback;
  final bool crimsonTint;
  final bool interactive;

  @override
  Widget build(BuildContext context) {
    ensureNativeGlassSupport();
    return AnimatedBuilder(
      animation: Listenable.merge([nativeGlassSupportedN, liquidGlassN]),
      builder: (context, _) {
        if (!nativeGlassActive) return fallback;
        final dark = Theme.of(context).brightness == Brightness.dark;
        final r = BorderRadius.circular(radius);
        return Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: r,
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        // Translucent only: content behind must show
                        // through; selected crimson stays a tint, never
                        // a solid fill over icons/labels.
                        // Visible over the near-black app: a top-light
                        // sheen gradient, not a flat 8% wash — over
                        // #050505 the old fill read as opaque dark,
                        // so details tabs looked un-glassed on device.
                        gradient: crimsonTint
                            ? const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0x8CFB7185), Color(0x59E11D48)],
                              )
                            : LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: dark
                                    ? const [
                                        Color(0x33FFFFFF),
                                        Color(0x14FFFFFF),
                                        Color(0x0AFFFFFF),
                                      ]
                                    : const [
                                        Color(0x59FFFFFF),
                                        Color(0x26FFFFFF),
                                        Color(0x14FFFFFF),
                                      ],
                                stops: const [0, 0.45, 1],
                              ),
                        borderRadius: r,
                        border: Border.all(
                          color: crimsonTint
                              ? const Color(0x80FFFFFF)
                              : (dark
                                    ? const Color(0x59FFFFFF)
                                    : const Color(0x40000000)),
                          width: 1.2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            child,
            // Rim + top sheen ABOVE the child: several callers hand in
            // a child with its own near-opaque decoration (player
            // sheet, reader panel, search bar), which hid the glass
            // painted behind it. The overlay is what makes those
            // surfaces read as glass; it never takes pointers.
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: r,
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x24FFFFFF), Color(0x00FFFFFF)],
                      stops: [0, 0.5],
                    ),
                    border: radius > 0
                        ? Border.all(
                            color: dark
                                ? const Color(0x40FFFFFF)
                                : const Color(0x2E000000),
                            width: 1,
                          )
                        : null,
                  ),
                ),
              ),
            ),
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
  @override
  void didUpdateWidget(NativeAppleSwitch old) {
    super.didUpdateWidget(old);
    _channel?.invokeMethod('setValue', <String, Object?>{
      'value': widget.value,
      'enabled': widget.onChanged != null,
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 51,
      height: 44,
      child: UiKitView(
        viewType: 'anivio/native-switch',
        creationParams: <String, Object?>{
          'value': widget.value,
          'enabled': widget.onChanged != null,
          'label': widget.label,
        },
        creationParamsCodec: const StandardMessageCodec(),
        onPlatformViewCreated: (id) {
          _channel = MethodChannel('anivio/native-switch/$id')
            ..setMethodCallHandler((call) async {
              if (call.method == 'onChanged') {
                widget.onChanged?.call(call.arguments == true);
              }
            });
        },
      ),
    );
  }
}
