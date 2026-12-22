/// Mia writes her reply — Sumi-e variant (Hamza's choice, 2026-12-20,
/// variant 1 of the six luxury brush previews).
///
/// Mia herself descends from her avatar, takes a Japanese calligraphy
/// brush with a sakura character, and writes the reply word by word:
/// her whole body travels along each line following the current word,
/// face and eyes turned down toward the brush tip (never at the
/// viewer), an ink stroke is drawn under the words she has written,
/// petals shed behind her, and at the end she returns to her avatar
/// spot. Tapping the bubble reveals the full reply instantly;
/// tapping Mia makes her bounce happily (her own tap petals too).
///
/// The backend reply arrives whole (no token streaming endpoint), so
/// the reveal is paced locally over the received text. The full text
/// height is reserved from the first frame, so the bubble never
/// jumps while she writes. Reduced motion shows the reply at once.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'anivio_tokens.dart';
import 'mia_character.dart';

class MiaWritingText extends StatefulWidget {
  const MiaWritingText({
    super.key,
    required this.text,
    required this.style,
    this.animate = true,
    this.onDone,
    this.initialProgress = 0,
    this.onProgress,
  });

  final String text;
  final TextStyle style;

  /// Only the newest reply writes itself; history renders complete.
  final bool animate;
  final VoidCallback? onDone;

  /// Where a previous mount of this same reply stopped (0..1), so
  /// scrolling the bubble off-screen and back resumes the writing
  /// instead of replaying it from the first word.
  final double initialProgress;

  /// Reports writing progress (0..1) as words land, for resume.
  final ValueChanged<double>? onProgress;

  @override
  State<MiaWritingText> createState() => _MiaWritingTextState();
}

class _MiaWritingTextState extends State<MiaWritingText>
    with SingleTickerProviderStateMixin {
  static const _descendMs = 480.0;
  static const _returnMs = 420.0;

  late final List<Match> _words = RegExp(r'\S+')
      .allMatches(widget.text)
      .toList();
  // Total writing time is capped (~4.2s + descend/return) however
  // long the reply is: the old 34ms/word floor made a 300-word
  // reply take ~11 seconds to write.
  late final double _perWordMs = _words.isEmpty
      ? 90
      : (4200 / _words.length).clamp(8.0, 105.0);
  late final double _totalMs =
      _descendMs + _words.length * _perWordMs + _returnMs;

  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: _totalMs.round()),
  );

  bool _revealedAll = false;
  bool _done = false;
  DateTime? _miaTappedAt;

  /// Word-box cache: TextPainter layout is the expensive part of a
  /// writing frame, and the boxes only depend on (text, width, style),
  /// so they are measured once and reused on every animation tick.
  /// A different text, bubble width (rotation/resize) or style
  /// re-measures exactly once.
  String? _boxText;
  double? _boxWidth;
  TextStyle? _boxStyle;
  List<Rect>? _boxCache;

  /// Paragraph split, likewise fixed for a given text.
  String? _paraText;
  List<String>? _paraCache;

  /// Visible-paragraphs widget cache: the animation clock ticks at
  /// frame rate for Mia's overlay, but the text itself only changes
  /// when a new word lands — reusing the identical widget keeps
  /// Flutter from rebuilding/re-laying-out the paragraphs per frame.
  int? _paraShown;
  Widget? _paraWidget;
  Widget? _reservedWidget;

  List<String> get _paragraphList {
    if (_paraCache == null || _paraText != widget.text) {
      _paraText = widget.text;
      _paraCache = widget.text.split(RegExp(r'\n\s*\n'));
    }
    return _paraCache!;
  }

  bool get _reduced => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  bool get _active => widget.animate && !_reduced && !_revealedAll;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _clock.value = widget.initialProgress.clamp(0.0, 1.0);
      _clock.addListener(_reportProgress);
      // Start after first frame so MediaQuery (reduced motion) is read
      // in build; if reduced, build shows everything and the clock
      // simply never matters.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_reduced && !_done) _clock.forward();
      });
    }
    _clock.addStatusListener((s) {
      if (s == AnimationStatus.completed && !_done) {
        _done = true;
        widget.onDone?.call();
        if (mounted) setState(() {});
      }
    });
  }

  int _lastReportedShown = -1;

  void _reportProgress() {
    final (shown, _) = _progress(_clock.value * _totalMs);
    if (shown == _lastReportedShown) return;
    _lastReportedShown = shown;
    widget.onProgress?.call(_clock.value);
  }

  @override
  void dispose() {
    _clock.removeListener(_reportProgress);
    _clock.dispose();
    super.dispose();
  }

  void _revealAll() {
    if (_done || _revealedAll) return;
    setState(() {
      _revealedAll = true;
      _done = true;
    });
    _clock.stop();
    widget.onDone?.call();
  }

  /// Words visible at [elapsedMs], and the index Mia is writing now.
  (int, int) _progress(double elapsedMs) {
    if (!_active || _done) return (_words.length, _words.length - 1);
    final writing = elapsedMs - _descendMs;
    if (writing <= 0) return (0, 0);
    final n = (writing / _perWordMs).floor().clamp(0, _words.length);
    return (n, math.min(n, _words.length - 1));
  }

  String _visibleText(int count) {
    if (count >= _words.length) return widget.text;
    if (count <= 0) return '';
    return widget.text.substring(0, _words[count - 1].end);
  }

  @override
  Widget build(BuildContext context) {
    final paragraphs = _paragraphList;
    return Semantics(
      label: widget.text,
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _active && !_done ? _revealAll : null,
          child: AnimatedBuilder(
            animation: _clock,
            builder: (context, _) {
              final elapsed = _clock.value * _totalMs;
              final (shown, current) = _progress(elapsed);
              final writing = _active && !_done;
              if (_paraShown != shown || _paraWidget == null) {
                _paraShown = shown;
                _paraWidget = _paragraphs(
                  paragraphs,
                  _visibleText(shown),
                  full: !writing,
                );
              }
              return LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  // History / reduced-motion / finished bubbles never
                  // show the overlay, so never measure word boxes.
                  final boxes = writing ? _wordBoxes(width) : const <Rect>[];
                  return Stack(
                    clipBehavior: Clip.none,
                    children: [
                      // Reserved full height: no layout jump.
                      _reservedWidget ??= Opacity(
                        opacity: 0,
                        child: _paragraphs(paragraphs, widget.text),
                      ),
                      if (writing && boxes.isNotEmpty)
                        Positioned.fill(
                          child: CustomPaint(
                            painter: _InkPainter(
                              boxes: boxes,
                              shown: shown,
                              color: AnivioColour.ink,
                              accent: AnivioColour.accent,
                            ),
                          ),
                        ),
                      _paraWidget!,
                      if (writing && boxes.isNotEmpty)
                        _miaOverlay(boxes, current, elapsed, width),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _paragraphs(
    List<String> paragraphs,
    String visible, {
    bool full = false,
  }) {
    // Paragraph structure is preserved by rendering the visible slice
    // split the same way; the reserved copy uses the full text.
    final parts = full ? paragraphs : visible.split(RegExp(r'\n\s*\n'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < parts.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          Text(parts[i], style: widget.style),
        ],
      ],
    );
  }

  /// Real word boxes from the same style/width the bubble renders,
  /// paragraph by paragraph with the bubble's 8px paragraph gap.
  List<Rect> _wordBoxes(double width) {
    final cached = _boxCache;
    if (cached != null &&
        _boxText == widget.text &&
        _boxWidth == width &&
        _boxStyle == widget.style) {
      return cached;
    }
    final boxes = <Rect>[];
    var y = 0.0;
    for (final para in _paragraphList) {
      final painter = TextPainter(
        text: TextSpan(text: para, style: widget.style),
        textDirection: TextDirection.rtl,
      )..layout(maxWidth: width);
      for (final m in RegExp(r'\S+').allMatches(para)) {
        final sel = painter.getBoxesForSelection(
          TextSelection(baseOffset: m.start, extentOffset: m.end),
        );
        if (sel.isNotEmpty) {
          final b = sel.first.toRect();
          boxes.add(Rect.fromLTWH(b.left, b.top + y, b.width, b.height));
        }
      }
      y += painter.height + 8;
      painter.dispose();
    }
    _boxText = widget.text;
    _boxWidth = width;
    _boxStyle = widget.style;
    _boxCache = boxes;
    return boxes;
  }

  Widget _miaOverlay(
    List<Rect> boxes,
    int current,
    double elapsed,
    double width,
  ) {
    const miaSize = 54.0;
    final word = boxes[current.clamp(0, boxes.length - 1)];
    // Brush tip at the word's writing edge (RTL: words advance
    // right-to-left, tip near the word's left-bottom). Mia's body
    // sits above the line, leaning into her travel direction.
    final tip = Offset(word.left + 4, word.bottom - 2);
    var miaPos = Offset(
      (tip.dx - miaSize * .18).clamp(-8.0, width - miaSize + 8),
      tip.dy - miaSize * 1.28,
    );
    var scale = 1.0;
    var opacity = 1.0;
    // Descend from the avatar corner (top start = right in RTL).
    if (elapsed < _descendMs) {
      final t = Curves.easeOutBack.transform(
        (elapsed / _descendMs).clamp(0, 1),
      );
      final from = Offset(width - miaSize, -miaSize * .9);
      miaPos = Offset.lerp(from, miaPos, t)!;
      scale = .45 + .55 * t;
    }
    // Return to the avatar spot at the end.
    final returnStart = _totalMs - _returnMs;
    if (elapsed > returnStart) {
      final t = Curves.easeInCubic.transform(
        ((elapsed - returnStart) / _returnMs).clamp(0, 1),
      );
      final to = Offset(width - miaSize, -miaSize * .9);
      miaPos = Offset.lerp(miaPos, to, t)!;
      scale = 1 - .55 * t;
      opacity = 1 - t;
    }
    // Per-word bob + happy bounce when tapped.
    final bob = math.sin(elapsed / _perWordMs * math.pi) * 2.2;
    var bounce = 0.0;
    if (_miaTappedAt != null) {
      final age = DateTime.now().difference(_miaTappedAt!).inMilliseconds;
      if (age < 650) bounce = -math.sin(age / 650 * math.pi) * 12;
    }
    final lean = -0.07 + math.sin(elapsed / 420) * 0.02;
    return Positioned(
      left: miaPos.dx,
      top: miaPos.dy + bob + bounce,
      child: Opacity(
        opacity: opacity.clamp(0, 1),
        child: Transform.rotate(
          angle: lean,
          child: Transform.scale(
            scale: scale,
            child: SizedBox(
              width: miaSize + 26,
              height: miaSize * 384 / 340 + 30,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Brush behind her hand, tip reaching the word.
                  Positioned(
                    left: miaSize * .42,
                    top: miaSize * .52,
                    child: CustomPaint(
                      size: const Size(34, 58),
                      painter: _BrushPainter(sway: math.sin(elapsed / 300)),
                    ),
                  ),
                  MiaCharacter(
                    state: MiaCharacterState.writing,
                    size: miaSize,
                    gaze: const Offset(-9, 12),
                    semanticLabel: null,
                    onTap: () => setState(() => _miaTappedAt = DateTime.now()),
                  ),
                  // Shed petals trailing behind her.
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _PetalTrailPainter(elapsedMs: elapsed),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Sumi-e ink stroke under the words already written, with ink dots.
class _InkPainter extends CustomPainter {
  const _InkPainter({
    required this.boxes,
    required this.shown,
    required this.color,
    required this.accent,
  });
  final List<Rect> boxes;
  final int shown;
  final Color color, accent;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < shown && i < boxes.length; i++) {
      final b = boxes[i];
      final fresh = i == shown - 1;
      paint
        ..strokeWidth = fresh ? 3.2 : 2.2
        ..color = (fresh ? accent : color).withValues(alpha: fresh ? .55 : .20);
      final y = b.bottom + 1.5;
      canvas.drawLine(Offset(b.right - 2, y), Offset(b.left + 2, y), paint);
      if (i % 4 == 3) {
        canvas.drawCircle(
          Offset(b.left + 1, y + 3),
          1.4,
          Paint()..color = color.withValues(alpha: .3),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_InkPainter old) =>
      old.shown != shown || !identical(old.boxes, boxes);
}

/// Japanese calligraphy brush: bamboo handle, ferrule, tapered
/// bristles, and a sakura flower at the top of the handle.
class _BrushPainter extends CustomPainter {
  const _BrushPainter({required this.sway});
  final double sway;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.translate(size.width / 2, 0);
    canvas.rotate(-0.5 + sway * 0.05);
    // Handle.
    canvas.drawLine(
      const Offset(0, 2),
      const Offset(0, 30),
      Paint()
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF8A5A33),
    );
    canvas.drawLine(
      const Offset(-1.2, 4),
      const Offset(-1.2, 28),
      Paint()
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFC89B6A),
    );
    // Ferrule.
    canvas.drawRect(
      const Rect.fromLTWH(-3.4, 29, 6.8, 6),
      Paint()..color = const Color(0xFF3A3A42),
    );
    // Bristles tapering to the ink tip.
    final bristles = Path()
      ..moveTo(-3.4, 35)
      ..cubicTo(-3, 46, -1.2, 53, 0, 58)
      ..cubicTo(1.2, 53, 3, 46, 3.4, 35)
      ..close();
    canvas.drawPath(bristles, Paint()..color = const Color(0xFF171114));
    canvas.drawPath(
      Path()
        ..moveTo(-1.4, 36)
        ..cubicTo(-1, 46, -.4, 52, 0, 57)
        ..cubicTo(.8, 50, 1.4, 43, 1.6, 36)
        ..close(),
      Paint()..color = const Color(0xFFE11D48).withValues(alpha: .35),
    );
    // Sakura at the top of the handle.
    for (var i = 0; i < 5; i++) {
      canvas.save();
      canvas.translate(0, 1);
      canvas.rotate(i * 72 * math.pi / 180);
      canvas.drawOval(
        Rect.fromCenter(center: const Offset(0, -4.6), width: 5.4, height: 8),
        Paint()..color = const Color(0xFFFDA4AF),
      );
      canvas.restore();
    }
    canvas.drawCircle(
      const Offset(0, 1),
      1.8,
      Paint()..color = const Color(0xFFFFF3E2),
    );
  }

  @override
  bool shouldRepaint(_BrushPainter old) => old.sway != sway;
}

/// A few petals shed behind Mia while she writes.
class _PetalTrailPainter extends CustomPainter {
  const _PetalTrailPainter({required this.elapsedMs});
  final double elapsedMs;

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 6; i++) {
      final p = ((elapsedMs / 1400) + i / 6) % 1.0;
      final x = size.width * .72 + math.sin((p + i) * 6) * 9 + p * 14;
      final y = 6 + p * (size.height - 16);
      final alpha = (1 - p) * .75;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(p * 5 + i);
      canvas.drawOval(
        Rect.fromCenter(center: Offset.zero, width: 5, height: 7.5),
        Paint()..color = const Color(0xFFFDA4AF).withValues(alpha: alpha),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_PetalTrailPainter old) => old.elapsedMs != elapsedMs;
}
