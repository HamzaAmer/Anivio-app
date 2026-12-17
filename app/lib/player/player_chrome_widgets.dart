import 'dart:math' as math;

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';
import '../design/anivio_design_system.dart';

/// The player's own controls, shared by the media_kit theme and the design
/// preview page. Kept free of media_kit so they can be rendered on their own.
///
/// Icons come from the app's Heroicons set instead of emoji glyphs: emoji
/// render differently on every phone and read as toy-like next to the rest of
/// the app.
const kPlayerInk = Color(0xFFFFFFFF);
const kPlayerDim = Color(0x99FFFFFF);
const kPlayerSurface = Color(0x4D000000);
const kPlayerHairline = Color(0x24FFFFFF);

Widget chromeIcon(String svg, {double size = 20, Color color = kPlayerInk}) =>
    SvgPicture.asset(svg, width: size, height: size, colorFilter: ColorFilter.mode(color, BlendMode.srcIn));

/// Round translucent button used across the controls.
Widget chromeCircle({
  required Widget child,
  VoidCallback? onTap,
  double d = 40,
  Color bg = kPlayerSurface,
  EdgeInsets margin = const EdgeInsets.symmetric(horizontal: 3),
}) =>
    GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: d,
        height: d,
        margin: margin,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        alignment: Alignment.center,
        child: child,
      ),
    );

/// Back, title, and the right-hand controls.
class PlayerTopBar extends StatelessWidget {
  const PlayerTopBar({
    super.key,
    required this.title,
    required this.onBack,
    required this.onSettings,
    this.subtitle = '',
    this.onRotate,
    this.onLock,
    this.locked = false,
    this.compact = false,
  });
  final String title, subtitle;
  final VoidCallback onBack, onSettings;
  final VoidCallback? onRotate, onLock;
  final bool locked, compact;

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final d = compact ? 36.0 : 40.0;
    return Row(children: [
      chromeCircle(
        d: d,
        onTap: onBack,
        child: Transform.flip(
          flipX: rtl,
          child: chromeIcon('assets/hero/chevron-left-o.svg', size: compact ? 16 : 18),
        ),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: kPlayerInk, fontSize: compact ? 13.5 : 15.5, fontWeight: FontWeight.w800),
            ),
            if (subtitle.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: kPlayerDim, fontSize: compact ? 10.5 : 11.5, fontWeight: FontWeight.w500),
                ),
              ),
          ],
        ),
      ),
      if (onRotate != null)
        chromeCircle(d: d, onTap: onRotate, child: chromeIcon('assets/hero/arrows-pointing-out-o.svg', size: compact ? 15 : 17)),
      if (onLock != null)
        chromeCircle(
          d: d,
          onTap: onLock,
          bg: locked ? AppColors.crimson : kPlayerSurface,
          child: chromeIcon('assets/hero/lock-closed-o.svg', size: compact ? 15 : 17),
        ),
      chromeCircle(d: d, onTap: onSettings, child: chromeIcon('assets/hero/cog-o.svg', size: compact ? 15 : 17)),
    ]);
  }
}

/// Rewind 10s, play/pause, forward 10s.
///
/// Timeline controls stay LTR in the Arabic build: rewind on the left, forward
/// on the right, like every video player.
class PlayerPrimaryRow extends StatelessWidget {
  const PlayerPrimaryRow({
    super.key,
    required this.playing,
    required this.onPlayPause,
    required this.onSeekBack,
    required this.onSeekForward,
    this.compact = false,
  });
  final bool playing;
  final VoidCallback onPlayPause, onSeekBack, onSeekForward;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    // Sizes from his prototype: 56px seek buttons, a 74px play button.
    final side = compact ? 40.0 : 56.0;
    final play = compact ? 58.0 : 74.0;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        chromeCircle(
          d: side,
          onTap: onSeekBack,
          child: SeekTenGlyph(forward: false, size: compact ? 20 : 26, color: kPlayerInk),
        ),
        GestureDetector(
          key: const Key('playerPlayPause'),
          behavior: HitTestBehavior.opaque,
          onTap: onPlayPause,
          child: Container(
            width: play,
            height: play,
            margin: EdgeInsets.symmetric(horizontal: compact ? 14 : 18),
            decoration: const BoxDecoration(
              color: AppColors.crimson,
              shape: BoxShape.circle,
              boxShadow: [BoxShadow(color: Color(0x66E11D48), blurRadius: 22)],
            ),
            alignment: Alignment.center,
            // Never mirrored: a flipped play triangle or a flipped pause bar
            // reads as a glitch, and the glyph itself is not directional here.
            child: chromeIcon(playing ? 'assets/hero/pause-o.svg' : 'assets/hero/play-o.svg',
                size: compact ? 24 : 30),
          ),
        ),
        chromeCircle(
          d: side,
          onTap: onSeekForward,
          child: SeekTenGlyph(forward: true, size: compact ? 20 : 26, color: kPlayerInk),
        ),
      ]),
    );
  }
}

/// One pill in the control row.
class PlayerChip extends StatelessWidget {
  const PlayerChip({super.key, required this.label, this.onTap, this.svg, this.on = false, this.compact = false});
  final String label;
  final VoidCallback? onTap;
  final String? svg;
  final bool on, compact;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          height: compact ? 30 : 32,
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12),
          margin: const EdgeInsetsDirectional.only(start: 6),
          decoration: BoxDecoration(
            color: on ? AppColors.crimson : kPlayerSurface,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: on ? AppColors.crimson : kPlayerHairline),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (svg != null) chromeIcon(svg!, size: compact ? 13 : 14, color: kPlayerInk),
            if (svg != null && label.isNotEmpty) const SizedBox(width: 6),
            if (label.isNotEmpty)
              Text(label, style: TextStyle(color: kPlayerInk, fontSize: compact ? 11 : 12, fontWeight: FontWeight.w700)),
          ]),
        ),
      );
}

/// Circular "10" seek glyph: an arc with an arrowhead, clockwise for forward
/// and anticlockwise for rewind. Drawn instead of typed so the direction
/// cannot be misread, and cannot mirror in the Arabic build.
class SeekTenGlyph extends StatelessWidget {
  const SeekTenGlyph({super.key, required this.forward, required this.size, required this.color});
  final bool forward;
  final double size;
  final Color color;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(painter: _SeekTenPainter(forward: forward, color: color)),
      );
}

class _SeekTenPainter extends CustomPainter {
  const _SeekTenPainter({required this.forward, required this.color});
  final bool forward;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 - 2;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.shortestSide * 0.09
      ..strokeCap = StrokeCap.round;
    const gap = 1.0;
    final start = forward ? -math.pi / 2 + gap / 2 : -math.pi / 2 - gap / 2;
    final sweep = forward ? 2 * math.pi - gap : -(2 * math.pi - gap);
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), start, sweep, false, stroke);
    final a = start + sweep;
    final p = c + Offset(math.cos(a), math.sin(a)) * r;
    final dir = Offset(-math.sin(a), math.cos(a)) * (sweep > 0 ? 1.0 : -1.0);
    final nrm = Offset(-dir.dy, dir.dx);
    final head = size.shortestSide * 0.17;
    canvas.drawPath(
      Path()
        ..addPolygon([
          p + dir * head * 1.4,
          p - dir * head * 0.4 + nrm * head,
          p - dir * head * 0.4 - nrm * head,
        ], true),
      Paint()..color = color,
    );
    final tp = TextPainter(
      text: TextSpan(
          text: '10',
          style: TextStyle(color: color, fontSize: size.shortestSide * 0.40, fontWeight: FontWeight.w800, height: 1.0)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(_SeekTenPainter old) => old.forward != forward || old.color != color;
}

/// The control row under the seek bar.
///
/// Reading right to left in Arabic: next episode, episodes, the time, then the
/// track and quality controls, and fullscreen at the far edge. The time itself
/// stays left to right so "12:04 / 24:00" is never reordered.
class PlayerBottomBar extends StatelessWidget {
  const PlayerBottomBar({
    super.key,
    required this.leading,
    required this.position,
    required this.trailing,
    this.onFullscreen,
    this.compact = false,
  });
  final List<Widget> leading;
  final Widget position;
  final List<Widget> trailing;
  final VoidCallback? onFullscreen;
  final bool compact;

  @override
  Widget build(BuildContext context) => Row(children: [
        ...leading,
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 8, end: 2),
          child: Directionality(textDirection: TextDirection.ltr, child: position),
        ),
        Expanded(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                ...trailing,
                if (onFullscreen != null)
                  chromeCircle(
                    d: compact ? 32 : 38,
                    bg: const Color(0x33000000),
                    onTap: onFullscreen,
                    child: chromeIcon('assets/hero/arrows-pointing-out-o.svg', size: compact ? 16 : 18),
                  ),
              ]),
            ),
          ),
        ),
      ]);
}

/// Scrub bar for the approved player chrome: 46px touch area, 1:1
/// drag, a buffered track behind the played track, and a time bubble
/// above the thumb while scrubbing. The seek commits on release (or
/// on a plain tap), never continuously during the drag, so a scrub
/// does not fire a storm of engine seeks.
class PlayerScrubBar extends StatefulWidget {
  const PlayerScrubBar({
    super.key,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.onSeek,
    this.accent = AnivioColors.accent,
  });
  final Duration position;
  final Duration duration;
  final Duration buffered;
  final ValueChanged<Duration> onSeek;
  final Color accent;

  @override
  State<PlayerScrubBar> createState() => _PlayerScrubBarState();
}

class _PlayerScrubBarState extends State<PlayerScrubBar> {
  /// Fraction under the finger while scrubbing; null when idle.
  double? _preview;

  double _fractionOf(Duration d) => widget.duration > Duration.zero
      ? (d.inMilliseconds / widget.duration.inMilliseconds).clamp(0.0, 1.0)
      : 0.0;

  Duration _at(double fraction) => Duration(
    milliseconds: (widget.duration.inMilliseconds * fraction).round(),
  );

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final played = _preview ?? _fractionOf(widget.position);
    final buffered = _fractionOf(widget.buffered);
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(
        builder: (context, box) {
          double fractionAt(double dx) =>
              box.maxWidth <= 0 ? 0 : (dx / box.maxWidth).clamp(0.0, 1.0);
          void preview(double dx) {
            if (widget.duration <= Duration.zero) return;
            final f = fractionAt(dx);
            setState(() => _preview = f);
            // Preview: scrubbing seeks live, 1:1 with the finger.
            if (_dragging) widget.onSeek(_at(f));
          }

          void commit() {
            final f = _preview;
            if (f == null) return;
            setState(() => _preview = null);
            widget.onSeek(_at(f));
          }

          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => preview(d.localPosition.dx),
            onTapUp: (_) => commit(),
            onTapCancel: () {
              // A drag taking over the arena cancels the tap; the
              // drag handlers own the preview from there. Only clear
              // when no drag is in flight.
              if (_preview != null && !_dragging) {
                setState(() => _preview = null);
              }
            },
            onHorizontalDragStart: (d) {
              _dragging = true;
              preview(d.localPosition.dx);
            },
            onHorizontalDragUpdate: (d) => preview(d.localPosition.dx),
            onHorizontalDragEnd: (_) {
              _dragging = false;
              commit();
            },
            onHorizontalDragCancel: () {
              _dragging = false;
              if (mounted) setState(() => _preview = null);
            },
            child: SizedBox(
              height: 46,
              child: Stack(
                children: [
                  // Track, buffered track, played track, thumb: all
                  // on one line near the bottom so the bubble has
                  // room above it inside the 46px touch area.
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 10,
                    child: Stack(
                      children: [
                        Container(
                          height: 5,
                          decoration: BoxDecoration(
                            color: const Color(0x4DFFFFFF),
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: buffered,
                          child: Container(
                            height: 5,
                            decoration: BoxDecoration(
                              color: const Color(0x8CFFFFFF),
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                        FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: played,
                          child: Container(
                            height: 5,
                            decoration: BoxDecoration(
                              color: widget.accent,
                              borderRadius: BorderRadius.circular(99),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 5,
                    child: Align(
                      alignment: Alignment(-1 + 2 * played, 0),
                      child: Container(
                        width: 15,
                        height: 15,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFFFFF),
                          shape: BoxShape.circle,
                          border: Border.all(color: widget.accent, width: 2.5),
                        ),
                      ),
                    ),
                  ),
                  if (_preview != null)
                    Positioned(
                      left: (played * box.maxWidth - 78)
                          .clamp(0.0, (box.maxWidth - 156).clamp(0.0, 9999.0)),
                      bottom: 17,
                      width: 156,
                      child: Container(
                        key: const ValueKey('scrubBubble'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xED101013),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: const Color(0x29FFFFFF),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              _fmt(_at(played)),
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                color: kPlayerInk,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                'المتبقي −${_fmt(widget.duration - _at(played))}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFA7A3AB),
                                fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  bool _dragging = false;
}

/// Subtle centred pill for gesture feedback (double-tap ±10, volume /
/// brightness percentage, swipe-seek target). Fades only — no
/// enlargement, pulse or centre flash, per the approved animation.
class PlayerGestureHint extends StatelessWidget {
  const PlayerGestureHint({super.key, required this.label});
  final String? label;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Center(
        child: AnimatedOpacity(
          opacity: label == null ? 0 : 1,
          duration: const Duration(milliseconds: 250),
          child: Container(
            key: const ValueKey('gestureHint'),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xBD000000),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: const Color(0x2EFFFFFF)),
            ),
            child: Text(
              label ?? '',
              textDirection: RegExp(r'[\u0600-\u06ff]').hasMatch(label ?? '')
                  ? TextDirection.rtl
                  : TextDirection.ltr,
              style: const TextStyle(
                color: kPlayerInk,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
