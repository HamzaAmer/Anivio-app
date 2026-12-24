import 'dart:io' show Platform;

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

/// Apple's Liquid Glass as a background layer behind [child]: refraction,
/// specular highlight and morphing are the system's, not a drawn imitation.
/// When native glass is not active, [fallback] paints instead (the drawn
/// frosted/flat surface), so Android, older iOS and glass-off are unchanged.
///
/// The platform view sits behind the Flutter content and refracts what is
/// behind the surface, the same way the native tab bar does. It never
/// intercepts touches.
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

  /// Painted when native glass is inactive; receives [child] already
  /// wrapped the drawn way by the caller.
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
        return Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: UiKitView(
                  viewType: 'anivio/native-glass-surface',
                  creationParams: <String, Object?>{
                    'radius': radius,
                    'dark': dark,
                    'crimson': crimsonTint,
                    'interactive': interactive,
                  },
                  creationParamsCodec: const StandardMessageCodec(),
                ),
              ),
            ),
            child,
          ],
        );
      },
    );
  }
}
