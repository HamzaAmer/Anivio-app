// Chapter bookmarks (PR3 multi-select): a bookmark on a whole
// chapter, set in bulk from the details list or the reader dropdown.
// Distinct from the reader's per-page bookmarks (reader_reference,
// keyed per chapter+page) — this store answers "which chapters of
// this work did I flag", persisted per account on this device.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

/// The stable per-work key both lists use: the AniList/media id when
/// known (synthetic negative ids included), else the exact title —
/// the same identity rule the reader's page bookmarks already use.
String chapterBookmarkWorkKey({int? mediaId, required String title}) =>
    '${mediaId ?? title}';

class ChapterBookmarkStore extends ChangeNotifier {
  ChapterBookmarkStore([SharedPreferences? prefs]) : _prefs = prefs;
  SharedPreferences? _prefs;

  /// Loaded sets, keyed by the full account-scoped prefs key so an
  /// account switch can never serve the previous account's flags.
  final Map<String, Set<num>> _cache = {};
  final Set<String> _loading = {};

  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  String _key(String workKey) => AccountScope.key('chapter_bookmarks_$workKey');

  /// Bookmarked chapter numbers for [workKey] as currently known.
  /// Empty until [load] lands; listeners rebuild when it does.
  Set<num> of(String workKey) => _cache[_key(workKey)] ?? const {};

  bool isBookmarked(String workKey, num chapter) =>
      of(workKey).contains(chapter);

  /// Read the persisted set once per account+work. Safe to call on
  /// every build of a chapter list; repeats are no-ops.
  Future<void> load(String workKey) async {
    final key = _key(workKey);
    if (_cache.containsKey(key) || !_loading.add(key)) return;
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      _cache[key] = {
        for (final s in p.getStringList(key) ?? const <String>[])
          ?num.tryParse(s),
      };
      notifyListeners();
    } catch (_) {
      _cache[key] = {};
    } finally {
      _loading.remove(key);
    }
  }

  /// Flag or unflag [chapters] in one write. Returns the subset that
  /// was bookmarked before the call, so the caller can offer an
  /// exact undo via [restore].
  Future<Set<num>> setBulk(
    String workKey,
    Iterable<num> chapters,
    bool bookmarked,
  ) async {
    await load(workKey);
    final key = _key(workKey);
    final set = _cache[key] ??= {};
    final affected = chapters.toSet();
    final before = set.intersection(affected);
    if (bookmarked) {
      set.addAll(affected);
    } else {
      set.removeAll(affected);
    }
    notifyListeners();
    await _save(key, set);
    return before;
  }

  /// Undo a [setBulk]: [affected] goes back to exactly the flags in
  /// [before]; chapters outside [affected] are untouched.
  Future<void> restore(
    String workKey,
    Iterable<num> affected,
    Set<num> before,
  ) async {
    await load(workKey);
    final key = _key(workKey);
    final set = _cache[key] ??= {};
    set
      ..removeAll(affected)
      ..addAll(before);
    notifyListeners();
    await _save(key, set);
  }

  Future<void> _save(String key, Set<num> set) async {
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      final sorted = set.toList()..sort();
      await p.setStringList(key, [for (final n in sorted) '$n']);
    } catch (_) {}
  }
}

/// The shared store both chapter lists read.
final chapterBookmarks = ChapterBookmarkStore();
