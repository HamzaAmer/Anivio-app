import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'import_models.dart';
import 'sqlite_reader.dart';

/// Anime Cloud (legacy API) import client — in-app only.
///
/// Evidence: `LegacyAPI.swift` in the AnimeCloud iOS reference client
/// (`~/workspace/anime-re/animecloud-ios/`) and REPORT.md §4.
///
/// - Account: POST `https://animecloudapp.com/aanimeApp65/` with
///   `application/x-www-form-urlencoded` fields `command=userLogin`,
///   `email`, `password`. The response envelope's `result` rows carry
///   `userid`/`id` and `uniqid` (plus `status`/`message`).
/// - Whole-library backup: GET
///   `https://animecloudapp.com/usersBackup/{userID}-{uniqID}.sqlite`.
///   The SQLite file holds `Favor` (animeID, favType), `Seen` (epID,
///   animeID) and `lastSeenArray` (animeID) — see `LibraryStore.swift`
///   (mergeBackup) and REPORT.md §4. No resume positions exist in it.
///   The backup is the ONLY per-user data the legacy API has: its rows
///   carry ids only, so titles are resolved through the catalog
///   (`getAllAnime`, one call) the same way the iOS client's mergeBackup
///   joins the backup against its catalog.
/// - The catalog list commands (`getByContinue` / `getByFinished` /
///   `getFavorite`) are NOT per-user lists and must never be merged as
///   the user's history: verified live 2026-12-10, they return the same
///   global rows for any user id (or no user id at all) — `getByFinished`
///   returns the whole finished catalog (2,466 titles). Merging them
///   used to import thousands of titles the user never watched. When the
///   account never uploaded a backup, fetchHistory throws 'no-backup'
///   instead of returning wrong data.
///
/// The backup's `Seen.epID` is a Cloud episode id, not an episode number:
/// each anime's episode numbers are resolved through `getAnimeDetails`
/// (episode `name` is e.g. "الحلقة 500"). Titles whose episodes cannot be
/// resolved are kept with a warning, never guessed.
///
/// Passwords are never stored and never logged. Only `userID`/`uniqID`
/// (account identifiers, not secrets) are kept, in secure storage, by the
/// caller.

class AnimeCloudSession {
  const AnimeCloudSession({
    required this.userId,
    required this.uniqId,
    this.username,
    this.email,
  });
  final String userId;
  final String uniqId;
  final String? username;
  final String? email;
}

class AnimeCloudClient {
  AnimeCloudClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
    // The account gateway (animecloudapp.com) was observed hanging for
    // over 30 s on a login attempt before answering (2026-12-10); a
    // login is a one-off user action, so it gets a longer budget than
    // the 30 s used for the other calls.
    this.loginTimeout = const Duration(seconds: 60),
  }) : _http = client ?? http.Client();

  static const accountBase = 'https://animecloudapp.com/aanimeApp65/';
  static const catalogBase = 'https://khkhkhkh.com/animecp/animeapi65/';
  static const backupBase = 'https://animecloudapp.com/usersBackup/';

  final http.Client _http;
  final Duration timeout;
  final Duration loginTimeout;

  static const _headers = {'User-Agent': 'AnimeCloud/1.0 iOS'};

  Future<AnimeCloudSession> login(String email, String password) async {
    final body = await _postForm(accountBase, {
      'command': 'userLogin',
      'email': email,
      'password': password,
    }, timeoutOverride: loginTimeout);
    final rows = _resultRows(body);
    if (rows.isEmpty) {
      throw ImportException(
        'لم يرجع الخادم بيانات حساب. تحقق من البريد وكلمة السر.',
      );
    }
    final status = _string(rows.first['status']);
    if (status != null &&
        !const {'Done', 'true', '1', 'YES'}.contains(status)) {
      throw ImportException(
        _string(rows.first['message']) ?? 'لم يقبل الخادم تسجيل الدخول.',
      );
    }
    Map<String, dynamic>? row;
    for (final candidate in rows) {
      if (_string(candidate['userid']) != null ||
          _string(candidate['id']) != null) {
        row = candidate;
        break;
      }
    }
    if (row == null) throw ImportException('لم يرجع الخادم معرّف حساب.');
    final userId = _string(row['userid']) ?? _string(row['id']);
    final uniqId = _string(row['uniqid']);
    if (userId == null || userId.isEmpty || uniqId == null || uniqId.isEmpty) {
      throw ImportException('لم يرجع الخادم معرّف حساب كاملاً.');
    }
    return AnimeCloudSession(
      userId: userId,
      uniqId: uniqId,
      username: _string(row['username']),
      email: _string(row['email']) ?? email,
    );
  }

  /// Downloads the whole-library backup. Throws [ImportException] with
  /// code 'no-backup' when the account never uploaded one (HTTP 404).
  Future<Uint8List> downloadBackup(AnimeCloudSession session) async {
    final url = Uri.parse(
      '$backupBase${session.userId}-${session.uniqId}.sqlite',
    );
    http.Response res;
    try {
      res = await _http.get(url, headers: _headers).timeout(timeout);
    } catch (e) {
      throw ImportException('تعذّر تنزيل النسخة الاحتياطية. تحقق من الاتصال.');
    }
    if (res.statusCode == 404) {
      throw ImportException(
        'لا توجد نسخة احتياطية مرفوعة لهذا الحساب. ارفع نسخة من تطبيق انمي كلاود أولاً، أو استخدم القوائم.',
        code: 'no-backup',
      );
    }
    if (res.statusCode != 200) {
      throw ImportException('تعذّر تنزيل النسخة الاحتياطية، جرّب لاحقاً.');
    }
    if (res.bodyBytes.isEmpty) {
      throw ImportException('النسخة الاحتياطية التي نُزّلت فارغة.');
    }
    return res.bodyBytes;
  }

  /// Reads the backup into one history. The backup is the only per-user
  /// data the legacy API has: when the account never uploaded one,
  /// [downloadBackup] throws 'no-backup' and this throws with it — the
  /// caller shows "no backup uploaded" instead of a wrong or empty
  /// history. Backup rows carry ids only; titles are filled from the
  /// catalog ([_fillTitles]) so the titles can be matched at all.
  /// [onProgress] reports (done, total) while episode numbers resolve,
  /// so the sync screen shows real progress instead of an open-ended
  /// "fetching" label.
  Future<ImportedHistory> fetchHistory(
    AnimeCloudSession session, {
    void Function(int done, int total)? onProgress,
  }) async {
    final warnings = <String>[];
    final byAnime = <String, ImportedAnime>{};
    final seenIds = <String, Set<String>>{};

    final backup = await downloadBackup(session);
    try {
      _mergeBackup(backup, byAnime, warnings, seenIds);
    } on SqliteException {
      // A downloaded file that is not a readable backup: fail loudly
      // instead of returning an empty history with no explanation.
      throw ImportException(
        'تعذّرت قراءة النسخة الاحتياطية لحساب انمي كلاود. جرّب رفع نسخة جديدة من التطبيق.',
        code: 'backup-unreadable',
      );
    }

    // Titles for the backup's bare ids (one catalog call).
    await _fillTitles(byAnime, warnings);

    // Resolve Seen episode ids to episode numbers, one details call per
    // anime that has seen episodes. Bounded-parallel (4 at a time):
    // sequential calls at up to 30s each made a 14-title library look
    // hung for minutes with no progress shown.
    final withSeen = byAnime.values
        .where((a) => seenIds[a.sourceId] != null)
        .toList();
    var done = 0;
    onProgress?.call(0, withSeen.length);
    var next = 0;
    Future<void> worker() async {
      while (next < withSeen.length) {
        final anime = withSeen[next++];
        final epIds = seenIds[anime.sourceId]!;
        final numbers = await _resolveEpisodeNumbers(anime.sourceId, epIds);
        if (numbers == null || numbers.isEmpty) {
          byAnime[anime.sourceId] = anime.copyWith(note: 'episodes-unresolved');
          warnings.add('episodes-unresolved:${anime.sourceId}');
        } else {
          byAnime[anime.sourceId] = anime.copyWith(watchedEpisodes: numbers);
        }
        onProgress?.call(++done, withSeen.length);
      }
    }

    await Future.wait([
      for (var i = 0; i < 4 && i < withSeen.length; i++) worker(),
    ]);

    return ImportedHistory(
      provider: ImportProvider.animeCloud,
      items: byAnime.values.toList(),
      fetchedAt: DateTime.now(),
      warnings: warnings,
    );
  }

  /// Seen episode ids per anime, pending number resolution. Local to one
  /// fetchHistory call (created there, never shared between calls).
  void _mergeBackup(
    Uint8List backup,
    Map<String, ImportedAnime> byAnime,
    List<String> warnings,
    Map<String, Set<String>> seenIds,
  ) {
    final tables = SqliteReader.readTables(backup, const [
      'Favor',
      'Seen',
      'lastSeenArray',
    ]);
    var skipped = 0;

    final seen = tables['Seen'];
    if (seen != null) {
      skipped += seen.skippedRows;
      for (final row in seen.rows) {
        final epId = _string(row['epID']);
        final animeId = _string(row['animeID']);
        if (epId == null || epId.isEmpty || animeId == null || animeId.isEmpty) {
          continue;
        }
        seenIds.putIfAbsent(animeId, () => {}).add(epId);
        byAnime.putIfAbsent(
          animeId,
          () => ImportedAnime(sourceId: animeId, titleAr: '', titleEn: ''),
        );
      }
    }

    final favor = tables['Favor'];
    if (favor != null) {
      skipped += favor.skippedRows;
      for (final row in favor.rows) {
        final animeId = _string(row['animeID']);
        if (animeId == null || animeId.isEmpty) continue;
        final current = byAnime[animeId];
        byAnime[animeId] =
            (current ??
                    ImportedAnime(sourceId: animeId, titleAr: '', titleEn: ''))
                .copyWith(favorite: true);
      }
    }

    final recent = tables['lastSeenArray'];
    if (recent != null) {
      skipped += recent.skippedRows;
      for (final row in recent.rows) {
        final animeId = _string(row['animeID']);
        if (animeId == null || animeId.isEmpty) continue;
        byAnime.putIfAbsent(
          animeId,
          () => ImportedAnime(sourceId: animeId, titleAr: '', titleEn: ''),
        );
      }
    }

    if (skipped > 0) warnings.add('backup-rows-skipped:$skipped');
    if (byAnime.isEmpty && tables.isEmpty) warnings.add('backup-empty');
  }

  /// Fills titles (and years) for the backup's bare anime ids from the
  /// catalog (`getAllAnime`, one call). Backup rows carry ids only, so
  /// without this no Cloud title could ever be matched. On failure the
  /// titles stay empty and a warning is recorded: the items are still
  /// returned (episodes/favorites intact) for manual matching.
  Future<void> _fillTitles(
    Map<String, ImportedAnime> byAnime,
    List<String> warnings,
  ) async {
    if (byAnime.isEmpty) return;
    dynamic body;
    try {
      body = await _postForm(catalogBase, {
        'command': 'getAllAnime',
        'cmode': '0',
        'hiddenMode': '0',
      });
    } catch (_) {
      warnings.add('titles-unavailable');
      return;
    }
    final titles = <String, ({String title, int? year, int? malId})>{};
    for (final row in _resultRows(body)) {
      final id = _string(row['id'] ?? row['animeID']);
      final title = _string(row['name'] ?? row['animeName'] ?? row['title']);
      if (id == null || id.isEmpty || title == null || title.isEmpty) continue;
      titles[id] = (
        title: title,
        year: _asInt(row['year']),
        // The backup itself carries only Cloud ids (Favor/Seen/
        // lastSeenArray have no MAL column), but if a catalog row
        // ever carries a MAL id, matching can resolve it exactly
        // in batches instead of searching by title. Absent = null,
        // never guessed.
        malId: _asInt(row['mal_id'] ?? row['malId'] ?? row['anime_mal_id']),
      );
    }
    for (final entry in byAnime.entries) {
      final hit = titles[entry.key];
      if (hit == null) continue;
      final current = entry.value;
      byAnime[entry.key] = current.copyWith(
        titleAr: current.titleAr.isEmpty ? hit.title : current.titleAr,
        titleEn: current.titleEn.isEmpty ? hit.title : current.titleEn,
        year: current.year ?? hit.year,
        malId: current.malId ?? hit.malId,
      );
    }
  }

  /// Maps Cloud episode ids to episode numbers via getAnimeDetails.
  /// Returns null when the details call fails (caller keeps the title with
  /// a warning); returns the resolved numbers otherwise.
  Future<Set<int>?> _resolveEpisodeNumbers(
    String animeId,
    Set<String> epIds,
  ) async {
    dynamic body;
    try {
      body = await _postForm(
        catalogBase,
        {'command': 'getAnimeDetails', 'animeID': animeId},
        // One title's details must not hold the whole import for the
        // full 30s; unresolved titles are kept with a warning.
        timeoutOverride: const Duration(seconds: 15),
      );
    } catch (_) {
      return null;
    }
    final episodes = _episodesFromDetails(body);
    if (episodes.isEmpty) return null;
    final numbers = <int>{};
    for (final ep in episodes) {
      final id = _string(ep['id'] ?? ep['epID']);
      if (id == null || !epIds.contains(id)) continue;
      final number = _episodeNumber(ep);
      if (number != null) numbers.add(number);
    }
    return numbers;
  }

  List<Map<String, dynamic>> _episodesFromDetails(dynamic body) {
    final result = _resultValue(body);
    if (result is Map<String, dynamic>) {
      for (final key in ['episodes', 'episode', 'eps']) {
        final list = result[key];
        if (list is List) {
          return list.whereType<Map<String, dynamic>>().toList();
        }
      }
      // Some responses return the episode list itself under result.
      return const [];
    }
    if (result is List) {
      return result.whereType<Map<String, dynamic>>().toList();
    }
    return const [];
  }

  /// Episode number from a details row: an explicit number field first,
  /// then the first integer in the episode name ("الحلقة 500" -> 500).
  static int? _episodeNumber(Map<String, dynamic> ep) {
    final direct = _asInt(
      ep['episode_number'] ?? ep['episodeNumber'] ?? ep['number'],
    );
    if (direct != null && direct > 0) return direct;
    final name = _string(ep['name'] ?? ep['episode_name'] ?? ep['title']) ?? '';
    final match = RegExp(r'\d+').firstMatch(name);
    if (match == null) return null;
    final number = int.tryParse(match.group(0)!);
    return number != null && number > 0 ? number : null;
  }

  Future<dynamic> _postForm(
    String url,
    Map<String, String> fields, {
    Duration? timeoutOverride,
  }) async {
    http.Response res;
    try {
      res = await _http
          .post(
            Uri.parse(url),
            headers: {
              ..._headers,
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: fields,
          )
          .timeout(timeoutOverride ?? timeout);
    } catch (e) {
      throw ImportException('تعذّر الاتصال بخادم انمي كلاود. تحقق من الاتصال.');
    }
    if (res.statusCode != 200) {
      throw ImportException('رفض خادم انمي كلاود الطلب، جرّب لاحقاً.');
    }
    try {
      // JSON is UTF-8 by spec; res.body falls back to Latin-1 when the
      // server omits a charset, which garbles Arabic names.
      return jsonDecode(utf8.decode(res.bodyBytes));
    } catch (_) {
      throw ImportException('رجع خادم انمي كلاود رداً غير مفهوم.');
    }
  }

  /// The envelope's `result`: a list of rows, a single object, or absent.
  static dynamic _resultValue(dynamic body) {
    if (body is Map<String, dynamic>) return body['result'];
    return null;
  }

  static List<Map<String, dynamic>> _resultRows(dynamic body) {
    final result = _resultValue(body);
    if (result is List) {
      return result.whereType<Map<String, dynamic>>().toList();
    }
    if (result is Map<String, dynamic>) return [result];
    return const [];
  }

  static String? _string(dynamic value) {
    if (value == null) return null;
    if (value is String) return value;
    if (value is num) return value.toString();
    return null;
  }

  static int? _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }
}
