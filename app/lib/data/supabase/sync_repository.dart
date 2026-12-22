import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'supabase_client.dart';

class LibraryRow {
  const LibraryRow(
    this.mediaId,
    this.mediaType,
    this.title,
    this.coverUrl,
    this.status,
  );
  final int mediaId;
  final String mediaType; // ANIME | MANGA
  final String title;
  final String? coverUrl;
  final String status; // watching | reading | completed | planned | dropped
}

/// Library, progress and settings in the user's own Supabase rows (RLS enforced server side).
class SyncRepository {
  SyncRepository(this._sb);
  final SupabaseClient _sb;

  bool get available => _sb.configured && _sb.signedIn;
  String? get userId => _sb.session?.userId;
  String get _uid => _sb.session!.userId;

  /// Set by the app to the chosen profile id. Null keeps the account-wide rows (before 0003).
  String? profileId;
  String get _pf => profileId == null ? '' : '&profile_id=eq.$profileId';
  Map<String, dynamic> get _pfRow =>
      profileId == null ? {} : {'profile_id': profileId};
  String get _conflict =>
      profileId == null ? 'user_id,media_id' : 'profile_id,media_id';

  Future<List<LibraryRow>> library() async {
    final rows = await _sb.selectAll(
      'library_entries',
      query: 'select=*&order=media_id.asc$_pf',
    );
    return [
      for (final r in rows)
        LibraryRow(
          r['media_id'] as int,
          r['media_type'] as String,
          r['title'] as String,
          r['cover_url'] as String?,
          r['status'] as String,
        ),
    ];
  }

  Future<void> saveLibrary(LibraryRow r) => _queueUpsert('library_entries', {
    'user_id': _uid,
    'media_id': r.mediaId,
    'media_type': r.mediaType,
    'title': r.title,
    'cover_url': r.coverUrl,
    'status': r.status,
    ..._pfRow,
  }, onConflict: _conflict);

  Future<void> removeLibrary(int mediaId) => _enqueue({
    'table': 'library_entries',
    'delete': 'media_id=eq.$mediaId$_pf',
  });

  /// media_id -> last episode or chapter number.
  Future<Map<int, String>> progress({String? kind}) async {
    final rows = await _sb.selectAll(
      'progress',
      query:
          'select=media_id,position&order=media_id.asc${kind == null ? '' : '&kind=eq.${Uri.encodeQueryComponent(kind)}'}$_pf',
    );
    return {
      for (final r in rows) r['media_id'] as int: r['position'] as String,
    };
  }

  Future<void> saveProgress(
    int mediaId,
    String kind,
    String position, {
    String? chapterId,
  }) => _queueUpsert('progress', {
    'user_id': _uid,
    'media_id': mediaId,
    'kind': kind,
    'position': position,
    'chapter_id': chapterId,
    ..._pfRow,
  }, onConflict: _conflict);

  /// Deletes the synced progress row (Mia undo of a progress write
  /// that created it): the undo must reach the server, not just
  /// the local sets, or the next sync resurrects the position.
  Future<void> removeProgress(int mediaId, String kind) => _enqueue({
    'table': 'progress',
    'delete':
        'media_id=eq.$mediaId&kind=eq.${Uri.encodeQueryComponent(kind)}$_pf',
  });

  Future<List<Map<String, dynamic>>> progressRows() async {
    final rows = await _sb.selectAll(
      'progress',
      query: 'select=media_id,kind,position,chapter_id&order=media_id.asc$_pf',
    );
    return [for (final row in rows) Map<String, dynamic>.from(row as Map)];
  }

  Future<void> _writes = Future<void>.value();
  Future<void>? _flushing;

  String _queueKey(String uid) => 'u_${uid}_sync_outbox_v1';

  Future<void> _queueUpsert(
    String table,
    Map<String, dynamic> row, {
    String onConflict = '',
  }) => _enqueue({'table': table, 'row': row, 'conflict': onConflict});

  Future<void> _enqueue(Map<String, dynamic> operation) {
    final uid = _uid;
    final key = _queueKey(uid);
    final next = _writes.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final queued = prefs.getStringList(key) ?? [];
      await prefs.setStringList(key, [...queued, jsonEncode(operation)]);
    });
    _writes = next.catchError((Object _) {});
    return next.then((_) {
      unawaited(flushPending().catchError((Object _) {}));
    });
  }

  Future<void> flushPending() {
    final running = _flushing;
    if (running != null) return running;
    final uid = userId;
    if (uid == null) return Future<void>.value();
    final future = _flush(uid);
    _flushing = future;
    future.then(
      (_) {
        if (identical(_flushing, future)) _flushing = null;
      },
      onError: (Object _) {
        if (identical(_flushing, future)) _flushing = null;
      },
    );
    return future;
  }

  Future<void> _flush(String uid) async {
    await _writes;
    final prefs = await SharedPreferences.getInstance();
    final key = _queueKey(uid);
    while (userId == uid) {
      final queued = prefs.getStringList(key) ?? [];
      if (queued.isEmpty) return;
      final encoded = queued.first;
      final operation = jsonDecode(encoded) as Map<String, dynamic>;
      if (operation['delete'] case final String filter) {
        final scopedFilter =
            profileId != null && !filter.contains('profile_id=')
            ? '$filter&profile_id=eq.$profileId'
            : filter;
        await _sb.delete(operation['table'] as String, scopedFilter);
      } else {
        final row = Map<String, dynamic>.from(operation['row'] as Map);
        if (row['user_id'] != uid) throw StateError('outbox account mismatch');
        var conflict = operation['conflict'] as String;
        if (row['profile_id'] == null && profileId != null) {
          row['profile_id'] = profileId;
          conflict = 'profile_id,media_id';
        }
        await _sb.upsert(
          operation['table'] as String,
          row,
          onConflict: conflict,
        );
      }
      // Serialize removal with new edits so an enqueue cannot be lost.
      final removal = _writes.then((_) async {
        final current = prefs.getStringList(key) ?? [];
        if (current.isNotEmpty && current.first == encoded) {
          await prefs.setStringList(key, current.sublist(1));
        }
      });
      _writes = removal.catchError((Object _) {});
      await removal;
    }
  }

  Future<Map<String, dynamic>> settings() async {
    final rows = await _sb.select('user_settings', query: 'select=data');
    return rows.isEmpty
        ? {}
        : Map<String, dynamic>.from(rows.first['data'] as Map);
  }

  Future<void> saveSettings(Map<String, dynamic> data) => _sb.upsert(
    'user_settings',
    {'user_id': _uid, 'data': data},
    onConflict: 'user_id',
  );
}
