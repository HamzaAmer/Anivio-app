import 'dart:math';

import '../api/api_client.dart' show ApiException;
import '../supabase/supabase_client.dart';

/// One work room / watch-party room (migration 0007).
class Room {
  const Room({
    required this.id,
    required this.hostId,
    required this.title,
    required this.mediaId,
    required this.mediaTitle,
    required this.episode,
    required this.code,
    required this.playing,
    required this.positionSeconds,
    required this.playbackUpdatedAt,
    required this.createdAt,
    this.expiresAt,
    this.memberCount = 0,
    this.joined = false,
    this.isPublic = true,
  });

  final String id, hostId, title, mediaTitle, code;
  final int? mediaId;
  final int episode;
  final bool playing;
  final int positionSeconds;
  final DateTime playbackUpdatedAt, createdAt;
  final DateTime? expiresAt;
  bool get expired => expiresAt != null && !expiresAt!.isAfter(DateTime.now());
  String get expiryLabel {
    final e = expiresAt;
    if (e == null) return '';
    final d = e.difference(DateTime.now());
    if (d.inMinutes < 60) return 'تنتهي بعد ${d.inMinutes.clamp(1, 59)} دقيقة';
    if (d.inHours < 24) return 'تنتهي بعد ${d.inHours} ساعة';
    return 'تنتهي بعد ${d.inDays} يوم';
  }

  final int memberCount;
  final bool joined;

  /// Creator's choice: public rooms are listed for everyone;
  /// private rooms are reachable only by their code (host and
  /// members still see them in their own list).
  final bool isPublic;

  /// Where the host's playback should be right now: the broadcast
  /// position, advanced by wall-clock while playing. The host
  /// broadcasts every few seconds; a stamp older than 20s means
  /// the host is gone, so the position stops advancing instead of
  /// chasing a ghost "playing" room forever.
  int get livePositionSeconds {
    if (!playing) return positionSeconds;
    final elapsed = DateTime.now().difference(playbackUpdatedAt).inSeconds;
    return positionSeconds + (elapsed > 20 ? 0 : elapsed);
  }

  /// Host has not broadcast recently: treat the room as paused.
  bool get hostStale =>
      playing && DateTime.now().difference(playbackUpdatedAt).inSeconds > 20;

  Room copyWith({
    int? memberCount,
    bool? joined,
    bool? isPublic,
    int? episode,
  }) => Room(
    id: id,
    hostId: hostId,
    title: title,
    mediaId: mediaId,
    mediaTitle: mediaTitle,
    episode: episode ?? this.episode,
    code: code,
    playing: playing,
    positionSeconds: positionSeconds,
    playbackUpdatedAt: playbackUpdatedAt,
    createdAt: createdAt,
    expiresAt: expiresAt,
    memberCount: memberCount ?? this.memberCount,
    joined: joined ?? this.joined,
    isPublic: isPublic ?? this.isPublic,
  );
}

class RoomMessage {
  const RoomMessage(
    this.id,
    this.userId,
    this.author,
    this.body,
    this.createdAt, {
    this.episode = 1,
  });
  final String id, userId, author, body;
  final DateTime createdAt;

  /// The episode this comment belongs to (the room's episode when
  /// it was sent); comments never leak across episodes.
  final int episode;
}

/// Thrown when migration 0007 has not been applied yet, so screens
/// show the honest waiting-on-the-server state instead of an error.
class RoomsNotReadyException implements Exception {
  const RoomsNotReadyException();
  @override
  String toString() => 'rooms migration not applied';
}

/// What the community rooms section and the player party panel call.
abstract interface class RoomsSource {
  bool get configured;
  bool get signedIn;
  String get me;
  Future<List<Room>> rooms();
  Future<Room> createRoom({
    required String title,
    int? mediaId,
    required String mediaTitle,
    required int episode,
    bool isPublic = true,
    Duration duration = const Duration(days: 1),
  });
  Future<Room> joinByCode(String code);
  Future<void> join(Room room);
  Future<void> leave(Room room);

  /// Episode comments inside the room: only [episode]'s thread.
  Future<List<RoomMessage>> messages(String roomId, {required int episode});
  Future<void> sendMessage(String roomId, String body, {required int episode});

  /// Host only (RLS): broadcast play/pause/seek to the room.
  Future<void> broadcast(
    String roomId, {
    required bool playing,
    required int positionSeconds,
    int? episode,
  });

  /// The room's current playback state, for members following along.
  Future<Room?> room(String roomId);
}

class RoomsRepository implements RoomsSource {
  RoomsRepository(this._sb);
  final SupabaseClient _sb;

  @override
  bool get configured => _sb.configured;
  @override
  bool get signedIn => _sb.signedIn;
  @override
  String get me => _sb.session?.userId ?? '';

  /// The public author name: the account's display name, else
  /// «مستخدم». The email address (or its local part) is never
  /// published as an author name.
  String get _name {
    final n = _sb.session?.displayName?.trim() ?? '';
    return n.isNotEmpty ? n : 'مستخدم';
  }

  String _adminFor = '';
  bool _admin = false;

  /// Owner admin (0022) lists every room, private included, so he
  /// can delete any of them; everyone else keeps the privacy
  /// boundary below. Server RLS enforces both sides.
  Future<bool> _isAdmin() async {
    if (me.isEmpty) return false;
    if (_adminFor == me) return _admin;
    try {
      final raw = await _sb.rpc('admin_status');
      _adminFor = me;
      _admin = raw is Map && raw['is_admin'] == true;
    } catch (_) {
      _admin = false;
    }
    return _admin;
  }

  static const _cols =
      'id,host_id,title,media_id,media_title,episode,code,playing,'
      'position_seconds,playback_updated_at,created_at,expires_at,is_public,'
      'room_members(user_id)';

  /// Before migration 0012 adds is_public, the same select without
  /// it; privacy then rides on the PRV code prefix (see _newCode).
  static const _colsNoPublic =
      'id,host_id,title,media_id,media_title,episode,code,playing,'
      'position_seconds,playback_updated_at,created_at,'
      'room_members(user_id)';

  /// Same columns without the members embed, for a database whose
  /// room_members foreign key predates the current migration (the
  /// embed then fails with PGRST200 even though the tables exist).
  static const _colsPlain =
      'id,host_id,title,media_id,media_title,episode,code,playing,'
      'position_seconds,playback_updated_at,created_at';

  /// Only a genuinely missing table means "migration not applied
  /// yet": PostgREST PGRST205 / Postgres 42P01. Everything else —
  /// a missing column (PGRST204/42703), a missing relationship
  /// (PGRST200), a constraint violation on a legacy column, an
  /// RLS/grant refusal (42501) — is schema drift on an applied
  /// migration and must surface as a real failure with retry, not
  /// as the "waiting for server activation" state. The old
  /// message-substring check misread all of those ("Could not find
  /// the 'code' column of 'rooms'…", "null value in column
  /// \"anime_id\" of relation \"rooms\" violates not-null…") as
  /// not-ready, so rooms looked unactivated forever.
  static bool _isTableMissing(ApiException e) {
    if (e.code == 'PGRST205' || e.code == '42P01') return true;
    final m = e.message.toLowerCase();
    return m.contains('pgrst205') ||
        m.contains('could not find the table') ||
        (m.contains('relation') &&
            (m.contains('rooms') || m.contains('room_')) &&
            m.contains('does not exist'));
  }

  Future<T> _guard<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on ApiException catch (e) {
      if (_isTableMissing(e)) throw const RoomsNotReadyException();
      rethrow;
    }
  }

  /// Select rooms, retrying without the members embed when the
  /// relationship is missing from the schema cache (PGRST200).
  Future<List<dynamic>> _selectRooms(String suffix) async {
    // Degrade column set by column set: is_public (0012) and the
    // members embed may each be missing on an older database.
    for (final cols in [_cols, _colsNoPublic, _colsPlain]) {
      try {
        return await _sb.select('rooms', query: 'select=$cols&$suffix');
      } on ApiException catch (e) {
        final m = e.message.toLowerCase();
        final schemaGap =
            e.code == 'PGRST200' ||
            e.code == 'PGRST204' ||
            e.code == '42703' ||
            m.contains('relationship') ||
            m.contains('is_public');
        if (!schemaGap || cols == _colsPlain) rethrow;
      }
    }
    throw ApiException('rooms select failed');
  }

  Room? _parse(dynamic r) {
    if (r is! Map || r['id'] is! String) return null;
    final members = r['room_members'] is List
        ? r['room_members'] as List
        : const [];
    DateTime date(dynamic v) => DateTime.tryParse('$v') ?? DateTime.now();
    return Room(
      id: r['id'] as String,
      hostId: '${r['host_id'] ?? ''}',
      title: '${r['title'] ?? ''}',
      mediaId: (r['media_id'] as num?)?.toInt(),
      mediaTitle: '${r['media_title'] ?? ''}',
      episode: (r['episode'] as num?)?.toInt() ?? 1,
      code: '${r['code'] ?? ''}',
      playing: r['playing'] == true,
      positionSeconds: (r['position_seconds'] as num?)?.toInt() ?? 0,
      playbackUpdatedAt: date(r['playback_updated_at']),
      createdAt: date(r['created_at']),
      expiresAt: DateTime.tryParse('${r['expires_at'] ?? ''}'),
      memberCount: members.length,
      joined: members.any((m) => m is Map && m['user_id'] == me),
      isPublic: r['is_public'] is bool
          ? r['is_public'] as bool
          : !'${r['code'] ?? ''}'.startsWith('PRV'),
    );
  }

  @override
  Future<List<Room>> rooms() => _guard(() async {
    // Server-side filtering first: ask only for public rooms and my
    // own, then fetch private rooms I joined by id. A private room
    // (and its code) is never sent to an outsider's client to be
    // filtered locally — RLS (migration 0013) enforces the same
    // boundary on the server.
    try {
      await _sb.rpc('cleanup_expired_rooms', {});
    } catch (_) {}
    try {
      final admin = await _isAdmin();
      final mine = admin
          ? ''
          : me.isEmpty
          ? 'is_public.eq.true&'
          : 'or=(is_public.eq.true,host_id.eq.$me)&';
      final rows = await _sb.select(
        'rooms',
        query: 'select=$_cols&${mine}order=created_at.desc&limit=30',
      );
      final rooms = <String, Room>{};
      for (final r in rows) {
        final room = _parse(r);
        if (room != null) rooms[room.id] = room;
      }
      if (me.isNotEmpty) {
        final memberRows = await _sb.select(
          'room_members',
          query: 'select=room_id&user_id=eq.$me',
        );
        final missing = [
          for (final r in memberRows)
            if (r is Map && r['room_id'] is String)
              if (!rooms.containsKey(r['room_id'])) r['room_id'] as String,
        ];
        if (missing.isNotEmpty) {
          final joinedRows = await _sb.select(
            'rooms',
            query:
                'select=$_cols&id=in.(${missing.join(',')})'
                '&order=created_at.desc&limit=30',
          );
          for (final r in joinedRows) {
            if (_parse(r) case final room?) {
              rooms[room.id] = room.copyWith(joined: true);
            }
          }
        }
      }
      final list = rooms.values.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list.where((r) => !r.expired).take(30).toList();
    } on ApiException catch (e) {
      // Pre-0012 database (no is_public column): fall back to the
      // legacy select; the PRV code prefix still marks private
      // rooms and they stay unlisted for outsiders. This path ends
      // once migrations 0012+0013 are applied.
      final m = e.message.toLowerCase();
      final schemaGap =
          e.code == 'PGRST200' ||
          e.code == 'PGRST204' ||
          e.code == '42703' ||
          m.contains('relationship') ||
          m.contains('is_public');
      if (!schemaGap) rethrow;
      final rows = await _selectRooms('order=created_at.desc&limit=30');
      return [
        for (final r in rows)
          if (_parse(r) case final room?)
            if (room.isPublic || room.hostId == me || room.joined) room,
      ];
    }
  });

  @override
  Future<Room?> room(String roomId) => _guard(() async {
    final rows = await _selectRooms('id=eq.$roomId&limit=1');
    return rows.isEmpty ? null : _parse(rows.first);
  });

  static String _newCode({bool isPublic = true}) {
    const chars = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    final body = [for (var i = 0; i < 6; i++) chars[rnd.nextInt(chars.length)]]
        .join();
    // Private rooms carry a PRV prefix so they stay unlisted even
    // before migration 0012 adds the is_public column.
    return isPublic ? body : 'PRV$body';
  }

  @override
  Future<Room> createRoom({
    required String title,
    int? mediaId,
    required String mediaTitle,
    required int episode,
    bool isPublic = true,
    Duration duration = const Duration(days: 1),
  }) => _guard(() async {
    // Code collisions are rare (31^6); one retry is plenty.
    for (var attempt = 0; attempt < 2; attempt++) {
      final code = _newCode(isPublic: isPublic);
      try {
        // Preferred path (0026): server computes expires_at from its
        // own clock and inserts room + host membership atomically.
        // A phone clock behind the server made short rooms violate
        // the expiry check, and the old two-step insert could leave
        // an orphan room when the host join failed.
        try {
          final result = await _sb.rpc('create_room', {
            'p_title': title.trim().length > 80
                ? title.trim().substring(0, 80).trim()
                : title.trim(),
            'p_media_id': mediaId,
            'p_media_title': mediaTitle,
            'p_episode': episode,
            'p_code': code,
            'p_is_public': isPublic,
            'p_duration_seconds': duration.inSeconds,
          });
          final room = result is List && result.isNotEmpty
              ? _parse(result.first)
              : null;
          if (room != null) {
            return room.copyWith(
              joined: true,
              memberCount: 1,
              isPublic: isPublic,
            );
          }
          throw ApiException('room create returned nothing');
        } on ApiException catch (e) {
          final m = e.message.toLowerCase();
          final rpcMissing =
              e.code == 'PGRST202' ||
              e.code == '42883' ||
              m.contains('create_room');
          if (!rpcMissing) rethrow;
          // 0026 not applied yet: fall through to the legacy insert.
        }
        final row = <String, dynamic>{
          'host_id': me,
          // rooms.title is capped at 80 chars by the migration; the
          // player builds "مشاهدة <title>", which a long work title
          // pushes past the cap and the insert then fails outright.
          'title': title.trim().length > 80
              ? title.trim().substring(0, 80).trim()
              : title.trim(),
          'media_id': mediaId,
          'media_title': mediaTitle,
          'episode': episode,
          'code': code,
          'is_public': isPublic,
          // No client-computed expires_at: the server default
          // (now() + 1 day) applies until 0026 lands, when the RPC
          // above honours the chosen duration from server time.
        };
        try {
          await _sb.insert('rooms', row);
        } on ApiException catch (e) {
          // is_public column not migrated yet (0012): the PRV code
          // prefix still keeps a private room unlisted.
          final m = e.message.toLowerCase();
          if (e.code != 'PGRST204' &&
              e.code != '42703' &&
              !m.contains('is_public') &&
              !m.contains('expires_at')) {
            rethrow;
          }
          await _sb.insert(
            'rooms',
            row
              ..remove('is_public')
              ..remove('expires_at'),
          );
        }
        final rows = await _selectRooms('code=eq.$code&limit=1');
        final room = rows.isEmpty ? null : _parse(rows.first);
        if (room == null) throw ApiException('room create returned nothing');
        await join(room);
        return room.copyWith(joined: true, memberCount: 1, isPublic: isPublic);
      } on ApiException catch (e) {
        if (attempt == 0 && e.status == 409) continue;
        rethrow;
      }
    }
    throw ApiException('room create failed');
  });

  @override
  Future<Room> joinByCode(String code) => _guard(() async {
    final normalized = code.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{4,12}$').hasMatch(normalized)) {
      throw ApiException('رمز الغرفة غير صحيح');
    }
    final result = await _sb.rpc('join_room_by_code', {
      'room_code': normalized,
    });
    final room = result is List && result.isNotEmpty
        ? _parse(result.first)
        : null;
    if (room == null) {
      throw ApiException(
        'ما لقينا غرفة بهذا الرمز — تأكد منه وحاول مرة ثانية.',
      );
    }
    return room.copyWith(joined: true);
  });

  @override
  Future<void> join(Room room) => _guard(() async {
    final row = {'room_id': room.id, 'user_id': me, 'display_name': _name};
    try {
      await _sb.upsert('room_members', row, onConflict: 'room_id,user_id');
    } on ApiException catch (e) {
      // merge-duplicates is INSERT … ON CONFLICT DO UPDATE, which
      // needs UPDATE privilege + an UPDATE policy on room_members;
      // migration 0007 granted neither, so joining (and therefore
      // creating, which joins the host) was refused even with the
      // tables in place. A plain insert needs only INSERT; already
      // being a member answers 409, which is success here.
      if (e.status != 403 && e.code != '42501' && e.code != '42P10') {
        rethrow;
      }
      try {
        await _sb.insert('room_members', row);
      } on ApiException catch (e2) {
        if (e2.status != 409) rethrow;
      }
    }
  });

  @override
  Future<void> leave(Room room) => _guard(() async {
    if (room.hostId == me && me.isNotEmpty) {
      // Host leaving closes the room (members/messages cascade):
      // no ghost room left "playing" at a fake position.
      await _sb.delete('rooms', 'id=eq.${room.id}&host_id=eq.$me');
    } else {
      await _sb.delete('room_members', 'room_id=eq.${room.id}&user_id=eq.$me');
    }
  });

  @override
  Future<List<RoomMessage>> messages(String roomId, {required int episode}) =>
      _guard(() async {
        final rows = await _sb.select(
          'room_messages',
          query:
              'select=*&room_id=eq.$roomId&episode=eq.$episode'
              '&order=created_at.desc&limit=200',
        );
        return [
          for (final r in rows.reversed)
            if (r is Map && r['id'] is String && r['body'] is String)
              RoomMessage(
                r['id'] as String,
                '${r['user_id'] ?? ''}',
                (r['author_name'] as String?)?.trim().isNotEmpty == true
                    ? r['author_name'] as String
                    : 'مستخدم',
                r['body'] as String,
                DateTime.tryParse('${r['created_at']}') ?? DateTime.now(),
                episode: (r['episode'] as num?)?.toInt() ?? episode,
              ),
        ];
      });

  @override
  Future<void> sendMessage(
    String roomId,
    String body, {
    required int episode,
  }) => _guard(
    () => _sb.insert('room_messages', {
      'room_id': roomId,
      'user_id': me,
      'author_name': _name,
      'episode': episode,
      'body': body.trim(),
    }),
  );

  @override
  Future<void> broadcast(
    String roomId, {
    required bool playing,
    required int positionSeconds,
    int? episode,
  }) => _guard(
    () => _sb.patch('rooms', 'id=eq.$roomId', {
      'playing': playing,
      'position_seconds': positionSeconds,
      'playback_updated_at': DateTime.now().toUtc().toIso8601String(),
      'episode': ?episode,
    }),
  );
}
