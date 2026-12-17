import '../supabase/supabase_client.dart';

class Post {
  const Post(
    this.id,
    this.userId,
    this.author,
    this.body,
    this.createdAt,
    this.likes,
    this.liked,
    this.replies,
  );
  final String id, userId, author, body;
  final DateTime createdAt;
  final int likes, replies;
  final bool liked;
  Post copyWith({int? likes, bool? liked, int? replies}) => Post(
    id,
    userId,
    author,
    body,
    createdAt,
    likes ?? this.likes,
    liked ?? this.liked,
    replies ?? this.replies,
  );
}

class Reply {
  const Reply(this.id, this.userId, this.author, this.body, this.createdAt);
  final String id, userId, author, body;
  final DateTime createdAt;
}

class AppNotification {
  const AppNotification(
    this.id,
    this.kind,
    this.who,
    this.postId,
    this.read,
    this.createdAt,
  );
  final String id, kind, who;
  final String? postId;
  final bool read;
  final DateTime createdAt;
}

/// What the community and notifications screens call. Injected so
/// widget tests use a fake and never touch the network.
abstract interface class CommunitySource {
  bool get configured;
  bool get signedIn;
  String get me;
  Future<List<Post>> feed({int offset = 0, int limit = 50});
  Future<void> createPost(String body);
  Future<void> deletePost(String id);
  Future<void> setLike(String postId, bool on);
  Future<List<Reply>> replies(String postId, {int offset = 0, int limit = 30});
  Future<void> addReply(String postId, String body);
  Future<List<AppNotification>> notifications({int offset = 0, int limit = 50});
  Future<void> markAllRead();
  Future<void> markRead(String id);
}

/// Community posts, replies, likes and notifications. Rules live in RLS (0002 migration).
///
/// Parsing is null-tolerant: one malformed row (missing author, bad
/// date, null embed) is skipped or defaulted, never fatal to the feed.
class CommunityRepository implements CommunitySource {
  CommunityRepository(this._sb);
  final SupabaseClient _sb;

  @override
  bool get configured => _sb.configured;
  @override
  bool get signedIn => _sb.signedIn;
  @override
  String get me => _sb.session?.userId ?? '';
  String get _name {
    final e = _sb.session?.email ?? '';
    return e.contains('@') ? e.split('@').first : 'user';
  }

  static String _author(dynamic v) =>
      v is String && v.trim().isNotEmpty ? v : 'مستخدم';
  static DateTime _date(dynamic v) => DateTime.tryParse('$v') ?? DateTime.now();

  /// One post row, or null when it is too malformed to show (no id or
  /// no body). Missing author/date/embeds default instead of throwing.
  static Post? parsePost(dynamic r, String me) {
    if (r is! Map) return null;
    final id = r['id'], body = r['body'];
    if (id is! String || body is! String || body.trim().isEmpty) return null;
    final likes = r['post_likes'] is List ? r['post_likes'] as List : const [];
    final replies = r['replies'] is List ? r['replies'] as List : const [];
    return Post(
      id,
      '${r['user_id'] ?? ''}',
      _author(r['author_name']),
      body,
      _date(r['created_at']),
      likes.length,
      likes.any((l) => l is Map && l['user_id'] == me),
      replies.length,
    );
  }

  @override
  Future<List<Post>> feed({int offset = 0, int limit = 50}) async {
    final rows = await _sb.select(
      'posts',
      query:
          'select=id,user_id,author_name,body,created_at,post_likes(user_id),replies(id)&order=created_at.desc&limit=$limit&offset=$offset',
    );
    return [for (final r in rows) ?parsePost(r, me)];
  }

  @override
  Future<void> createPost(String body) => _sb.upsert('posts', {
    'user_id': me,
    'author_name': _name,
    'body': body.trim(),
  });

  @override
  Future<void> deletePost(String id) => _sb.delete('posts', 'id=eq.$id');

  @override
  Future<void> setLike(String postId, bool on) => on
      ? _sb.upsert('post_likes', {
          'post_id': postId,
          'user_id': me,
        }, onConflict: 'post_id,user_id')
      : _sb.delete('post_likes', 'post_id=eq.$postId&user_id=eq.$me');

  @override
  Future<List<Reply>> replies(
    String postId, {
    int offset = 0,
    int limit = 30,
  }) async {
    final rows = await _sb.select(
      'replies',
      query:
          'select=*&post_id=eq.$postId&order=created_at.asc&limit=$limit&offset=$offset',
    );
    return [
      for (final r in rows)
        if (r is Map && r['id'] is String && r['body'] is String)
          Reply(
            r['id'] as String,
            '${r['user_id'] ?? ''}',
            _author(r['author_name']),
            r['body'] as String,
            _date(r['created_at']),
          ),
    ];
  }

  @override
  Future<void> addReply(String postId, String body) => _sb.upsert('replies', {
    'post_id': postId,
    'user_id': me,
    'author_name': _name,
    'body': body.trim(),
  });

  @override
  Future<List<AppNotification>> notifications({
    int offset = 0,
    int limit = 50,
  }) async {
    final rows = await _sb.select(
      'notifications',
      query: 'select=*&order=created_at.desc&limit=$limit&offset=$offset',
    );
    return [
      for (final r in rows)
        if (r is Map && r['id'] is String)
          AppNotification(
            r['id'] as String,
            '${r['kind'] ?? 'system'}',
            '${r['title'] ?? ''}',
            r['post_id'] as String?,
            r['read'] == true,
            _date(r['created_at']),
          ),
    ];
  }

  @override
  Future<void> markAllRead() =>
      _sb.patch('notifications', 'read=eq.false', {'read': true});

  @override
  Future<void> markRead(String id) =>
      _sb.patch('notifications', 'id=eq.$id', {'read': true});
}
