/// Mia's floating icon — her approved new identity
/// (anivio-mia-new-identity-preview): soft black body, crimson edges,
/// cream face, sakura on her antenna. The old 02 soft-square artwork
/// medallion is gone; this renders [MiaCharacter] directly, exactly
/// as the preview's floating icon above the capsule.
library;

import 'package:material_ui/material_ui.dart';

import 'mia_character.dart';

/// Visual states Mia can be in.
enum MiaState { idle, tapped, listening, thinking, speaking, success }

/// ANIVIO palette used by Mia.
abstract final class MiaColors {
  static const background = Color(0xFF050505);
  static const surface = Color(0xFF101013);
  static const surfaceRaised = Color(0xFF17171C);
  static const crimson = Color(0xFFE11D48);
  static const crimsonSoft = Color(0xFFFB7185);
  static const burgundy = Color(0xFF7F1D2D);
  static const pinkHighlight = Color(0xFFF9A8C9);
  static const ink = Color(0xFFF5F3F4);
  static const muted = Color(0xFFA7A3AB);
}

class MiaAssistantIcon extends StatelessWidget {
  const MiaAssistantIcon({
    super.key,
    this.state = MiaState.idle,
    this.size = 56,
    this.onTap,
    this.speechLevel = 0,
    this.reducedMotion,
    this.semanticLabel = 'ميا، مساعدة Anivio',
  });

  final MiaState state;

  /// Width of the character; height follows her preview ratio.
  final double size;
  final VoidCallback? onTap;

  /// Kept for call-site compatibility; her talking state carries the
  /// rhythm itself, as in the preview.
  final double speechLevel;
  final bool? reducedMotion;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return MiaCharacter(
      state: switch (state) {
        MiaState.idle || MiaState.tapped => MiaCharacterState.idle,
        MiaState.listening => MiaCharacterState.listening,
        MiaState.thinking => MiaCharacterState.thinking,
        MiaState.speaking => MiaCharacterState.talking,
        MiaState.success => MiaCharacterState.success,
      },
      size: size,
      onTap: onTap,
      reducedMotion: reducedMotion,
      semanticLabel: semanticLabel,
    );
  }
}
