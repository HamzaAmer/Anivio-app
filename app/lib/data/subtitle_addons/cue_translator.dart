import '../api/backend_client.dart';
import 'subtitle_file.dart';

/// Translates English subtitle cue texts to Arabic, preserving count
/// and order exactly. Returns null when translation is unavailable or
/// cannot be verified — the caller then shows no addon subtitles at
/// all rather than ever showing the English text. [anilistId] and
/// [episode] identify the episode for the backend's per-episode
/// cache; they carry no user data.
abstract class CueTranslator {
  Future<List<String>?> translateCues(
    List<String> englishCues, {
    int? anilistId,
    int? episode,
    String sourceLang = 'en',
  });
}

/// Honest default: no translation.
class UnavailableCueTranslator implements CueTranslator {
  const UnavailableCueTranslator();
  @override
  Future<List<String>?> translateCues(
    List<String> englishCues, {
    int? anilistId,
    int? episode,
    String sourceLang = 'en',
  }) async => null;
}

/// The backend's dedicated cue route (`POST /subtitles/translate`):
/// one request for the whole episode, free translation routes
/// server-side, cached per episode, marker-verified alignment. The
/// answer is re-verified here (count, Arabic present) before a single
/// line reaches the player; any doubt is null (unavailable).
class BackendCueTranslator implements CueTranslator {
  BackendCueTranslator(this._backend);

  final BackendClient _backend;

  /// Backend route limits; a longer file is sent in slices so one
  /// episode never fails on size alone.
  static const _maxLinesPerRequest = 2000;

  @override
  Future<List<String>?> translateCues(
    List<String> englishCues, {
    int? anilistId,
    int? episode,
    String sourceLang = 'en',
  }) async {
    if (englishCues.isEmpty) return const [];
    if (!_backend.isConfigured) return null;
    final out = <String>[];
    for (var i = 0; i < englishCues.length; i += _maxLinesPerRequest) {
      final slice = englishCues.sublist(
        i,
        (i + _maxLinesPerRequest).clamp(0, englishCues.length),
      );
      final List<dynamic> linesAr;
      try {
        final res = await _backend.translateSubtitleLines(
          slice,
          anilistId: anilistId,
          episode: episode,
          sourceLang: sourceLang,
        );
        final raw = res['lines_ar'];
        if (raw is! List) return null;
        linesAr = raw;
      } catch (_) {
        return null;
      }
      if (linesAr.length != slice.length) return null;
      for (var k = 0; k < slice.length; k++) {
        final line = linesAr[k];
        if (line is! String) return null;
        // A cue that had words must come back with words.
        if (slice[k].contains(RegExp(r'[^\W\d_]', unicode: true)) && line.trim().isEmpty) {
          return null;
        }
        out.add(line.trim().isEmpty ? slice[k] : line);
      }
    }
    if (!out.any(containsArabic)) return null;
    return out;
  }
}
