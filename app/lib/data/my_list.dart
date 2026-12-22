import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';

/// One title in the user's personal list.
class ListEntry {
  const ListEntry({
    required this.id,
    required this.manga,
    required this.title,
    required this.cover,
    required this.status,
    this.genres = const [],
    this.totalUnits,
    this.manhwa = false,
  });
  final int id;
  final bool manga;

  /// True only for a KR-origin manga (real country data, captured
  /// when the entry was created/backfilled). Older entries: false
  /// until a details visit backfills it — never guessed.
  final bool manhwa;

  String get medium => !manga ? 'anime' : (manhwa ? 'manhwa' : 'manga');
  final String title, cover;

  /// watching or reading (the "current" status), completed, planned, onhold, dropped.
  final String status;

  /// AniList genre names when known (details/search fill them in);
  /// the profile donut counts these. Empty for older entries.
  final List<String> genres;

  /// Total episodes/chapters when AniList states one, for progress
  /// fractions. Null means unknown — no fraction is invented.
  final int? totalUnits;

  ListEntry copyWith({
    String? status,
    List<String>? genres,
    int? totalUnits,
    String? cover,
    bool? manhwa,
  }) => ListEntry(
    id: id,
    manga: manga,
    manhwa: manhwa ?? this.manhwa,
    title: title,
    cover: cover ?? this.cover,
    status: status ?? this.status,
    genres: genres ?? this.genres,
    totalUnits: totalUnits ?? this.totalUnits,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'm': manga,
    't': title,
    'c': cover,
    's': status,
    'g': genres,
    'u': totalUnits,
    if (manhwa) 'mh': true,
  };
  static ListEntry fromJson(Map<String, dynamic> j) => ListEntry(
    id: j['id'] as int,
    manga: j['m'] as bool,
    title: j['t'] as String,
    cover: j['c'] as String,
    status: j['s'] as String,
    genres: [for (final g in (j['g'] as List? ?? [])) '$g'],
    totalUnits: (j['u'] as num?)?.toInt(),
    manhwa: j['mh'] == true,
  );
}

/// Personal list kept on this device only (no account, no server).
class MyList extends ChangeNotifier {
  MyList([SharedPreferences? prefs]) : _prefs = prefs;
  SharedPreferences? _prefs;
  Future<void> Function(int id, ListEntry? entry)? onEdit;
  int editRevision = 0;
  static String get _key => AccountScope.key('my_list_v1');
  final Map<int, ListEntry> _items = {};

  /// The statuses a title can have. The first one is the "current" one for its kind.
  static List<String> statusesFor({required bool manga}) => [
    manga ? 'reading' : 'watching',
    'completed',
    'planned',
    'onhold',
    'dropped',
  ];

  Future<void> load({bool force = false}) async {
    final key = _key;
    if (force) _items.clear();
    try {
      final p = _prefs ??= await SharedPreferences.getInstance();
      if (key != _key) return;
      final raw = p.getString(key);
      if (raw == null) return;
      for (final x in jsonDecode(raw) as List) {
        final e = ListEntry.fromJson(x as Map<String, dynamic>);
        _items[e.id] = e;
      }
      notifyListeners();
    } catch (_) {}
  }

  ListEntry? of(int? id) => id == null ? null : _items[id];

  /// Every entry, insertion order (oldest first).
  List<ListEntry> get entries => _items.values.toList();
  List<ListEntry> withStatus(String status) => [
    for (final e in _items.values)
      if (e.status == status) e,
  ];
  int get count => _items.length;

  Future<void> set(ListEntry e, {bool sync = true}) async {
    final revision = AccountScope.revision;
    if (sync) editRevision++;
    _items[e.id] = e;
    notifyListeners();
    await _save();
    if (sync && revision == AccountScope.revision) await onEdit?.call(e.id, e);
  }

  /// Fills in posters for rows that have none (imported rows whose
  /// match carried no cover, older entries): [lookup] resolves AniList
  /// ids to cover URLs in one batch, results persist so the poster
  /// sticks. Rows AniList genuinely has no poster for keep the
  /// placeholder. Returns how many were filled.
  bool _backfilling = false;

  Future<int> backfillCovers(
    Future<Map<int, String>> Function(List<int> ids) lookup,
  ) async {
    if (_backfilling) return 0;
    final missing = [
      for (final e in _items.values)
        if (e.cover.isEmpty && e.id > 0) e.id,
    ];
    if (missing.isEmpty) return 0;
    _backfilling = true;
    try {
      Map<int, String> covers;
      try {
        covers = await lookup(missing);
      } catch (_) {
        return 0; // offline/rate-limited: placeholder until next open
      }
      var filled = 0;
      for (final id in missing) {
        final cover = covers[id];
        final entry = _items[id];
        // Never overwrite a cover that arrived while looking up.
        if (cover != null &&
            cover.isNotEmpty &&
            entry != null &&
            entry.cover.isEmpty) {
          _items[id] = entry.copyWith(cover: cover);
          filled++;
        }
      }
      if (filled > 0) {
        notifyListeners();
        await _save();
      }
      return filled;
    } finally {
      _backfilling = false;
    }
  }

  Future<void> remove(int id, {bool sync = true}) async {
    final revision = AccountScope.revision;
    if (_items.remove(id) != null) {
      if (sync) editRevision++;
      notifyListeners();
      await _save();
      if (sync && revision == AccountScope.revision) {
        await onEdit?.call(id, null);
      }
    }
  }

  Future<void> _save() async {
    final key = _key;
    final contents = jsonEncode([for (final e in _items.values) e.toJson()]);
    try {
      final p = _prefs ??= await SharedPreferences.getInstance();
      await p.setString(key, contents);
    } catch (_) {}
  }
}

final myList = MyList();
