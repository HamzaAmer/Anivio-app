import '../supabase/supabase_client.dart';

class EpisodeComment {
  const EpisodeComment(
    this.id,
    this.userId,
    this.username,
    this.body,
    this.createdAt,
  );
  final String id, userId, username, body;
  final DateTime createdAt;
}

/// What the details comments sheet calls; tests inject a fake.
abstract interface class CommentsSource {
  String get me;
  bool get signedIn;
  Future<List<EpisodeComment>> list(
    int mediaId,
    String kind,
    String number, {
    int page,
  });
  Future<void> post(int mediaId, String kind, String number, String body);
  Future<void> remove(String id);
}

/// Episode and chapter comments (0006).
class CommentsRepository implements CommentsSource {
  CommentsRepository(this._sb);
  final SupabaseClient _sb;
  @override
  String get me => _sb.session?.userId ?? '';
  @override
  bool get signedIn => _sb.signedIn;
  static const pageSize = 20;

  @override
  Future<List<EpisodeComment>> list(
    int mediaId,
    String kind,
    String number, {
    int page = 0,
  }) async {
    final rows = await _sb.select(
      'episode_comments',
      query:
          'select=id,user_id,username,body,created_at&media_id=eq.$mediaId&kind=eq.$kind'
          '&number=eq.${Uri.encodeQueryComponent(number)}&order=created_at.desc&limit=$pageSize&offset=${page * pageSize}',
    );
    return [
      for (final r in rows)
        if (r is Map && r['id'] is String && r['body'] is String)
          EpisodeComment(
            r['id'] as String,
            '${r['user_id'] ?? ''}',
            '${r['username'] ?? ''}',
            r['body'] as String,
            DateTime.tryParse('${r['created_at'] ?? ''}') ?? DateTime.now(),
          ),
    ];
  }

  @override
  Future<void> post(int mediaId, String kind, String number, String body) =>
      _sb.insert('episode_comments', {
        'user_id': me,
        'media_id': mediaId,
        'kind': kind,
        'number': number,
        'body': body.trim(),
      });

  @override
  Future<void> remove(String id) => _sb.delete('episode_comments', 'id=eq.$id');
}
