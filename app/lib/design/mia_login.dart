/// Mia on the login screen — her approved new identity
/// (anivio-mia-new-identity-preview, approved 2026-12-17), replacing
/// the old portrait and cover-eyes video everywhere.
///
/// States, exactly as the preview: idle (breathing, blink, sakura
/// sway), user (attentive, eyes follow the caret), cover (her small
/// hands cover her eyes and she peeks at the password every few
/// seconds, sakura bowing shyly), peek (hands lowered, shy look),
/// error (sad, sakura wilts), success (happy jump, sakura blooms and
/// sheds petals). Tapping her spins the sakura.
library;

import 'package:material_ui/material_ui.dart';

import 'anivio_design_system.dart';
import 'mia_character.dart';

enum MiaLoginState { idle, user, cover, peek, error, success }

class MiaLoginMedallion extends StatefulWidget {
  const MiaLoginMedallion({
    super.key,
    required this.state,
    this.gaze = Offset.zero,
    this.size = AnivioMiaLogin.medallion,
    this.reducedMotion,
  });

  final MiaLoginState state;

  /// Iris offset in preview units, e.g. caret follow while typing
  /// the username.
  final Offset gaze;
  final double size;
  final bool? reducedMotion;

  @override
  State<MiaLoginMedallion> createState() => MiaLoginMedallionState();
}

class MiaLoginMedallionState extends State<MiaLoginMedallion> {
  /// Kept for the account screen's first-touch call. The new Mia is
  /// painted, not a video, so there is nothing to prime.
  Future<void> prime() async {}

  @override
  Widget build(BuildContext context) {
    final (state, gaze) = switch (widget.state) {
      MiaLoginState.idle => (MiaCharacterState.idle, Offset.zero),
      MiaLoginState.user => (MiaCharacterState.listening, widget.gaze),
      MiaLoginState.cover => (MiaCharacterState.cover, Offset.zero),
      // Password visible: hands down, shy sideways look, as previewed.
      MiaLoginState.peek => (MiaCharacterState.idle, const Offset(-11, 9)),
      MiaLoginState.error => (MiaCharacterState.sad, Offset.zero),
      MiaLoginState.success => (MiaCharacterState.success, Offset.zero),
    };
    return AnimatedSize(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOut,
      child: MiaCharacter(
        state: state,
        gaze: gaze,
        size: widget.size,
        reducedMotion: widget.reducedMotion,
        semanticLabel: 'ميا',
      ),
    );
  }
}
