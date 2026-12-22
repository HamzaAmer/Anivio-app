/// Shared models for watch-history import/sync (feature/import-sync).
///
/// Pure data: no Flutter, no network, no storage. One [ImportedAnime] is a
/// single title as the source app knows it; [ImportedHistory] is everything
/// one provider returned for one account.
///
/// What never transfers: per-episode resume positions. No source below
/// exposes a position (Cloud's backup has no position column, Slayer's
/// watched-history API has no position field, Witcher's last_watched has no
/// episode number and no position), so the UI must say so honestly.
library;

import '../models.dart';

/// The three source apps. Import is in-app only: Slayer and Witcher are
/// blocked from datacenter IPs, so there is deliberately no server-side
/// import path for them (and none for Cloud either).
enum ImportProvider {
  animeCloud,
  animeSlayer,
  animeWitcher;

  /// Stable id used in storage keys and logs. Never a secret.
  String get id => switch (this) {
    ImportProvider.animeCloud => 'animecloud',
    ImportProvider.animeSlayer => 'animeslayer',
    ImportProvider.animeWitcher => 'animewitcher',
  };
}

/// One title as the source app knows it.
///
/// [sourceId] is the provider's own id (Cloud animeID, Slayer anime_id,
/// Witcher Firestore doc id). [malId]/[anilistId] are canonical ids when the
/// source carries them (Witcher docs carry mal_id; Slayer/Cloud ids are
/// their own). [watchedEpisodes] holds episode *numbers*, never positions.
class ImportedAnime {
  const ImportedAnime({
    required this.sourceId,
    required this.titleAr,
    required this.titleEn,
    this.year,
    this.malId,
    this.anilistId,
    this.cover = '',
    this.watchedEpisodes = const {},
    this.favorite = false,
    this.listStatus,
    this.lastWatchedAt,
    this.note,
  });

  final String sourceId;
  final String titleAr;
  final String titleEn;
  final int? year;
  final int? malId;
  final int? anilistId;
  final String cover;

  /// Watched episode numbers, e.g. {1, 2, 3}. Empty when the source only
  /// knows the title (list/favorite/recent) but not its episodes.
  final Set<int> watchedEpisodes;

  final bool favorite;

  /// Source list status, normalized to Anivio's vocabulary when possible:
  /// 'watching' | 'completed' | 'planned' | 'onhold' | 'dropped'.
  /// Null when the source did not report one.
  final String? listStatus;

  final DateTime? lastWatchedAt;

  /// Human-readable caveat for the review screen, e.g. that episode numbers
  /// could not be resolved for this title. Never contains credentials.
  final String? note;

  /// Title to show in the UI. Arabic first (Arabic-first app); English
  /// when there is no Arabic title.
  String get displayTitle => titleAr.isNotEmpty ? titleAr : titleEn;

  /// Highest watched episode number, 0 when none are known.
  int get maxWatchedEpisode => watchedEpisodes.isEmpty
      ? 0
      : watchedEpisodes.reduce((a, b) => a > b ? a : b);

  ImportedAnime copyWith({
    String? titleAr,
    String? titleEn,
    int? year,
    int? malId,
    int? anilistId,
    String? cover,
    Set<int>? watchedEpisodes,
    bool? favorite,
    String? listStatus,
    DateTime? lastWatchedAt,
    // Nullable-with-sentinel: passing null clears the note (plain
    // `note: note ?? this.note` could never clear it).
    Object? note = _unset,
  }) => ImportedAnime(
    sourceId: sourceId,
    titleAr: titleAr ?? this.titleAr,
    titleEn: titleEn ?? this.titleEn,
    year: year ?? this.year,
    malId: malId ?? this.malId,
    anilistId: anilistId ?? this.anilistId,
    cover: cover ?? this.cover,
    watchedEpisodes: watchedEpisodes ?? this.watchedEpisodes,
    favorite: favorite ?? this.favorite,
    listStatus: listStatus ?? this.listStatus,
    lastWatchedAt: lastWatchedAt ?? this.lastWatchedAt,
    note: note == _unset ? this.note : note as String?,
  );

  static const _unset = Object();
}

/// Everything one provider returned for one account.
class ImportedHistory {
  const ImportedHistory({
    required this.provider,
    required this.items,
    required this.fetchedAt,
    this.warnings = const [],
  });

  final ImportProvider provider;
  final List<ImportedAnime> items;
  final DateTime fetchedAt;

  /// Non-fatal problems (a title whose episodes could not be resolved, a
  /// list that could not be read, ...). Shown in the review screen.
  final List<String> warnings;

  int get watchedEpisodeCount =>
      items.fold(0, (sum, item) => sum + item.watchedEpisodes.length);
  int get favoriteCount => items.where((item) => item.favorite).length;
}

/// How confidently an imported title was matched to an Anivio title.
///
/// Only [idMatch] and [titleYearMatch] are applied without asking. A
/// [fuzzySuggested] match is shown as a suggestion and needs the user to
/// confirm it (or pick a different title). [manual] is a title the user
/// picked by hand. [unmatched] was looked up and no work matched.
/// [lookupFailed] could not be looked up at all (rate limit / network,
/// after retries) — it must never be shown as "not found": a later
/// sync may well match it.
enum MatchConfidence {
  idMatch,
  titleYearMatch,
  fuzzySuggested,
  manual,
  unmatched,
  lookupFailed,
}

/// One imported title plus its match against Anivio's catalog.
class MatchedImportItem {
  const MatchedImportItem({
    required this.imported,
    required this.confidence,
    this.media,
    this.suggestedMedia,
    this.anivioStatus,
    this.conflict = false,
    this.conflictNote,
    this.confirmed = false,
  });

  final ImportedAnime imported;
  final MatchConfidence confidence;

  /// The Anivio title this import will be applied to. Null when unmatched.
  /// For a fuzzy suggestion this stays null until the user confirms.
  final Media? media;

  /// A fuzzy suggestion waiting for user confirmation. Null otherwise.
  final Media? suggestedMedia;

  /// The title's current Anivio list status, if any ('watching',
  /// 'completed', 'planned', 'onhold', 'dropped'). Null when not in the
  /// library yet.
  final String? anivioStatus;

  /// True when applying would fight Anivio's state (e.g. Anivio already
  /// says 'completed'). Conflicts keep Anivio's state and are skipped.
  final bool conflict;
  final String? conflictNote;

  /// Whether the user confirmed this item in the review screen.
  final bool confirmed;

  MatchedImportItem copyWith({
    MatchConfidence? confidence,
    Media? media,
    // Nullable-with-sentinel: passing null clears the suggestion.
    Object? suggestedMedia = _unset,
    String? anivioStatus,
    bool? conflict,
    String? conflictNote,
    bool? confirmed,
  }) => MatchedImportItem(
    imported: imported,
    confidence: confidence ?? this.confidence,
    media: media ?? this.media,
    suggestedMedia: suggestedMedia == _unset
        ? this.suggestedMedia
        : suggestedMedia as Media?,
    anivioStatus: anivioStatus ?? this.anivioStatus,
    conflict: conflict ?? this.conflict,
    conflictNote: conflictNote ?? this.conflictNote,
    confirmed: confirmed ?? this.confirmed,
  );

  static const _unset = Object();
}

/// Result of applying the confirmed import.
class ImportApplyResult {
  const ImportApplyResult({
    this.appliedTitles = 0,
    this.appliedEpisodes = 0,
    this.skippedTitles = 0,
    this.failedTitles = 0,
    this.favoriteTitles = const [],
    this.errors = const [],
  });

  final int appliedTitles;
  final int appliedEpisodes;
  final int skippedTitles;

  /// Skipped because their lookup failed (rate limit / network), not
  /// because no work exists. A subset of [skippedTitles]; the result
  /// copy tells the user to sync again for these.
  final int failedTitles;

  /// Titles imported as favorites (added to the library as 'planned' when
  /// they were not there yet; see ImportService for the rule).
  final List<String> favoriteTitles;
  final List<String> errors;
}

/// Error thrown by import clients. [message] is safe to show in the UI:
/// it never contains credentials, tokens, or raw response bodies.
class ImportException implements Exception {
  ImportException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => 'ImportException($message)';
}

/// The Arabic line for an import failure. Client messages are
/// already Arabic; a raw server message (English, codes) is mapped
/// to a plain Arabic reason instead of reaching the user verbatim.
String importErrorAr(Object e) {
  const generic = 'صار خطأ وما تمّتش العملية، تأكد من اتصالك وحاول مرة ثانية.';
  if (e is! ImportException) return generic;
  final m = e.message.trim();
  if (RegExp(r'[\u0600-\u06FF]').hasMatch(m)) return m;
  final lower = m.toLowerCase();
  if (lower.contains('password') ||
      lower.contains('credential') ||
      lower.contains('invalid login') ||
      lower.contains('unauthorized') ||
      lower.contains('401')) {
    return 'بيانات الدخول مش صحيحة — تأكد من البريد وكلمة السر وحاول مرة ثانية.';
  }
  if (lower.contains('email')) {
    return 'البريد الإلكتروني مش صحيح، تأكد منه وحاول مرة ثانية.';
  }
  if (lower.contains('timeout') ||
      lower.contains('network') ||
      lower.contains('socket') ||
      lower.contains('connection')) {
    return 'ما فيش اتصال كافي توا، تأكد من الإنترنت وحاول مرة ثانية.';
  }
  if (lower.contains('rate') ||
      lower.contains('429') ||
      lower.contains('too many')) {
    return 'محاولات هلبا في وقت قصير، استنى شوية وحاول مرة ثانية.';
  }
  return generic;
}
