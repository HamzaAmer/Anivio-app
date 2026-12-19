import '../account_scope.dart';
import 'package:flutter/foundation.dart';

import 'import_models.dart';
import 'import_service.dart';

/// One import run, owned outside the sync screen so it keeps going
/// when the user leaves the screen and uses the rest of the app.
///
/// Before this, fetch+match+apply state lived in the screen's State:
/// backing out (or tapping a capsule tab) disposed it mid-run, the
/// progress vanished, and returning showed no trace of the run —
/// with a 346-title history the match takes long enough that users
/// will leave. The job holds the whole run (phase, progress label,
/// review items, result, error); the Accounts & Sync card renders
/// whatever the job says, whenever the user comes back, and the
/// review sheet reopens from the card while a review is pending.
///
/// One run at a time, across all providers: a second start while a
/// run is fetching/matching/applying is refused (returns false), so
/// duplicate AniList pressure and double-applies cannot happen.
/// Nothing here is persisted across app restarts — a killed app
/// loses the pending review, and the card simply shows the last
/// completed import as before.

enum ImportJobPhase {
  idle,
  connecting,
  fetching,
  matching,
  reviewReady,
  applying,
  done,
  error,
}

class ImportJob extends ChangeNotifier {
  ImportJobPhase _phase = ImportJobPhase.idle;
  ImportProvider? _provider;
  String _label = '';
  List<MatchedImportItem> _reviewItems = const [];
  List<String> _warnings = const [];
  ImportApplyResult? _result;
  String? _error;
  SyncImporter? _importer;

  ImportJobPhase get phase => _phase;
  ImportProvider? get provider => _provider;

  /// Honest progress label for the card ("جارٍ مطابقة الأعمال… 120/346").
  String get label => _label;
  List<MatchedImportItem> get reviewItems => _reviewItems;
  List<String> get warnings => _warnings;
  ImportApplyResult? get result => _result;
  String? get error => _error;

  /// True while work is actually running (not while a review is
  /// merely waiting for the user, and not after done/error).
  bool get isRunning =>
      _phase == ImportJobPhase.connecting ||
      _phase == ImportJobPhase.fetching ||
      _phase == ImportJobPhase.matching ||
      _phase == ImportJobPhase.applying;

  bool get reviewPending => _phase == ImportJobPhase.reviewReady;

  bool isFor(ImportProvider p) => _provider == p;

  void _set(ImportJobPhase phase, {String? label}) {
    _phase = phase;
    if (label != null) _label = label;
    notifyListeners();
  }

  /// Starts connect (when [connect] is given) + fetch + match in the
  /// background. Returns false without doing anything when a run is
  /// already in progress or a review is still pending — the caller
  /// shows the existing run instead of starting a duplicate.
  ///
  /// [connect] performs the login (credentials stay in the caller's
  /// closure and are dropped with it; the job never stores them).
  void resetForAccountChange() {
    _provider = null;
    _importer = null;
    _reviewItems = const [];
    _warnings = const [];
    _result = null;
    _error = null;
    _set(ImportJobPhase.idle, label: '');
  }

  bool start({
    required SyncImporter importer,
    required ImportProvider provider,
    Future<void> Function()? connect,
  }) {
    if (isRunning || reviewPending) return false;
    _importer = importer;
    _provider = provider;
    _reviewItems = const [];
    _warnings = const [];
    _result = null;
    _error = null;
    _set(
      connect != null ? ImportJobPhase.connecting : ImportJobPhase.fetching,
      label: connect != null ? 'جارٍ الربط…' : 'جارٍ جلب سجلك…',
    );
    // Deliberately unawaited: the run belongs to the job, not to
    // whichever screen started it.
    _run(importer, provider, connect);
    return true;
  }

  Future<void> _run(
    SyncImporter importer,
    ImportProvider provider,
    Future<void> Function()? connect,
  ) async {
    final revision = AccountScope.revision;
    try {
      if (connect != null) {
        await connect();
        if (revision != AccountScope.revision) return;
        _set(ImportJobPhase.fetching, label: 'جارٍ جلب سجلك…');
      }
      // Real progress counts from the importer (Cloud episode
      // resolution, then title matching) drive the card label.
      if (importer is ImportService) {
        importer.onProgress = (label) {
          if (revision != AccountScope.revision || _provider != provider || !isRunning) return;
          _label = label;
          if (label.startsWith('جارٍ مطابقة')) {
            _phase = ImportJobPhase.matching;
          }
          notifyListeners();
        };
      }
      final ImportedHistory history;
      final List<MatchedImportItem> matched;
      try {
        history = await importer.fetchHistory(provider);
        if (revision != AccountScope.revision) return;
        _set(ImportJobPhase.matching, label: 'جارٍ مطابقة الأعمال…');
        matched = await importer.matchHistory(history);
        if (revision != AccountScope.revision) return;
      } finally {
        if (revision == AccountScope.revision && importer is ImportService) importer.onProgress = null;
      }
      _warnings = history.warnings;
      _reviewItems = [
        for (final item in matched)
          item.copyWith(
            confirmed:
                !item.conflict &&
                item.media != null &&
                (item.confidence == MatchConfidence.idMatch ||
                    item.confidence == MatchConfidence.titleYearMatch),
          ),
      ];
      _set(ImportJobPhase.reviewReady, label: '');
    } catch (e) {
      if (revision != AccountScope.revision) return;
      _error = e is ImportException
          ? e.message
          : 'صار خطأ وما تمّتش العملية، تأكد من اتصالك وحاول مرة ثانية.';
      _set(ImportJobPhase.error, label: '');
    }
  }

  /// Replaces the pending review items (toggle changes from the
  /// review sheet). Leaving and returning keeps the user's choices.
  void updateReviewItems(List<MatchedImportItem> items) {
    if (!reviewPending) return;
    _reviewItems = items;
    notifyListeners();
  }

  /// Applies the pending review in the background. Returns false
  /// when there is no pending review or work is already running.
  bool applyReview() {
    final importer = _importer;
    final provider = _provider;
    if (!reviewPending || importer == null || provider == null) {
      return false;
    }
    final items = _reviewItems;
    _set(ImportJobPhase.applying, label: 'جارٍ الاستيراد…');
    _apply(importer, provider, items);
    return true;
  }

  Future<void> _apply(
    SyncImporter importer,
    ImportProvider provider,
    List<MatchedImportItem> items,
  ) async {
    final revision = AccountScope.revision;
    try {
      final result = await importer.applyConfirmed(items);
      if (revision != AccountScope.revision) return;
      await importer.setLastImport(
        provider,
        DateTime.now(),
        titles: result.appliedTitles,
        episodes: result.appliedEpisodes,
      );
      if (revision != AccountScope.revision) return;
      _result = result;
      _reviewItems = const [];
      _warnings = const [];
      _set(ImportJobPhase.done, label: '');
    } catch (e) {
      if (revision != AccountScope.revision) return;
      _error = e is ImportException
          ? e.message
          : 'صار خطأ وما تمّتش العملية، تأكد من اتصالك وحاول مرة ثانية.';
      // Back to review-ready so the user can retry the apply
      // without re-fetching and re-matching the whole history.
      _set(ImportJobPhase.reviewReady, label: '');
    }
  }

  /// Discards a pending review (the sheet's cancel button). The
  /// only way a pending review goes away without applying.
  void discardReview() {
    if (!reviewPending) return;
    _reviewItems = const [];
    _warnings = const [];
    _set(ImportJobPhase.idle, label: '');
  }

  /// Clears a finished/errored run's card state (e.g. after
  /// disconnecting that provider).
  void clearFinished(ImportProvider provider) {
    if (_provider != provider || isRunning || reviewPending) return;
    _result = null;
    _error = null;
    _set(ImportJobPhase.idle, label: '');
  }
}

/// The app-wide job. The sync screen renders this; tests inject
/// their own [ImportJob] so runs never leak between tests.
final ImportJob sharedImportJob = ImportJob();
