// Mia conversation persistence: local-first, Supabase-synced when
// signed in (migration 0009_mia_conversations). Conversations are
// user-owned: delete removes the local copy instantly and the server
// row (messages cascade) in the same action. Guest conversations
// stay on-device only. Nothing here is used for training or sharing.
import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'account_scope.dart';
import 'assistant_name.dart' show assistantNameInline;
import 'mia_repository.dart';
import 'supabase/supabase_client.dart';

class MiaStoredMessage {
  const MiaStoredMessage({
    required this.text,
    this.mine = false,
    this.error = false,
    this.reply,
  });
  final String text;
  final bool mine;
  final bool error;
  final MiaReply? reply;

  Map<String, dynamic> toJson() => {
    'text': text,
    'mine': mine,
    'error': error,
    if (reply != null) 'reply': reply!.toJson(),
  };

  static MiaStoredMessage? fromJson(dynamic j) {
    if (j is! Map || '${j['text'] ?? ''}'.isEmpty) return null;
    final reply = j['reply'];
    return MiaStoredMessage(
      text: '${j['text']}',
      mine: j['mine'] == true,
      error: j['error'] == true,
      reply: reply is Map
          ? MiaReply.fromJson(Map<String, dynamic>.from(reply))
          : null,
    );
  }
}

class MiaStoredConversation {
  const MiaStoredConversation({
    required this.id,
    required this.messages,
    required this.updatedAt,
    this.context,
    this.cap,
    this.capMedium,
  });
  final String id;
  final List<MiaStoredMessage> messages;
  final DateTime updatedAt;
  final MiaScreenContext? context;
  final num? cap;
  final String? capMedium;

  String get title {
    for (final m in messages) {
      if (m.mine) return m.text;
    }
    return 'محادثة مع $assistantNameInline';
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'updated_at': updatedAt.toIso8601String(),
    'messages': [for (final m in messages) m.toJson()],
    if (context != null) 'context': context!.toJson(),
    'cap': cap,
    'cap_medium': capMedium,
  };

  static MiaStoredConversation? fromJson(dynamic j) {
    if (j is! Map) return null;
    final id = '${j['id'] ?? ''}';
    final messages = [
      for (final m in (j['messages'] as List? ?? const []))
        ?MiaStoredMessage.fromJson(m),
    ];
    if (id.isEmpty || messages.isEmpty) return null;
    return MiaStoredConversation(
      id: id,
      messages: messages,
      updatedAt:
          DateTime.tryParse('${j['updated_at'] ?? ''}') ?? DateTime.now(),
      context: MiaScreenContext.fromJson(j['context']),
      cap: j['cap'] as num?,
      capMedium: j['cap_medium'] as String?,
    );
  }
}

class MiaConversationStore {
  MiaConversationStore(this._supabase);
  final SupabaseClient _supabase;
  static String get _key => AccountScope.key('mia_conversations_v1');
  static String get _tombstoneKey =>
      AccountScope.key('mia_conversations_deleted_v1');
  static const _maxConversations = 50;
  static const _maxMessages = 200;
  static const _maxTombstones = 200;

  String? get _uid {
    final id = _supabase.session?.userId ?? '';
    return _supabase.signedIn && id.isNotEmpty ? id : null;
  }

  Future<List<MiaStoredConversation>> _local(String key) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(key);
      if (raw == null || raw.isEmpty) return [];
      final list = jsonDecode(raw) as List;
      return [for (final j in list) ?MiaStoredConversation.fromJson(j)];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveLocal(String key, List<MiaStoredConversation> all) async {
    try {
      final p = await SharedPreferences.getInstance();
      final trimmed = [...all]
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      await p.setString(
        key,
        jsonEncode([
          for (final c in trimmed.take(_maxConversations)) c.toJson(),
        ]),
      );
    } catch (_) {}
  }

  /// Ids the user deleted. A delete whose server call failed (or
  /// raced a load) must stay deleted: loads filter these out and
  /// retry the server delete, and saves refuse to resurrect them.
  Future<Set<String>> _tombstones(String key) async {
    try {
      final p = await SharedPreferences.getInstance();
      return (p.getStringList(key) ?? const []).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> _saveTombstones(String key, Set<String> ids) async {
    try {
      final p = await SharedPreferences.getInstance();
      final list = ids.toList();
      await p.setStringList(
        key,
        list.length > _maxTombstones
            ? list.sublist(list.length - _maxTombstones)
            : list,
      );
    } catch (_) {}
  }

  /// Local + remote merged by id (newest wins), newest first.
  /// Two requests total, however many conversations exist.
  Future<List<MiaStoredConversation>> load() async {
    final key = _key;
    final tombKey = _tombstoneKey;
    final uid = _uid;
    final tombstones = await _tombstones(tombKey);
    final byId = <String, MiaStoredConversation>{
      for (final c in await _local(key))
        if (!tombstones.contains(c.id)) c.id: c,
    };
    if (uid != null) {
      try {
        final rows = await _supabase.select(
          'mia_conversations',
          query: 'select=*&order=updated_at.desc&limit=$_maxConversations',
        );
        final remote = <String, Map>{
          for (final row in rows.whereType<Map>())
            if ('${row['id'] ?? ''}'.isNotEmpty) '${row['id']}': row,
        };
        // Deleted-but-still-on-server: retry the delete, never show.
        for (final id in remote.keys.where(tombstones.contains)) {
          unawaited(
            _supabase
                .delete('mia_conversations', 'id=eq.${Uri.encodeComponent(id)}')
                .catchError((_) {}),
          );
        }
        final wanted = [
          for (final id in remote.keys)
            if (!tombstones.contains(id)) id,
        ];
        final messagesByConv = <String, List<Map>>{};
        if (wanted.isNotEmpty && _uid == uid) {
          final inList = wanted.map((id) => '"$id"').join(',');
          final msgs = await _supabase.select(
            'mia_messages',
            query:
                'select=*&conversation_id=in.(${Uri.encodeComponent(inList)})&order=position.asc',
          );
          for (final m in msgs.whereType<Map>()) {
            (messagesByConv['${m['conversation_id']}'] ??= []).add(m);
          }
        }
        for (final id in wanted) {
          final row = remote[id]!;
          final conv = MiaStoredConversation.fromJson({
            'id': id,
            'updated_at': row['updated_at'],
            'context': row['context'],
            'cap': row['cap'],
            'cap_medium': row['cap_medium'],
            'messages': [
              for (final m in messagesByConv[id] ?? const <Map>[])
                {
                  'text': m['text'],
                  'mine': m['role'] == 'user',
                  'error': m['error'] == true,
                  'reply': m['reply'],
                },
            ],
          });
          if (conv == null) continue;
          final local = byId[id];
          if (local == null || conv.updatedAt.isAfter(local.updatedAt)) {
            byId[id] = conv;
          }
        }
      } catch (_) {
        // Table not applied yet / offline: local history still works.
      }
    }
    final out = byId.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    // Only write back under the account the load started for.
    if (_uid == uid && _key == key) await _saveLocal(key, out);
    return out;
  }

  Future<void> save(MiaStoredConversation conv) async {
    if (conv.messages.isEmpty) return;
    final key = _key;
    final tombKey = _tombstoneKey;
    final uid = _uid;
    if ((await _tombstones(tombKey)).contains(conv.id)) return;
    final trimmed = MiaStoredConversation(
      id: conv.id,
      messages: conv.messages.length > _maxMessages
          ? conv.messages.sublist(conv.messages.length - _maxMessages)
          : conv.messages,
      updatedAt: conv.updatedAt,
      context: conv.context,
      cap: conv.cap,
      capMedium: conv.capMedium,
    );
    final all = await _local(key);
    all.removeWhere((c) => c.id == trimmed.id);
    all.insert(0, trimmed);
    await _saveLocal(key, all);
    if (uid == null || _uid != uid) return;
    try {
      await _supabase.upsert('mia_conversations', {
        'id': trimmed.id,
        'user_id': uid,
        'title': trimmed.title,
        'context': trimmed.context?.toJson(),
        'cap': trimmed.cap,
        'cap_medium': trimmed.capMedium,
        'updated_at': trimmed.updatedAt.toUtc().toIso8601String(),
      }, onConflict: 'id');
      if (_uid != uid) return;
      // One bulk upsert for every message (was one request each —
      // up to 200 per save), plus one delete for stale positions
      // past the new end.
      await _supabase.upsertAll('mia_messages', [
        for (var i = 0; i < trimmed.messages.length; i++)
          {
            'id': '${trimmed.id}:$i',
            'conversation_id': trimmed.id,
            'user_id': uid,
            'position': i,
            'role': trimmed.messages[i].mine ? 'user' : 'mia',
            'text': trimmed.messages[i].text,
            'error': trimmed.messages[i].error,
            'reply': trimmed.messages[i].reply?.toJson(),
          },
      ], onConflict: 'id');
      if (_uid != uid) return;
      await _supabase.delete(
        'mia_messages',
        'conversation_id=eq.${Uri.encodeComponent(trimmed.id)}'
            '&position=gte.${trimmed.messages.length}',
      );
    } catch (_) {
      // Local copy is saved; sync retries on next save/load merge.
    }
  }

  /// Instant delete: tombstone first (so no load/save race can
  /// resurrect it), local copy out, server row in the same action.
  Future<void> delete(String id) async {
    final key = _key;
    final tombKey = _tombstoneKey;
    final uid = _uid;
    final tombstones = await _tombstones(tombKey)
      ..add(id);
    await _saveTombstones(tombKey, tombstones);
    final all = await _local(key);
    all.removeWhere((c) => c.id == id);
    await _saveLocal(key, all);
    if (uid == null || _uid != uid) return;
    try {
      await _supabase.delete(
        'mia_conversations',
        'id=eq.${Uri.encodeComponent(id)}',
      );
    } catch (_) {
      // Tombstone stays: the next load retries and never shows it.
    }
  }
}
