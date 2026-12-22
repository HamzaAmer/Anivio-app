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
    if (!_ids.remove(c.id)) _ids.add(c.id);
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
