import '../supabase/supabase_client.dart';

/// Usernames (0004). Rules are enforced by the database; this only calls it.
class UsernameRepository {
  UsernameRepository(this._sb);
  final SupabaseClient _sb;

  static final _valid = RegExp(r'^[a-z0-9_]{3,20}$');
  static bool isValid(String v) => _valid.hasMatch(v.toLowerCase());

  /// Current username, or null if none is chosen yet.
  Future<String?> mine() async {
    if (!_sb.signedIn) return null;
    final rows = await _sb.select(
      'profiles',
      query: 'select=username&id=eq.${_sb.session!.userId}',
    );
    if (rows.isEmpty) return null;
    return (rows.first as Map)['username'] as String?;
  }

  Future<bool> available(String name) async =>
      (await _sb.rpc('username_available', {'u': name.toLowerCase()})) == true;

  Future<void> set(String name) =>
      _sb.rpc('set_username', {'u': name.toLowerCase()});
}
