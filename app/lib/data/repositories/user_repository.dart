import '../mock/mock_data.dart';
import '../models.dart';
import '../supabase/sync_repository.dart';

/// Per-user data. Mock for now; the Supabase implementation replaces it.
abstract class UserRepository {
  List<Media> get continueWatching;
  Media? get continueReading;
  List<Media> get library;
}

class MockUserRepository implements UserRepository {
  @override
  List<Media> get continueWatching => MockData.continueWatching;
  @override
  Media? get continueReading => MockData.continueReading;
  @override
  List<Media> get library => MockData.library;
}

/// Real per-user lists from Supabase: library entries with status watching or reading,
/// plus the last episode or chapter from the progress table.
class LiveUserRepository implements UserRepository {
  LiveUserRepository(this._sync);
  final SyncRepository _sync;
  List<Media> _watching = const [];
  Media? _reading;

  @override
  List<Media> get continueWatching => _watching;
  @override
  Media? get continueReading => _reading;
  @override
  List<Media> get library => const [];

  void clear() {
    _watching = const [];
    _reading = null;
  }

  Future<void> refresh() async {
    if (!_sync.available) {
      _watching = const [];
      _reading = null;
      return;
    }
    final userId = _sync.userId;
    final rows = await _sync.library();
    if (userId != _sync.userId) return;
    final prog = await _sync.progress();
    if (userId != _sync.userId) return;
    applySnapshot(rows, prog);
  }

  void applySnapshot(List<LibraryRow> rows, Map<int, String> prog) {
    Media toMedia(LibraryRow r) {
      final p = prog[r.mediaId];
      final label = p == null
          ? ''
          : (r.mediaType == 'MANGA' ? 'Ch $p' : 'Ep $p');
      return Media(
        r.title,
        r.coverUrl ?? '',
        id: r.mediaId,
        meta: label.isEmpty ? (r.mediaType == 'MANGA' ? 'Ch' : 'Ep') : label,
      );
    }

    _watching = [
      for (final r in rows)
        if (r.mediaType == 'ANIME' && r.status == 'watching') toMedia(r),
    ];
    final reading = rows.where(
      (r) => r.mediaType == 'MANGA' && r.status == 'reading',
    );
    _reading = reading.isEmpty ? null : toMedia(reading.first);
  }
}
