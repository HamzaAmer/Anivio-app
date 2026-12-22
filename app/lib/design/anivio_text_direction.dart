// Paragraph direction for free-text fields (search, composer, comments).
//
// The app shell is RTL, and a Latin title typed into an RTL paragraph
// loses its trailing space visually: the space is a neutral character,
// so the bidi algorithm parks it at the paragraph edge and the cursor
// sits back against the last letter until the next letter arrives
// (Hamza, 2026-12-21: «المسافة تختفي وترجع كأنها مش مسافة»).
//
// The fix is the standard first-strong-character rule: the paragraph
// direction follows the first strong letter typed — Latin (anime
// titles are English) reads LTR, Arabic reads RTL, and mixed text
// keeps the direction it started in. Digits and punctuation are
// neutral and never decide. Empty text keeps the Arabic hint's RTL.
import 'package:flutter/widgets.dart';

/// Direction for [text] by its first strong character, or [fallback]
/// (the Arabic hint's RTL) while nothing strong has been typed yet.
TextDirection anivioDirectionForText(
  String text, {
  TextDirection fallback = TextDirection.rtl,
}) {
  for (final rune in text.runes) {
    if (_isArabic(rune)) return TextDirection.rtl;
    if (_isLatin(rune)) return TextDirection.ltr;
  }
  return fallback;
}

bool _isArabic(int r) =>
    (r >= 0x0600 && r <= 0x06FF) || // Arabic
    (r >= 0x0750 && r <= 0x077F) || // Arabic Supplement
    (r >= 0x08A0 && r <= 0x08FF) || // Arabic Extended-A
    (r >= 0xFB50 && r <= 0xFDFF) || // Arabic Presentation Forms-A
    (r >= 0xFE70 && r <= 0xFEFF); // Arabic Presentation Forms-B

bool _isLatin(int r) =>
    (r >= 0x41 && r <= 0x5A) || // A-Z
    (r >= 0x61 && r <= 0x7A) || // a-z
    (r >= 0x00C0 && r <= 0x024F); // Latin-1 letters + Latin Extended-A/B

/// Rebuilds [builder] with the field's current paragraph direction as
/// the controller's text changes, so a field can set its
/// `textDirection`/`textAlign` from the first strong character typed
/// instead of inheriting the shell's RTL for Latin text.
class AnivioAutoDirection extends StatelessWidget {
  const AnivioAutoDirection({
    super.key,
    required this.controller,
    this.child,
    this.builder,
    this.fallback = TextDirection.rtl,
  }) : assert(child != null || builder != null);

  final TextEditingController controller;

  /// A field with no explicit `textDirection`/`textAlign`: it inherits
  /// this direction, and its start alignment follows it.
  final Widget? child;

  /// For a field that sets `textDirection`/`textAlign` explicitly.
  final Widget Function(TextDirection direction)? builder;
  final TextDirection fallback;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (_, value, _) {
        final direction = anivioDirectionForText(
          value.text,
          fallback: fallback,
        );
        final build = builder;
        if (build != null) return build(direction);
        return Directionality(textDirection: direction, child: child!);
      },
    );
  }
}

/// Start alignment matching [direction]: right for Arabic, left for
/// Latin — the side the first character and the cursor sit on.
TextAlign anivioAlignForDirection(TextDirection direction) =>
    direction == TextDirection.rtl ? TextAlign.right : TextAlign.left;
