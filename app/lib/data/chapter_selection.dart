// Chapter multi-select (PR3, approved anivio-chapter-select-preview):
// the pure selection logic both chapter lists share — the details
// chapter list and the reader's chapter dropdown. Long-press enters
// selection with that chapter picked, taps toggle, and the bar's
// shortcuts (all / range / invert / unread-only) replace or flip the
// pick set over the chapters actually listed. Counts are always the
// real pick count; nothing here invents a chapter.
import 'models.dart';

/// Selection state for one chapter list. Keyed by chapter id (numbers
/// can repeat across the merged Arabic sources, ids cannot).
class ChapterSelection {
  final Set<String> _ids = <String>{};
  bool _active = false;

  /// True while the list is in multi-select mode (bar visible, taps
  /// toggle instead of opening).
  bool get active => _active;

  int get count => _ids.length;
  bool get isEmpty => _ids.isEmpty;
  bool contains(Chapter c) => _ids.contains(c.id);

  /// Long-press entry: selection mode on, [c] picked.
  void start(Chapter c) {
    _active = true;
    _ids
      ..clear()
      ..add(c.id);
  }

  /// Enter selection mode empty (the bar's «تحديد» affordance).
  void startEmpty() {
    _active = true;
    _ids.clear();
  }

  void toggle(Chapter c) {
    if (!_ids.remove(c.id)) {
      _ids.add(c.id);
    } else if (_ids.isEmpty) {
      // Back to zero: selection mode ends immediately (panel gone,
      // Mia/bar return) — Hamza's rule.
      _active = false;
    }
  }

  /// Leave selection mode and drop every pick.
  void exit() {
    _active = false;
    _ids.clear();
  }

  /// Pick every chapter in [chapters] (the visible list, filters
  /// included — the caller passes exactly what the user sees).
  void selectAll(Iterable<Chapter> chapters) {
    _active = true;
    _ids
      ..clear()
      ..addAll(chapters.map((c) => c.id));
  }

  /// Flip every pick within [chapters]; picks outside the visible
  /// list (hidden by a filter) are dropped, never carried silently.
  void invert(Iterable<Chapter> chapters) {
    _active = true;
    final visible = chapters.map((c) => c.id).toSet();
    final flipped = visible.difference(_ids);
    _ids
      ..clear()
      ..addAll(flipped);
    if (_ids.isEmpty) _active = false;
  }

  /// Pick exactly the chapters whose number is not in [readNumbers].
  /// A chapter with an unparseable number counts as unread (it has
  /// no read record by definition).
  void selectUnread(Iterable<Chapter> chapters, Set<num> readNumbers) {
    _active = true;
    _ids
      ..clear()
      ..addAll([
        for (final c in chapters)
          if (!readNumbers.contains(num.tryParse(c.number))) c.id,
      ]);
  }

  /// Pick exactly the chapters numbered between [from] and [to]
  /// inclusive (either order; fractional numbers included). Returns
  /// how many real chapters matched — zero means the range named no
  /// listed chapter and the previous picks stay untouched.
  int selectRange(Iterable<Chapter> chapters, num from, num to) {
    final lo = from <= to ? from : to;
    final hi = from <= to ? to : from;
    final matched = [
      for (final c in chapters)
        if (num.tryParse(c.number) case final n? when n >= lo && n <= hi) c,
    ];
    if (matched.isEmpty) return 0;
    _active = true;
    _ids
      ..clear()
      ..addAll(matched.map((c) => c.id));
    return matched.length;
  }

  /// The picked chapters from [chapters], oldest first (number
  /// ascending; unparseable numbers last, list order kept) — the
  /// order bulk actions run in, so downloads queue in reading order.
  List<Chapter> selectedIn(Iterable<Chapter> chapters) {
    final picked = [
      for (final c in chapters)
        if (_ids.contains(c.id)) c,
    ];
    picked.sort((a, b) {
      final na = num.tryParse(a.number);
      final nb = num.tryParse(b.number);
      if (na == null && nb == null) return 0;
      if (na == null) return 1;
      if (nb == null) return -1;
      return na.compareTo(nb);
    });
    return picked;
  }

  /// Drop picks whose chapter left the list (refresh replaced it),
  /// so the bar's count never claims a chapter that is gone.
  void prune(Iterable<Chapter> chapters) {
    final alive = chapters.map((c) => c.id).toSet();
    _ids.removeWhere((id) => !alive.contains(id));
  }
}

/// Selection state for one anime episode list — the episode twin of
/// [ChapterSelection] (Hamza: «حتي الانمي مش شرط المانغا و
/// المانهوا»). Keyed by episode number; same shortcuts and rules.
class EpisodeSelection {
  final Set<int> _numbers = <int>{};
  bool _active = false;

  bool get active => _active;
  int get count => _numbers.length;
  bool get isEmpty => _numbers.isEmpty;
  bool contains(int episode) => _numbers.contains(episode);

  void start(int episode) {
    _active = true;
    _numbers
      ..clear()
      ..add(episode);
  }

  void startEmpty() {
    _active = true;
    _numbers.clear();
  }

  void toggle(int episode) {
    if (!_numbers.remove(episode)) {
      _numbers.add(episode);
    } else if (_numbers.isEmpty) {
      _active = false;
    }
  }

  void exit() {
    _active = false;
    _numbers.clear();
  }

  void selectAll(Iterable<int> episodes) {
    _active = true;
    _numbers
      ..clear()
      ..addAll(episodes);
  }

  void invert(Iterable<int> episodes) {
    _active = true;
    final flipped = episodes.toSet().difference(_numbers);
    _numbers
      ..clear()
      ..addAll(flipped);
    if (_numbers.isEmpty) _active = false;
  }

  /// Pick exactly the episodes not in [watched] (exact watched set
  /// minus unmarks — the caller passes the eye's own rule).
  void selectUnwatched(Iterable<int> episodes, Set<int> watched) {
    _active = true;
    _numbers
      ..clear()
      ..addAll(episodes.where((n) => !watched.contains(n)));
  }

  /// Pick episodes numbered between [from] and [to] inclusive.
  /// Zero matches keeps the previous picks untouched.
  int selectRange(Iterable<int> episodes, num from, num to) {
    final lo = from <= to ? from : to;
    final hi = from <= to ? to : from;
    final matched = episodes.where((n) => n >= lo && n <= hi).toList();
    if (matched.isEmpty) return 0;
    _active = true;
    _numbers
      ..clear()
      ..addAll(matched);
    return matched.length;
  }

  /// Picked episodes, oldest first — bulk actions run in watch order.
  List<int> selectedIn(Iterable<int> episodes) =>
      episodes.where(_numbers.contains).toList()..sort();

  void prune(Iterable<int> episodes) {
    final alive = episodes.toSet();
    _numbers.removeWhere((n) => !alive.contains(n));
  }
}
