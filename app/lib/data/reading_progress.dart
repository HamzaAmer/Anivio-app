import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

class ReadingPosition {
  const ReadingPosition(
    this.chapterId,
    this.chapterNumber,
    this.scrollFraction,
  );
  final String chapterId, chapterNumber;
  final double scrollFraction; // 0..1 of the chapter's scroll extent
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
    await (await _p).setString(key, '${pos.chapterId}|${pos.chapterNumber}|$f');
  }

  Future<ReadingPosition?> load(int mediaId) async {
    final key = _k(mediaId);
    final s = (await _p).getString(key);
    if (key != _k(mediaId)) return null;
    if (s == null) return null;
    // Chapter ids themselves contain '|' (provider|id), so split from
    // the right: fraction, then chapter number, then the id.
    final lastBar = s.lastIndexOf('|');
    if (lastBar <= 0) return null;
    final rest = s.substring(0, lastBar);
    final secondBar = rest.lastIndexOf('|');
    if (secondBar < 0) return null;
    return ReadingPosition(
      rest.substring(0, secondBar),
      rest.substring(secondBar + 1),
      double.tryParse(s.substring(lastBar + 1)) ?? 0,
    );
  }

  Future<void> clear(int mediaId) async {
    final key = _k(mediaId);
    await (await _p).remove(key);
  }
}

final readingProgress = ReadingProgressStore();
