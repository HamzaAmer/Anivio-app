import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

class ReadingPosition {
  const ReadingPosition(
    this.chapterId,
    this.chapterNumber,
    this.scrollFraction, {
    this.page,
    this.offsetFraction = 0,
  });
  final String chapterId, chapterNumber;
  final double scrollFraction; // 0..1 of the chapter's scroll extent

  /// In-page resume (Reader v2 engine): 1-based page and the
  /// fraction through that page where reading stopped. Null page =
  /// legacy position, resume falls back to [scrollFraction].
  final int? page;
  final double offsetFraction;
}

/// Where the user stopped reading each title, stored on this device.
class ReadingProgressStore {
  ReadingProgressStore([SharedPreferences? prefs]) : _prefs = prefs;
  SharedPreferences? _prefs;
  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  String _k(int mediaId) => AccountScope.key('read_pos_$mediaId');

  Future<void> save(int mediaId, ReadingPosition pos) async {
    final key = _k(mediaId);
    final f = pos.scrollFraction.isNaN
        ? 0.0
        : pos.scrollFraction.clamp(0.0, 1.0);
    // In-page resume rides as a marked suffix (`|r<page>:<offset>`)
    // so positions written by older builds still parse exactly.
    final resume = pos.page == null
        ? ''
        : '|r${pos.page}:${pos.offsetFraction.clamp(0.0, 1.0)}';
    await (await _p).setString(
      key,
      '${pos.chapterId}|${pos.chapterNumber}|$f$resume',
    );
  }

  Future<ReadingPosition?> load(int mediaId) async {
    final key = _k(mediaId);
    final s = (await _p).getString(key);
    if (key != _k(mediaId)) return null;
    if (s == null) return null;
    var body = s;
    int? page;
    var offsetFraction = 0.0;
    final resumeBar = body.lastIndexOf('|r');
    if (resumeBar > 0) {
      final tail = body.substring(resumeBar + 2);
      final colon = tail.indexOf(':');
      if (colon > 0) {
        page = int.tryParse(tail.substring(0, colon));
        offsetFraction = (double.tryParse(tail.substring(colon + 1)) ?? 0)
            .clamp(0.0, 1.0);
        if (page != null) body = body.substring(0, resumeBar);
      }
    }
    // Chapter ids themselves contain '|' (provider|id), so split from
    // the right: fraction, then chapter number, then the id.
    final lastBar = body.lastIndexOf('|');
    if (lastBar <= 0) return null;
    final rest = body.substring(0, lastBar);
    final secondBar = rest.lastIndexOf('|');
    if (secondBar < 0) return null;
    return ReadingPosition(
      rest.substring(0, secondBar),
      rest.substring(secondBar + 1),
      double.tryParse(body.substring(lastBar + 1)) ?? 0,
      page: page,
      offsetFraction: offsetFraction,
    );
  }

  Future<void> clear(int mediaId) async {
    final key = _k(mediaId);
    await (await _p).remove(key);
  }
}

final readingProgress = ReadingProgressStore();
