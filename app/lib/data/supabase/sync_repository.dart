import 'supabase_client.dart';

class LibraryRow {
  const LibraryRow(this.mediaId, this.mediaType, this.title, this.coverUrl, this.status);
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
  String get _uid => _sb.session!.userId;

  /// Set by the app to the chosen profile id. Null keeps the account-wide rows (before 0003).
  String? profileId;
  String get _pf => profileId == null ? '' : '&profile_id=eq.$profileId';
  Map<String, dynamic> get _pfRow => profileId == null ? {} : {'profile_id': profileId};
  String get _conflict => profileId == null ? 'user_id,media_id' : 'profile_id,media_id';

  Future<List<LibraryRow>> library() async {
    final rows = await _sb.select('library_entries', query: 'select=*&order=updated_at.desc$_pf');
    return [
      for (final r in rows)
        LibraryRow(r['media_id'] as int, r['media_type'] as String, r['title'] as String,
            r['cover_url'] as String?, r['status'] as String)
    ];
  }

  Future<void> saveLibrary(LibraryRow r) => _sb.upsert(
      'library_entries',
      {
        'user_id': _uid,
        'media_id': r.mediaId,
        'media_type': r.mediaType,
        'title': r.title,
        'cover_url': r.coverUrl,
        'status': r.status,
        ..._pfRow,
      },
      onConflict: _conflict);

  Future<void> removeLibrary(int mediaId) => _sb.delete('library_entries', 'media_id=eq.$mediaId$_pf');

  /// media_id -> last episode or chapter number.
  Future<Map<int, String>> progress() async {
    final rows = await _sb.select('progress', query: 'select=media_id,position$_pf');
    return {for (final r in rows) r['media_id'] as int: r['position'] as String};
  }

  Future<void> saveProgress(int mediaId, String kind, String position, {String? chapterId}) => _sb.upsert(
      'progress',
      {'user_id': _uid, 'media_id': mediaId, 'kind': kind, 'position': position, 'chapter_id': chapterId, ..._pfRow},
      onConflict: _conflict);

  Future<Map<String, dynamic>> settings() async {
    final rows = await _sb.select('user_settings', query: 'select=data');
    return rows.isEmpty ? {} : Map<String, dynamic>.from(rows.first['data'] as Map);
  }

  Future<void> saveSettings(Map<String, dynamic> data) =>
      _sb.upsert('user_settings', {'user_id': _uid, 'data': data}, onConflict: 'user_id');
}
