import '../supabase/supabase_client.dart';

/// One "who's watching" profile inside an account.
class AppProfile {
  const AppProfile(this.id, this.name, this.avatarKey, [this.avatarUrl]);
  final String id, name;
  final String avatarKey; // av01..av24
  final String? avatarUrl; // own-bucket storage reference, wins over avatarKey
}

final avatarKeys = [
  for (var i = 1; i <= 24; i++) 'p${i.toString().padLeft(2, '0')}',
];

class ProfileRepository {
  ProfileRepository(this._sb);
  final SupabaseClient _sb;

  Future<List<AppProfile>> list() async {
    final rows = await _sb.select(
      'app_profiles',
      query: 'select=*&order=created_at.asc',
    );
    return [
      for (final r in rows)
        AppProfile(
          r['id'] as String,
          r['name'] as String,
          (r['avatar_key'] ?? 'p01') as String,
          r['avatar_url'] as String?,
        ),
    ];
  }

  Future<void> create(String name, String avatarKey, String? avatarUrl) =>
      _sb.upsert('app_profiles', {
        'user_id': _sb.session!.userId,
        'name': name.trim(),
        'avatar_key': avatarKey,
        'avatar_url': (avatarUrl == null || avatarUrl.trim().isEmpty)
            ? null
            : avatarUrl.trim(),
      });

  Future<void> update(
    String id,
    String name,
    String avatarKey,
    String? avatarUrl,
  ) => _sb.patch('app_profiles', 'id=eq.$id', {
    'name': name.trim(),
    'avatar_key': avatarKey,
    'avatar_url': (avatarUrl == null || avatarUrl.trim().isEmpty)
        ? null
        : avatarUrl.trim(),
  });

  Future<void> delete(String id) => _sb.delete('app_profiles', 'id=eq.$id');

  /// The single profile's avatar (profiles.avatar_url, 0001): a custom
  /// own-bucket storage reference, or 'anivio-avatar:N' preset. Null when
  /// signed out or never set. The app has one profile; app_profiles
  /// above is the retired multi-profile table and is not written here.
  Future<String?> avatar() async {
    if (!_sb.signedIn) return null;
    final rows = await _sb.select(
      'profiles',
      query: 'select=avatar_url&id=eq.${_sb.session!.userId}',
    );
    if (rows.isEmpty) return null;
    return (rows.first as Map)['avatar_url'] as String?;
  }

  Future<void> setAvatar(String? value) async {
    if (!_sb.signedIn) return;
    await _sb.patch('profiles', 'id=eq.${_sb.session!.userId}', {
      'avatar_url': value,
    });
  }
}
