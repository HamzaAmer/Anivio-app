/// SRT/WebVTT parsing and SRT serialization for subtitle files an
/// addon declares. Pure Dart, no I/O: the client downloads bytes, this
/// turns text into cues and back into the SRT string the player's
/// `SubtitleTrack.loadSrt` contract expects.
library;

class SubtitleCue {
  const SubtitleCue({
    required this.start,
    required this.end,
    required this.text,
  });
  final Duration start;
  final Duration end;

  /// Plain text, markup stripped, lines joined with '\n'.
  final String text;

  SubtitleCue withText(String t) =>
      SubtitleCue(start: start, end: end, text: t);
}

/// Hard caps: a subtitle file is text; anything beyond this is not a
/// subtitle file we will render.
const maxSubtitleCues = 6000;
const maxCueTextLength = 500;

final _timingRe = RegExp(
  r'(\d{1,3}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,3}):(\d{2}):(\d{2})[,.](\d{1,3})',
);
final _timingShortRe = RegExp(
  r'(\d{1,3}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,3}):(\d{2})[,.](\d{1,3})',
);
final _tagRe = RegExp(r'<[^>]*>|\{\\[^}]*\}');

Duration _dur(String h, String m, String s, String ms) => Duration(
  hours: int.parse(h),
  minutes: int.parse(m),
  seconds: int.parse(s),
  milliseconds: int.parse(ms.padRight(3, '0')),
);

/// Parses SRT or WebVTT content into cues. Returns an empty list for
/// content that is not a subtitle file (HTML error pages, JSON, …) so
/// callers fail honestly instead of attaching garbage.
List<SubtitleCue> parseSubtitleFile(String content) {
  var text = content;
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = text.split('\n');
  final cues = <SubtitleCue>[];
  var i = 0;
  while (i < lines.length && cues.length < maxSubtitleCues) {
    final line = lines[i].trim();
    // WebVTT header/metadata blocks.
    if (line.startsWith('WEBVTT') ||
        line.startsWith('NOTE') ||
        line == 'STYLE' ||
        line == 'REGION') {
      i++;
      while (i < lines.length && lines[i].trim().isNotEmpty) {
        i++;
      }
      continue;
    }
    final timing = _timingRe.firstMatch(line);
    final short = timing == null ? _timingShortRe.firstMatch(line) : null;
    if (timing == null && short == null) {
      i++;
      continue;
    }
    final Duration start;
    final Duration end;
    if (timing != null) {
      start = _dur(timing[1]!, timing[2]!, timing[3]!, timing[4]!);
      end = _dur(timing[5]!, timing[6]!, timing[7]!, timing[8]!);
    } else {
      start = _dur('0', short![1]!, short[2]!, short[3]!);
      end = _dur('0', short[4]!, short[5]!, short[6]!);
    }
    i++;
    final buf = <String>[];
    while (i < lines.length && lines[i].trim().isNotEmpty) {
      final cleaned = lines[i].replaceAll(_tagRe, '').trim();
      if (cleaned.isNotEmpty) buf.add(cleaned);
      i++;
    }
    final cueText = buf.join('\n');
    if (cueText.isEmpty || end <= start) continue;
    cues.add(
      SubtitleCue(
        start: start,
        end: end,
        text: cueText.length > maxCueTextLength
            ? cueText.substring(0, maxCueTextLength)
            : cueText,
      ),
    );
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

String _stamp(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final ms = (d.inMilliseconds % 1000).toString().padLeft(3, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)},$ms';
}

/// Serializes cues as SRT (the player's subtitle contract).
String cuesToSrt(List<SubtitleCue> cues) {
  final b = StringBuffer();
  for (var i = 0; i < cues.length; i++) {
    final c = cues[i];
    b
      ..writeln(i + 1)
      ..writeln('${_stamp(c.start)} --> ${_stamp(c.end)}')
      ..writeln(c.text)
      ..writeln();
  }
  return b.toString();
}

/// True when [text] contains Arabic-script characters. Used to verify
/// a downloaded "Arabic" file and a translation result really are
/// Arabic before anything reaches the player.
bool containsArabic(String text) =>
    text.runes.any((r) => r >= 0x0600 && r <= 0x06FF);
