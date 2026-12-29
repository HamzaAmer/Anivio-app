import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

/// One dated watch/read event: the user completed (reached the
/// completion threshold of) or explicitly marked seen one episode
/// or chapter on one day. Merely opening a unit never creates one. This is the record the profile graphs
/// draw from; before it existed the graphs could only show sample data.
class HistoryEvent {
  const HistoryEvent({
    required this.mediaId,
    required this.manga,
    required this.number,
    required this.at,
    this.title = '',
    this.genres = const [],
  });
  final int mediaId;
  final bool manga;

  /// Episode or chapter number (chapter may be fractional).
  final num number;
  final DateTime at;
  final String title;
  final List<String> genres;

  Map<String, dynamic> toJson() => {
    'i': mediaId,
    'm': manga,
    'n': number,
    'd': at.toIso8601String(),
    't': title,
    'g': genres,
  };

  static HistoryEvent? fromJson(dynamic j) {
    if (j is! Map) return null;
    final at = DateTime.tryParse('${j['d'] ?? ''}');
    if (at == null || j['i'] is! int || j['n'] is! num) return null;
    return HistoryEvent(
      mediaId: j['i'] as int,
      manga: j['m'] == true,
      number: j['n'] as num,
      at: at,
      title: '${j['t'] ?? ''}',
      genres: [for (final g in (j['g'] as List? ?? [])) '$g'],
    );
  }
}

/// On-device dated history, watched-episode sets, user ratings and the
/// chosen avatar. Everything here is real user activity recorded as it
/// happens ([recordProgress] in app_state feeds it); nothing is seeded.
///
/// The last-episode map in app_state is only a resume pointer (the
/// episode to continue from); it is never evidence that an episode
/// was watched. Watched/read state is exactly these sets: completing
/// episode 1 marks episode 1 only, never the ones after it.
class HistoryStore extends ChangeNotifier {
  HistoryStore([SharedPreferences? prefs]) : _prefs = prefs;
  SharedPreferences? _prefs;

  static String get _eventsKey => AccountScope.key('history_events_v1');
  static String get _watchedKey => AccountScope.key('watched_episodes_v1');
  static String get _unwatchedKey => AccountScope.key('unwatched_episodes_v1');
  static String get _readKey => AccountScope.key('read_chapters_v1');
  static String get _ratingsKey => AccountScope.key('user_ratings_v1');
  static String get _avatarKey => AccountScope.key('avatar_choice_v1');
  static String get _avatarUrlKey => AccountScope.key('avatar_url_v1');

  /// Cap so the store cannot grow without bound; oldest events drop.
  static const _maxEvents = 4000;

  final List<HistoryEvent> _events = [];
  final Map<int, Set<int>> _watched = {};

  /// Episodes explicitly unmarked with the eye: they stay unseen
  /// until completed again or re-marked.
  final Map<int, Set<int>> _unwatched = {};
  final Map<int, Set<num>> _read = {};
  final Map<int, int> _ratings = {};

  /// Index into the 22 preset avatars, or null when never chosen.
  int? avatarIndex;

  /// Custom avatar image URL; wins over [avatarIndex] when set.
  String? avatarUrl;

  /// Bumped on every avatar change so image caches never serve stale.
  int avatarRevision = 0;

  bool _loaded = false;
  bool get loaded => _loaded;

  List<HistoryEvent> get events => List.unmodifiable(_events);

  Future<SharedPreferences> get _p async =>
      _prefs ??= await SharedPreferences.getInstance();

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    if (force) {
      _events.clear();
      _watched.clear();
      _unwatched.clear();
      _read.clear();
      _ratings.clear();
      avatarIndex = null;
      avatarUrl = null;
    }
    _loaded = true;
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      final raw = p.getString(_eventsKey);
      if (raw != null) {
        for (final x in jsonDecode(raw) as List) {
          final e = HistoryEvent.fromJson(x);
          if (e != null) _events.add(e);
        }
      }
      final watched = p.getString(_watchedKey);
      if (watched != null) {
        final j = jsonDecode(watched) as Map<String, dynamic>;
        for (final e in j.entries) {
          final id = int.tryParse(e.key);
          if (id == null || e.value is! List) continue;
          _watched[id] = {
            for (final n in e.value as List)
              if (n is num) n.toInt(),
          };
        }
      }
      final ratings = p.getString(_ratingsKey);
      if (ratings != null) {
        final j = jsonDecode(ratings) as Map<String, dynamic>;
        for (final e in j.entries) {
          final id = int.tryParse(e.key);
          if (id != null && e.value is num) {
            _ratings[id] = (e.value as num).toInt();
          }
        }
      }
      for (final (key, target) in [(_unwatchedKey, _unwatched)]) {
        final rawSet = p.getString(key);
        if (rawSet == null) continue;
        final j = jsonDecode(rawSet) as Map<String, dynamic>;
        for (final e in j.entries) {
          final id = int.tryParse(e.key);
          if (id == null || e.value is! List) continue;
          target[id] = {
            for (final n in e.value as List)
              if (n is num) n.toInt(),
          };
        }
      }
      final rawRead = p.getString(_readKey);
      if (rawRead != null) {
        final j = jsonDecode(rawRead) as Map<String, dynamic>;
        for (final e in j.entries) {
          final id = int.tryParse(e.key);
          if (id == null || e.value is! List) continue;
          _read[id] = {
            for (final n in e.value as List)
              if (n is num) n,
          };
        }
      }
      avatarIndex = p.getInt(_avatarKey);
      avatarUrl = p.getString(_avatarUrlKey);
      notifyListeners();
    } catch (_) {}
  }

  /// Records one completed (or explicitly marked) episode/chapter.
  /// Callers must only call this at/after the completion threshold
  /// (see progress_marking.dart) or for an explicit eye mark — never
  /// on open, or a half-watched episode would count as watched.
  /// The same unit completed again on the same day is one event
  /// (replays do not inflate the graphs); on a later day it counts
  /// again. Only this exact unit enters the watched/read set.
  Future<void> record(HistoryEvent e) async {
    final sameDay = _events.any(
      (x) =>
          x.mediaId == e.mediaId &&
          x.manga == e.manga &&
          x.number == e.number &&
          x.at.year == e.at.year &&
          x.at.month == e.at.month &&
          x.at.day == e.at.day,
    );
    if (!e.manga && e.number is int) {
      (_watched[e.mediaId] ??= {}).add(e.number as int);
      _unwatched[e.mediaId]?.remove(e.number as int);
    }
    if (e.manga) {
      (_read[e.mediaId] ??= {}).add(e.number);
    }
    if (sameDay) {
      notifyListeners();
      await _saveWatched();
      return;
    }
    _events.add(e);
    if (_events.length > _maxEvents) {
      _events.removeRange(0, _events.length - _maxEvents);
    }
    notifyListeners();
    await _saveEvents();
    await _saveWatched();
  }

  /// Watched episode numbers for one anime (empty when none recorded).
  Set<int> watchedOf(int mediaId) => _watched[mediaId] ?? const {};

  /// Marks episodes watched without dated events — imported history,
  /// whose viewing dates are unknown. The watched set then holds the
  /// real imported episodes, so counts never assume 1..max.
  Future<void> markWatchedBulk(int mediaId, Set<int> episodes) async {
    final valid = episodes.where((e) => e > 0).toSet();
    (_watched[mediaId] ??= {}).addAll(valid);
    _unwatched[mediaId]?.removeAll(valid);
    notifyListeners();
    await _saveWatched();
  }

  /// Bulk eye for episodes (multi-select): mark/unmark many
  /// episodes in ONE write + one notify, same rules as [setWatched]
  /// per episode (marking logs a dated event, same-day dedupe and
  /// clears the unmark; unmarking removes the set entry and its
  /// dated events and remembers the unmark). Returns the undo token
  /// restoring the exact prior watched/unwatched/event state.
  Future<WatchedBulkUndo> setWatchedBulk(
    int mediaId,
    Iterable<int> episodes,
    bool seen, {
    String title = '',
    List<String> genres = const [],
  }) async {
    final affected = episodes.where((e) => e > 0).toSet();
    final beforeWatched = watchedOf(mediaId).intersection(affected);
    final beforeUnwatched = (_unwatched[mediaId] ?? const <int>{}).intersection(
      affected,
    );
    final removedEvents = <HistoryEvent>[];
    final addedEvents = <HistoryEvent>[];
    final now = DateTime.now();
    if (seen) {
      final set = _watched[mediaId] ??= {};
      for (final n in affected) {
        set.add(n);
        _unwatched[mediaId]?.remove(n);
        final sameDay = _events.any(
          (x) =>
              x.mediaId == mediaId &&
              !x.manga &&
              x.number == n &&
              x.at.year == now.year &&
              x.at.month == now.month &&
              x.at.day == now.day,
        );
        if (!sameDay) {
          final event = HistoryEvent(
            mediaId: mediaId,
            manga: false,
            number: n,
            at: now,
            title: title,
            genres: genres,
          );
          _events.add(event);
          addedEvents.add(event);
        }
      }
      if (_events.length > _maxEvents) {
        _events.removeRange(0, _events.length - _maxEvents);
      }
    } else {
      _watched[mediaId]?.removeAll(affected);
      (_unwatched[mediaId] ??= {}).addAll(affected);
      _events.removeWhere((e) {
        final hit =
            !e.manga && e.mediaId == mediaId && affected.contains(e.number);
        if (hit) removedEvents.add(e);
        return hit;
      });
    }
    notifyListeners();
    await _saveEvents();
    await _saveWatched();
    await _saveSets();
    return WatchedBulkUndo._(
      mediaId,
      affected,
      beforeWatched,
      beforeUnwatched,
      removedEvents,
      addedEvents,
      seen,
    );
  }

  /// Undo one [setWatchedBulk] exactly, original event dates included.
  Future<void> undoWatchedBulk(WatchedBulkUndo undo) async {
    final mediaId = undo.mediaId;
    final watched = _watched[mediaId] ??= {};
    watched
      ..removeAll(undo.affected)
      ..addAll(undo.beforeWatched);
    final unwatched = _unwatched[mediaId] ??= {};
    unwatched
      ..removeAll(undo.affected)
      ..addAll(undo.beforeUnwatched);
    if (undo.marked) {
      _events.removeWhere(undo.addedEvents.contains);
    } else {
      for (final e in undo.removedEvents) {
        if (!_events.contains(e)) _events.add(e);
      }
      _events.sort((a, b) => a.at.compareTo(b.at));
    }
    notifyListeners();
    await _saveEvents();
    await _saveWatched();
    await _saveSets();
  }

  /// First dated event, or null: when tracking in Anivio began. The
  /// profile graphs label themselves from this instead of implying
  /// the empty months before it were zero viewing.
  DateTime? get trackingSince {
    DateTime? first;
    for (final e in _events) {
      if (first == null || e.at.isBefore(first)) first = e.at;
    }
    return first;
  }

  bool isWatched(int mediaId, int episode) =>
      _watched[mediaId]?.contains(episode) ?? false;

  /// The details eye toggle, both directions and consistent with
  /// chapters: marking seen logs a dated event so the graphs learn
  /// about it; unmarking removes the set entry AND its dated events
  /// (and remembers the unmark, so last-episode progress cannot
  /// resurrect it), so eye, counts and graphs always agree.
  Future<void> setWatched(
    int mediaId,
    int episode,
    bool seen, {
    String title = '',
    List<String> genres = const [],
  }) async {
    if (seen) {
      await record(
        HistoryEvent(
          mediaId: mediaId,
          manga: false,
          number: episode,
          at: DateTime.now(),
          title: title,
          genres: genres,
        ),
      );
    } else {
      _watched[mediaId]?.remove(episode);
      (_unwatched[mediaId] ??= {}).add(episode);
      _events.removeWhere(
        (e) => !e.manga && e.mediaId == mediaId && e.number == episode,
      );
      notifyListeners();
      await _saveEvents();
      await _saveWatched();
      await _saveSets();
    }
  }

  /// Episodes that count as seen for one title, matching the
  /// details eye exactly: the explicit watched set minus explicit
  /// eye-unmarks. The resume pointer (last-episode map) never adds
  /// episodes here — starting episode 1, or finishing it and having
  /// the pointer advance to episode 2, must not mark episode 2 (or
  /// everything up to the pointer) as watched.
  int seenEpisodeCount(int mediaId) {
    final watched = _watched[mediaId] ?? const <int>{};
    final unwatched = _unwatched[mediaId] ?? const <int>{};
    return watched.difference(unwatched).length;
  }

  /// Every completed episode across all titles (title unlocks).
  int get totalWatchedEpisodes => _watched.entries.fold(
    0,
    (sum, e) =>
        sum + e.value.difference(_unwatched[e.key] ?? const <int>{}).length,
  );

  /// Every completed chapter across all titles (title unlocks).
  int get totalReadChapters =>
      _read.values.fold(0, (sum, chapters) => sum + chapters.length);

  /// Highest episode actually completed/marked for one title, or 0.
  /// This — not the resume pointer — is what "last watched", new-
  /// episode notifications and Mia's spoiler cap must use.
  int highestWatched(int mediaId) {
    final watched = _watched[mediaId];
    if (watched == null || watched.isEmpty) return 0;
    final unwatched = _unwatched[mediaId] ?? const <int>{};
    var top = 0;
    for (final n in watched) {
      if (n > top && !unwatched.contains(n)) top = n;
    }
    return top;
  }

  /// Highest chapter actually completed/marked for one title, or
  /// null when none. Exact set only: reading chapter 1 never
  /// implies the following chapters were read.
  num? highestRead(int mediaId) {
    final read = readOf(mediaId);
    if (read.isEmpty) return null;
    return read.reduce((a, b) => a > b ? a : b);
  }

  bool isUnwatched(int mediaId, int episode) =>
      _unwatched[mediaId]?.contains(episode) ?? false;

  bool isRead(int mediaId, num chapter) =>
      (_read[mediaId]?.contains(chapter) ?? false) ||
      _events.any(
        (e) => e.manga && e.mediaId == mediaId && e.number == chapter,
      );

  Set<num> readOf(int mediaId) => {
    ...?_read[mediaId],
    for (final e in _events)
      if (e.manga && e.mediaId == mediaId) e.number,
  };

  /// The details eye toggle for chapters, both directions:
  /// unmarking removes the read entry and its dated events so
  /// progress/stats agree; marking logs a dated event.
  Future<void> setRead(
    int mediaId,
    num chapter,
    bool seen, {
    String title = '',
    List<String> genres = const [],
  }) async {
    if (seen) {
      await record(
        HistoryEvent(
          mediaId: mediaId,
          manga: true,
          number: chapter,
          at: DateTime.now(),
          title: title,
          genres: genres,
        ),
      );
      await _saveSets();
    } else {
      _read[mediaId]?.remove(chapter);
      _events.removeWhere(
        (e) => e.manga && e.mediaId == mediaId && e.number == chapter,
      );
      notifyListeners();
      await _saveEvents();
      await _saveSets();
    }
  }

  /// Bulk eye for chapters (multi-select): mark/unmark many chapters
  /// in ONE write + one notify, with the same rules as [setRead] per
  /// chapter (marking logs a dated event, same-day replays dedupe;
  /// unmarking removes the set entry and its dated events). Returns
  /// the undo token that restores the exact prior state — including
  /// the original dated events an unmark removed, so undo never
  /// rewrites reading dates to today.
  Future<ReadBulkUndo> setReadBulk(
    int mediaId,
    Iterable<num> chapters,
    bool seen, {
    String title = '',
    List<String> genres = const [],
  }) async {
    final affected = chapters.toSet();
    final before = readOf(mediaId).intersection(affected);
    final removedEvents = <HistoryEvent>[];
    final addedEvents = <HistoryEvent>[];
    final now = DateTime.now();
    if (seen) {
      final set = _read[mediaId] ??= {};
      for (final n in affected) {
        set.add(n);
        final sameDay = _events.any(
          (x) =>
              x.mediaId == mediaId &&
              x.manga &&
              x.number == n &&
              x.at.year == now.year &&
              x.at.month == now.month &&
              x.at.day == now.day,
        );
        if (!sameDay) {
          final event = HistoryEvent(
            mediaId: mediaId,
            manga: true,
            number: n,
            at: now,
            title: title,
            genres: genres,
          );
          _events.add(event);
          addedEvents.add(event);
        }
      }
      if (_events.length > _maxEvents) {
        _events.removeRange(0, _events.length - _maxEvents);
      }
    } else {
      _read[mediaId]?.removeAll(affected);
      _events.removeWhere((e) {
        final hit =
            e.manga && e.mediaId == mediaId && affected.contains(e.number);
        if (hit) removedEvents.add(e);
        return hit;
      });
    }
    notifyListeners();
    await _saveEvents();
    await _saveSets();
    return ReadBulkUndo._(
      mediaId,
      affected,
      before,
      removedEvents,
      addedEvents,
      seen,
    );
  }

  /// Undo one [setReadBulk] exactly: chapters that were read before
  /// are read again (with their original dated events when the bulk
  /// action had removed them), chapters that were not are not, and
  /// events the bulk mark added today are removed again. Chapters
  /// outside the bulk action are untouched.
  Future<void> undoReadBulk(ReadBulkUndo undo) async {
    final mediaId = undo.mediaId;
    final set = _read[mediaId] ??= {};
    set
      ..removeAll(undo.affected)
      ..addAll(undo.before);
    if (undo.marked) {
      // Remove exactly the events the bulk mark added (captured by
      // identity), so older genuine reads keep their dates.
      _events.removeWhere(undo.addedEvents.contains);
    } else {
      // Restore the exact events the unmark removed (original dates).
      for (final e in undo.removedEvents) {
        if (!_events.contains(e)) _events.add(e);
      }
      _events.sort((a, b) => a.at.compareTo(b.at));
    }
    notifyListeners();
    await _saveEvents();
    await _saveSets();
  }

  /// The user's own 1–10 rating for a title, or null.
  int? ratingOf(int mediaId) => _ratings[mediaId];

  Future<void> setRating(int mediaId, int? score) async {
    if (score == null) {
      _ratings.remove(mediaId);
    } else {
      _ratings[mediaId] = score.clamp(1, 10);
    }
    notifyListeners();
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      await p.setString(
        _ratingsKey,
        jsonEncode({for (final e in _ratings.entries) '${e.key}': e.value}),
      );
    } catch (_) {}
  }

  Future<void> setAvatar({int? index, String? url}) async {
    avatarIndex = index;
    // https-only: a cleartext custom avatar is never stored/loaded.
    avatarRevision++;
    // Own-bucket storage reference, a legacy https URL (filtered
    // to this project's bucket when displayed), or a local cropped
    // file ('file:/path') kept until its upload succeeds.
    final trimmed = url?.trim();
    avatarUrl =
        (trimmed == null ||
            !(trimmed.startsWith('anivio-avatar-storage:') ||
                trimmed.startsWith('https://') ||
                trimmed.startsWith('file:')))
        ? null
        : trimmed;
    notifyListeners();
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      if (index == null) {
        await p.remove(_avatarKey);
      } else {
        await p.setInt(_avatarKey, index);
      }
      if (avatarUrl == null) {
        await p.remove(_avatarUrlKey);
      } else {
        await p.setString(_avatarUrlKey, avatarUrl!);
      }
    } catch (_) {}
  }

  // --- Aggregates the profile/library screens draw ---

  /// Episode events per day for the last [days] days, oldest first;
  /// the last entry is today.
  List<int> episodesPerDay({int days = 7, DateTime? now}) {
    // Single pass over events (was one full scan per day).
    final today = _day(now ?? DateTime.now());
    final counts = List<int>.filled(days, 0);
    for (final e in _events) {
      if (e.manga) continue;
      final d = _day(e.at);
      final ago = DateTime.utc(
        today.year,
        today.month,
        today.day,
      ).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
      if (ago >= 0 && ago < days) counts[days - 1 - ago]++;
    }
    return counts;
  }

  /// Episode events per month for the last [months] months, oldest
  /// first; the last entry is the current month.
  List<int> episodesPerMonth({int months = 6, DateTime? now}) {
    // Single pass over events (was one full scan per month).
    final n = now ?? DateTime.now();
    final counts = List<int>.filled(months, 0);
    final base = n.year * 12 + n.month;
    for (final e in _events) {
      if (e.manga) continue;
      final ago = base - (e.at.year * 12 + e.at.month);
      if (ago >= 0 && ago < months) counts[months - 1 - ago]++;
    }
    return counts;
  }

  /// True when a completed/marked episode or chapter was recorded
  /// on [day]'s local calendar day — the streak's activity unit.
  bool hasActivityOn(DateTime day) {
    final d = _day(day);
    return _events.any((e) => _day(e.at) == d);
  }

  /// Consecutive local days with at least one event, ending today —
  /// or yesterday when today has no activity yet, so the fire stays
  /// alive until today actually ends (Snapchat rule, Hamza
  /// 2026-12-20). One full missed day breaks it: last activity two
  /// or more days ago means 0, and the next activity starts at 1.
  /// Same-day repeats are one day by construction (a set of days).
  /// Imported history has no dated events, so it never inflates it.
  int streakDays({DateTime? now}) {
    if (_events.isEmpty) return 0;
    final days = {for (final e in _events) _day(e.at)};
    var cursor = _day(now ?? DateTime.now());
    if (!days.contains(cursor)) {
      cursor = _addDays(cursor, -1);
      if (!days.contains(cursor)) return 0;
    }
    var streak = 0;
    while (days.contains(cursor)) {
      streak++;
      cursor = _addDays(cursor, -1);
    }
    return streak;
  }

  /// Distinct chapters read (dated record only).
  /// Distinct chapters read: the persisted read set (survives the
  /// dated-event cap) union dated events.
  int get chaptersRead => {
    for (final entry in _read.entries)
      for (final n in entry.value) '${entry.key}:$n',
    for (final e in _events)
      if (e.manga) '${e.mediaId}:${e.number}',
  }.length;

  /// Distinct episodes watched in the dated/watched record.
  int get episodesWatched => _watched.values.fold(0, (a, s) => a + s.length);

  /// Most recent event, for "because you watched".
  HistoryEvent? get latest => _events.isEmpty ? null : _events.last;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Calendar-day arithmetic: subtracting a 24h Duration from local
  /// midnight lands at 23:00/01:00 across a DST change and would
  /// silently break the streak twice a year.
  static DateTime _addDays(DateTime d, int days) =>
      DateTime(d.year, d.month, d.day + days);

  Future<void> _saveEvents() async {
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      await p.setString(
        _eventsKey,
        jsonEncode([for (final e in _events) e.toJson()]),
      );
    } catch (_) {}
  }

  Future<void> _saveWatched() async {
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      await p.setString(
        _watchedKey,
        jsonEncode({
          for (final e in _watched.entries)
            '${e.key}': e.value.toList()..sort(),
        }),
      );
    } catch (_) {}
  }

  Future<void> _saveSets() async {
    try {
      final revision = AccountScope.revision;
      final p = await _p;
      if (revision != AccountScope.revision) return;
      await p.setString(
        _unwatchedKey,
        jsonEncode({
          for (final e in _unwatched.entries) '${e.key}': e.value.toList(),
        }),
      );
      await p.setString(
        _readKey,
        jsonEncode({
          for (final e in _read.entries) '${e.key}': e.value.toList(),
        }),
      );
    } catch (_) {}
  }
}

/// Undo token for one [HistoryStore.setReadBulk]: the exact prior
/// read subset plus the dated events the action removed/added.
class ReadBulkUndo {
  const ReadBulkUndo._(
    this.mediaId,
    this.affected,
    this.before,
    this.removedEvents,
    this.addedEvents,
    this.marked,
  );
  final int mediaId;
  final Set<num> affected;

  /// Chapters from [affected] that were read before the action.
  final Set<num> before;
  final List<HistoryEvent> removedEvents;
  final List<HistoryEvent> addedEvents;

  /// True when the action marked read, false when it unmarked.
  final bool marked;
}

/// Undo token for one [HistoryStore.setWatchedBulk].
class WatchedBulkUndo {
  const WatchedBulkUndo._(
    this.mediaId,
    this.affected,
    this.beforeWatched,
    this.beforeUnwatched,
    this.removedEvents,
    this.addedEvents,
    this.marked,
  );
  final int mediaId;
  final Set<int> affected;
  final Set<int> beforeWatched;
  final Set<int> beforeUnwatched;
  final List<HistoryEvent> removedEvents;
  final List<HistoryEvent> addedEvents;
  final bool marked;
}

/// The shared store. Loaded at startup (main) and by screens that need
/// it before main ran (tests seed SharedPreferences, then load()).
final historyStore = HistoryStore();
