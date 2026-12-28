import 'package:flutter/foundation.dart' show ValueNotifier;

import '../supabase/supabase_client.dart';

/// One user's moderation state as the admin sheet shows it.
class ModerationState {
  const ModerationState({this.mutedUntil, this.banned = false});
  final DateTime? mutedUntil;
  final bool banned;

  bool get muted => mutedUntil != null && mutedUntil!.isAfter(DateTime.now());

  static ModerationState parse(dynamic raw) {
    if (raw is! Map) return const ModerationState();
    return ModerationState(
      mutedUntil: DateTime.tryParse('${raw['muted_until'] ?? ''}'),
      banned: raw['banned'] == true,
    );
  }
}

/// Plain Arabic reason when the server refused a social write
/// because the account is muted/banned (0022 triggers), else null.
String? moderationErrorAr(Object error) {
  final text = '$error';
  if (text.contains('user_banned')) {
    return 'حسابك محظور من التعليقات من إدارة Anivio.';
  }
  if (text.contains('user_muted')) {
    return 'أنت مكتوم من التعليقات مؤقتاً من إدارة Anivio.';
  }
  return null;
}

/// Owner-admin moderation (migration 0022). Authority is decided
/// server-side by `admin_users`; this client only asks and shows
/// controls when the server says the signed-in account is admin.
/// A normal user never sees an admin button, and a forged client
/// still cannot act: every RPC re-checks `require_admin()`.
abstract interface class AdminSource {
  String get me;

  /// True only when the server confirms this account is admin.
  /// Cached per account; false while unknown / on any failure.
  ValueNotifier<bool> get isAdmin;
  Future<void> refreshStatus();

  /// Delete a room / post / reply / episode_comment / room_message.
  Future<void> deleteContent(String kind, String id);

  Future<ModerationState> userModeration(String userId);

  /// action: mute (hours), ban, unmute, unban, clear.
  Future<ModerationState> moderateUser(
    String userId,
    String action, {
    int? hours,
  });
}

class AdminRepository implements AdminSource {
  AdminRepository(this._sb);
  final SupabaseClient _sb;

  @override
  String get me => _sb.session?.userId ?? '';

  @override
  final ValueNotifier<bool> isAdmin = ValueNotifier<bool>(false);

  String _statusFor = '';
  Future<void>? _refreshing;

  @override
  Future<void> refreshStatus() {
    final user = me;
    if (user.isEmpty) {
      _statusFor = '';
      isAdmin.value = false;
      return Future.value();
    }
    if (_statusFor == user && _refreshing == null) {
      return Future.value();
    }
    return _refreshing ??= () async {
      try {
        final raw = await _sb.rpc('admin_status');
        // Account may have switched while the call was in flight.
        if (me != user) return;
        _statusFor = user;
        isAdmin.value = raw is Map && raw['is_admin'] == true;
      } catch (_) {
        // Migration not applied yet or offline: no admin UI, and
        // retry on the next screen entry (status stays uncached).
        if (me == user) isAdmin.value = false;
      } finally {
        _refreshing = null;
      }
    }();
  }

  @override
  Future<void> deleteContent(String kind, String id) async {
    await _sb.rpc('admin_delete_content', {'p_kind': kind, 'p_id': id});
  }

  @override
  Future<ModerationState> userModeration(String userId) async =>
      ModerationState.parse(
        await _sb.rpc('admin_user_moderation', {'p_user': userId}),
      );

  @override
  Future<ModerationState> moderateUser(
    String userId,
    String action, {
    int? hours,
  }) async => ModerationState.parse(
    await _sb.rpc('admin_moderate_user', {
      'p_user': userId,
      'p_action': action,
      'p_hours': hours,
    }),
  );
}
