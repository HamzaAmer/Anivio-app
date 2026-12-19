import 'dart:async';

import 'package:anivio/data/account_scope.dart';
import 'package:anivio/data/import/import_job.dart';
import 'package:anivio/data/import/import_models.dart';
import 'package:anivio/data/import/import_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _DelayedImporter implements SyncImporter {
  _DelayedImporter({this.fetchGate});
  final Completer<void>? fetchGate;
  final saving = Completer<void>();
  final finishSave = Completer<void>();

  @override
  Future<ImportedHistory> fetchHistory(ImportProvider provider) async {
    if (fetchGate != null) await fetchGate!.future;
    return ImportedHistory(
      provider: provider,
      items: const [],
      fetchedAt: DateTime(2026),
    );
  }

  @override
  Future<List<MatchedImportItem>> matchHistory(ImportedHistory history) async =>
      [];

  @override
  Future<ImportApplyResult> applyConfirmed(
    List<MatchedImportItem> items,
  ) async => const ImportApplyResult(
    appliedTitles: 1,
    errors: ['Account A private title'],
  );

  @override
  Future<void> setLastImport(
    ImportProvider provider,
    DateTime when, {
    int? titles,
    int? episodes,
  }) async {
    saving.complete();
    await finishSave.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final startNext in [false, true]) {
    test(
      'late import completion cannot restore account A (new job: $startNext)',
      () async {
        AccountScope.userId = 'account-a';
        final importer = _DelayedImporter();
        final job = ImportJob();
        final nextFetch = Completer<void>();
        addTearDown(() {
          AccountScope.userId = null;
          if (!nextFetch.isCompleted) nextFetch.complete();
          job.dispose();
        });
        job.start(importer: importer, provider: ImportProvider.animeCloud);
        await Future<void>.delayed(Duration.zero);
        expect(job.phase, ImportJobPhase.reviewReady);
        job.applyReview();
        await importer.saving.future;
        AccountScope.userId = 'account-b';
        job.resetForAccountChange();
        if (startNext) {
          job.start(
            importer: _DelayedImporter(fetchGate: nextFetch),
            provider: ImportProvider.animeCloud,
          );
        }
        importer.finishSave.complete();
        await Future<void>.delayed(Duration.zero);
        expect(
          job.phase,
          startNext ? ImportJobPhase.fetching : ImportJobPhase.idle,
        );
        expect(job.result, isNull);
        expect(job.reviewItems, isEmpty);
      },
    );
  }
}
