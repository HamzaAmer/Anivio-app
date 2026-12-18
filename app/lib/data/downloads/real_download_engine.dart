// The real download engine: episode files and chapter page images,
// fetched over HTTP into the app's documents directory.
//
// Layout on disk:
//   <documents>/downloads/registry.json   items + settings (persisted)
//   <documents>/downloads/ep_<id>.<ext>   one episode file
//   <documents>/downloads/ch_<id>/        one chapter's page images
//
// Pause keeps the partial file; resume sends a Range request and appends
// when the host answers 206, or restarts the file when the host ignores
// the range (200). Cancel deletes the partial. A download interrupted by
// an app restart comes back queued with its partial file, so resume
// continues where it stopped. Two downloads run at a time.
//
// HLS episodes download too: the playlist's segments (AES-128
// decrypted when keyed, init segment first for fMP4) are concatenated
// into one .ts/.mp4 file media_kit plays from disk. An HLS-only
// episode is never reported "unavailable". Segment-level resume is
// not tracked, so resuming an HLS download restarts it — progress
// says so honestly instead of pretending to continue.
//
// No state is infinite: playlist/segment/page requests time out, a
// file stream that stops delivering bytes times out, a host that
// answers an HTML page instead of the file fails with that reason,
// and a failed/paused item frees its slot for the queue.
//
// Wi-Fi-only transfers wait for a Wi-Fi route and pause when it disappears.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart' as crypto;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../device_storage.dart';
import '../account_scope.dart';
import '../typed_models.dart';
import 'download_engine.dart';

class _Job {
  _Job(this.item, {this.url, this.headers = const {}, this.pages = const []});
  final DownloadItem item;
  final String? url;
  final Map<String, String> headers;
  final List<ChapterPage> pages;
  StreamSubscription<List<int>>? sub;
  IOSink? sink;
  bool cancelled = false;
  http.Client? client;
  Future<void>? task;

  /// Bumped by pause/cancel and by every new run. A superseded run
  /// (pause then immediate resume) sees a stale generation and stops
  /// instead of writing alongside its replacement or marking a
  /// partial file completed.
  int generation = 0;

  /// Completed by pause/cancel so [_downloadFile] returns instead of
  /// waiting on a cancelled subscription that will never call onDone.
  Completer<void>? interrupt;
}

class RealDownloadEngine extends ChangeNotifier implements DownloadEngine {
  RealDownloadEngine({
    this._rootOverride,
    this._accountNamespace,
    Future<bool> Function()? wifiAvailable,
    Stream<bool>? wifiChanges,
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 30),
    this.stallTimeout = const Duration(seconds: 45),
  }) : _wifiAvailable = wifiAvailable ?? _deviceWifi,
       _wifiChanges = wifiChanges ?? Connectivity().onConnectivityChanged.map(_isWifi),
       _ownsClient = client == null,
       _client = client ?? http.Client();

  /// Bound on one request reaching its first byte (playlist, segment,
  /// page, file). Injectable so tests can prove nothing hangs.
  final Duration requestTimeout;

  /// Bound on a file stream delivering no bytes at all.
  final Duration stallTimeout;

  static const int maxActive = 2;
  static const _mb = 1024 * 1024;

  final Future<bool> Function() _wifiAvailable;
  final Stream<bool> _wifiChanges;
  final bool _ownsClient;
  StreamSubscription<bool>? _networkSubscription;
  bool _wifiAllowed = false;
  final Set<int> _networkPaused = {};

  static bool _isWifi(List<ConnectivityResult> results) =>
      results.contains(ConnectivityResult.wifi) &&
      !results.contains(ConnectivityResult.mobile);
  static Future<bool> _deviceWifi() async =>
      _isWifi(await Connectivity().checkConnectivity());

  void _networkChanged(bool wifi) {
    if (_disposed) return;
    _wifiAllowed = wifi;
    if (_settings.wifiOnly && !wifi) {
      for (final item in _active.toList()) {
        if (!item.paused) {
          pause(item.id);
          _networkPaused.add(item.id);
        }
      }
    }
    if (!_settings.wifiOnly || wifi) {
      final pending = _networkPaused.toList();
      _networkPaused.clear();
      for (final id in pending) { resume(id); }
    }
    _fillSlots();
    _changed();
  }

  Future<void> _checkNetwork() async {
    try {
      _networkChanged(await _wifiAvailable());
    } catch (_) {
      _networkChanged(false);
    }
  }

  final String? _accountNamespace;
  final Directory? _rootOverride;
  final http.Client _client;

  final List<DownloadItem> _active = [];
  final List<DownloadItem> _queued = [];
  final List<DownloadItem> _completed = [];
  final Map<int, _Job> _jobs = {};

  final StreamController<DownloadEvent> _events =
      StreamController<DownloadEvent>.broadcast();

  DownloadSettings _settings = const DownloadSettings();
  Directory? _root;
  int _seq = 0;
  bool _started = false;
  Future<void>? _loading;
  bool _disposed = false;
  double? _freeGB;
  double _otherMB = 0;
  DateTime _lastNotify = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  List<DownloadItem> get active => List.unmodifiable(_active);
  @override
  List<DownloadItem> get queued => List.unmodifiable(_queued);
  @override
  List<DownloadItem> get completed => List.unmodifiable(_completed);
  @override
  DownloadSettings get settings => _settings;
  @override
  Stream<DownloadEvent> get events => _events.stream;

  @override
  StorageUsage get storage {
    var anime = 0.0;
    var manga = 0.0;
    for (final item in [..._completed, ..._active, ..._queued]) {
      if (item.kind == DownloadKind.episode) {
        anime += item.downloadedMB;
      } else {
        manga += item.downloadedMB;
      }
    }
    return StorageUsage(
      anime: anime,
      manga: manga,
      other: _otherMB,
      freeGB: _freeGB,
    );
  }

  Future<Directory> _dir() async {
    if (_root != null) return _root!;
    final base = _rootOverride ?? await getApplicationDocumentsDirectory();
    final suffix = _accountNamespace == null ? '' : '/${Uri.encodeComponent(_accountNamespace)}';
    final dir = Directory('${base.path}/downloads$suffix');
    await dir.create(recursive: true);
    return _root = dir;
  }

  // ------------------------------------------------------------- lifecycle

  @override
  void start() {
    if (_started || _disposed) return;
    _started = true;
    _networkSubscription = _wifiChanges.listen(_networkChanged, onError: (_) => _networkChanged(false));
    unawaited(_checkNetwork());
    _loading = _load();
    unawaited(_loading);
  }

  Future<void> _load() async {
    try {
      final dir = await _dir();
      if (_disposed) return;
      final file = File('${dir.path}/registry.json');
      if (await file.exists()) {
        final contents = await file.readAsString();
        if (_disposed) return;
        final j = jsonDecode(contents) as Map<String, dynamic>;
        _seq = (j['seq'] as num?)?.toInt() ?? 0;
        final s = j['settings'] as Map<String, dynamic>? ?? const {};
        _settings = DownloadSettings(
          wifiOnly: s['wifiOnly'] != false,
          quality: '${s['quality'] ?? '720p'}',
          autoDelete: s['autoDelete'] == true,
          autoNewEpisodes: s['autoNewEpisodes'] == true,
          notifyOnComplete: s['notifyOnComplete'] != false,
        );
        for (final raw in (j['items'] as List? ?? const [])) {
          final m = raw as Map<String, dynamic>;
          final item =
              DownloadItem(
                  id: (m['id'] as num).toInt(),
                  title: '${m['title']}',
                  poster: '${m['poster'] ?? ''}',
                  kind: m['kind'] == 'chapter'
                      ? DownloadKind.chapter
                      : DownloadKind.episode,
                  no: (m['unit'] as num).toInt(),
                  unit: m['unit'] as num,
                  quality: m['quality'] as String?,
                  sizeMB: (m['sizeMB'] as num?)?.toDouble() ?? 0,
                  downloadedMB: (m['downloadedMB'] as num?)?.toDouble() ?? 0,
                  mediaId: (m['mediaId'] as num?)?.toInt(),
                  filePath: m['filePath'] as String?,
                )
                ..pagesDone = (m['pagesDone'] as num?)?.toInt() ?? 0
                ..pagesTotal = (m['pagesTotal'] as num?)?.toInt() ?? 0;
          final pages = [
            for (final p in (m['pages'] as List? ?? const []))
              ChapterPage(
                index: ((p as Map)['index'] as num).toInt(),
                url: '${p['url']}',
                headers: Map<String, String>.from(
                  (p['headers'] as Map?) ?? const {},
                ),
              ),
          ];
          _jobs[item.id] = _Job(
            item,
            url: m['url'] as String?,
            headers: Map<String, String>.from(
              (m['headers'] as Map?) ?? const {},
            ),
            pages: pages,
          );
          if (m['state'] == 'completed') {
            // A completed item whose file vanished is not completed.
            final path = item.filePath;
            if (path != null &&
                (await File(path).exists() || await Directory(path).exists())) {
              _completed.add(item);
            } else {
              _jobs.remove(item.id);
            }
          } else {
            // Interrupted mid-download: back to the queue with its
            // partial file; resume continues with a Range request.
            item.paused = false;
            _queued.add(item);
          }
        }
      }
    } catch (_) {
      // A corrupt registry must not brick downloads: start empty. The
      // files stay on disk and the storage screen still measures them.
    }
    await _measureOther();
    if (_disposed) return;
    _fillSlots();
    notifyListeners();
  }

  Future<void> _measureOther() async {
    try {
      final device = await DeviceStorageReader.read();
      if (device != null) _freeGB = device.freeBytes / (_mb * 1024);
      final dir = await _dir();
      final docs = dir.parent;
      var total = 0;
      var downloads = 0;
      await for (final e in docs.list(recursive: true, followLinks: false)) {
        if (e is File) {
          try {
            final len = await e.length();
            total += len;
            if (e.path.startsWith(dir.path)) downloads += len;
          } on FileSystemException {
            // Removed while walking: contributes nothing.
          }
        }
      }
      final other = (total - downloads) / _mb;
      _otherMB = other < 0 ? 0 : other;
    } catch (_) {}
  }

  Future<void> _registryWrites = Future<void>.value();

  Future<void> _save() {
    final pending = _registryWrites.then((_) => _writeRegistry());
    _registryWrites = pending.catchError((Object _) {});
    return pending;
  }

  Future<void> _writeRegistry() async {
    try {
      final dir = await _dir();
      Map<String, dynamic> encode(DownloadItem item, String state) {
        final job = _jobs[item.id];
        return {
          'id': item.id,
          'title': item.title,
          'poster': item.poster,
          'kind': item.kind.name,
          'unit': item.unit,
          'quality': item.quality,
          'sizeMB': item.sizeMB,
          'downloadedMB': item.downloadedMB,
          'mediaId': item.mediaId,
          'filePath': item.filePath,
          'pagesDone': item.pagesDone,
          'pagesTotal': item.pagesTotal,
          'state': state,
          'url': job?.url,
          'headers': job?.headers ?? const {},
          'pages': [
            for (final p in job?.pages ?? const <ChapterPage>[])
              {'index': p.index, 'url': p.url, 'headers': p.headers},
          ],
        };
      }

      final j = {
        'seq': _seq,
        'settings': {
          'wifiOnly': _settings.wifiOnly,
          'quality': _settings.quality,
          'autoDelete': _settings.autoDelete,
          'autoNewEpisodes': _settings.autoNewEpisodes,
          'notifyOnComplete': _settings.notifyOnComplete,
        },
        'items': [
          for (final i in _active) encode(i, 'active'),
          for (final i in _queued) encode(i, 'queued'),
          for (final i in _completed) encode(i, 'completed'),
        ],
      };
      final temporary = File('${dir.path}/registry.json.tmp');
      await temporary.writeAsString(jsonEncode(j), flush: true);
      await temporary.rename('${dir.path}/registry.json');
    } catch (_) {}
  }

  void _changed({bool save = false}) {
    if (_disposed) return;
    notifyListeners();
    if (save) unawaited(_save());
  }

  /// Progress notifications are throttled: a fast download would
  /// otherwise rebuild the screen per chunk.
  void _progressChanged() {
    final now = DateTime.now();
    if (now.difference(_lastNotify) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastNotify = now;
    _changed();
  }

  // --------------------------------------------------------------- enqueue

  DownloadItem? _existing(DownloadKind kind, String title, num unit) {
    for (final item in [..._active, ..._queued, ..._completed]) {
      if (item.kind == kind && item.title == title && item.unit == unit) {
        return item;
      }
    }
    return null;
  }

  @override
  DownloadItem? completedFor(DownloadKind kind, String title, num unit) {
    for (final item in _completed) {
      if (item.kind == kind && item.title == title && item.unit == unit) {
        return item;
      }
    }
    return null;
  }

  @override
  Future<DownloadItem?> enqueueEpisode({
    int? mediaId,
    required String title,
    required String poster,
    required int episode,
    required String url,
    Map<String, String> headers = const {},
    String? quality,
  }) async {
    start();
    await _loading;
    if (_disposed) throw StateError('download account changed');
    if (url.trim().isEmpty) {
      throw const DownloadFailureException('لا يوجد رابط لتنزيل هذه الحلقة');
    }
    final existing = _existing(DownloadKind.episode, title, episode);
    if (existing != null) return existing;
    final dir = await _dir();
    // An HLS playlist becomes one concatenated .ts file on disk
    // (renamed .mp4 after download when it carried an fMP4 init).
    final ext = isHlsUrl(url) ? '.ts' : _extensionOf(url, fallback: '.mp4');
    final item = DownloadItem(
      id: ++_seq,
      title: title,
      poster: poster,
      kind: DownloadKind.episode,
      no: episode,
      unit: episode,
      quality: quality,
      sizeMB: 0,
      mediaId: mediaId,
      filePath: '${dir.path}/ep_$_seq$ext',
    );
    _jobs[item.id] = _Job(item, url: url, headers: headers);
    _queued.add(item);
    _fillSlots();
    _changed(save: true);
    return item;
  }

  @override
  Future<DownloadItem?> enqueueChapter({
    int? mediaId,
    required String title,
    required String poster,
    required num chapter,
    required List<ChapterPage> pages,
  }) async {
    start();
    await _loading;
    if (_disposed) throw StateError('download account changed');
    final existing = _existing(DownloadKind.chapter, title, chapter);
    if (existing != null) return existing;
    final dir = await _dir();
    final item = DownloadItem(
      id: ++_seq,
      title: title,
      poster: poster,
      kind: DownloadKind.chapter,
      no: chapter.toInt(),
      unit: chapter,
      sizeMB: 0,
      mediaId: mediaId,
      filePath: '${dir.path}/ch_$_seq',
    )..pagesTotal = pages.length;
    _jobs[item.id] = _Job(item, pages: pages);
    _queued.add(item);
    _fillSlots();
    _changed(save: true);
    return item;
  }

  static String _extensionOf(String url, {required String fallback}) {
    final path = Uri.tryParse(url)?.path ?? url;
    final dot = path.lastIndexOf('.');
    if (dot < 0) return fallback;
    final ext = path.substring(dot).toLowerCase();
    return RegExp(r'^\.[a-z0-9]{2,5}$').hasMatch(ext) ? ext : fallback;
  }

  // -------------------------------------------------------------- commands

  /// Items actually transferring. A failed or paused item stays in
  /// [active] so its card (with retry) remains visible, but it must
  /// not hold a slot hostage: the queue behind it would otherwise
  /// sit in "preparing" forever.
  int get _running =>
      _active.where((i) => !i.paused && !i.failed).length;

  void _fillSlots() {
    if (_disposed || (_settings.wifiOnly && !_wifiAllowed)) return;
    while (_running < maxActive && _queued.isNotEmpty) {
      final item = _queued.removeAt(0);
      item.paused = false;
      item.failed = false;
      item.error = null;
      _active.add(item);
      final job = _jobs[item.id];
      if (job != null) unawaited(_run(job));
    }
  }

  @override
  void pause(int id) {
    _networkPaused.remove(id);
    final job = _jobs[id];
    if (job == null || !_active.contains(job.item)) return;
    job.item.paused = true;
    if (_ownsClient) job.client?.close();
    job.client = null;
    job.generation++;
    job.item.speed = 0;
    if (job.interrupt != null && !job.interrupt!.isCompleted) {
      job.interrupt!.complete();
    }
    unawaited(job.sub?.cancel());
    job.sub = null;
    // The running transfer flushes and closes its sink before a queued resume.
    _fillSlots();
    _changed(save: true);
  }

  @override
  void resume(int id) {
    final job = _jobs[id];
    if (job == null) return;
    final item = job.item;
    item.failed = false;
    item.error = null;
    if (_active.contains(item)) {
      if (!item.paused && job.sub != null) return;
      final othersRunning = _active
          .where((i) => i != item && !i.paused && !i.failed)
          .length;
      if (othersRunning >= maxActive) {
        // Every slot is busy: wait at the front of the queue instead
        // of overrunning the limit or pretending to transfer.
        _active.remove(item);
        item.paused = false;
        _queued.insert(0, item);
        _fillSlots();
      } else {
        item.paused = false;
        unawaited(_run(job));
      }
    } else if (_queued.contains(item)) {
      _queued.remove(item);
      _queued.insert(0, item);
      _fillSlots();
    }
    _changed(save: true);
  }

  @override
  void cancel(int id) {
    final job = _jobs[id];
    if (job == null) return;
    job.cancelled = true;
    job.generation++;
    if (job.interrupt != null && !job.interrupt!.isCompleted) {
      job.interrupt!.complete();
    }
    unawaited(job.sub?.cancel());
    unawaited(job.sink?.close());
    _active.remove(job.item);
    _queued.remove(job.item);
    _jobs.remove(id);
    unawaited(_deleteFiles(job.item));
    _fillSlots();
    _changed(save: true);
    _events.add(DownloadCancelled(job.item));
  }

  @override
  void removeFromQueue(int id) {
    final job = _jobs[id];
    if (job == null) return;
    if (_queued.remove(job.item)) {
      _jobs.remove(id);
      unawaited(_deleteFiles(job.item));
      _changed(save: true);
    }
  }

  @override
  void promote(int id) {
    final index = _queued.indexWhere((x) => x.id == id);
    if (index < 0) return;
    final item = _queued.removeAt(index);
    _queued.insert(0, item);
    _fillSlots();
    _changed(save: true);
  }

  @override
  void deleteCompleted(int id) {
    final job = _jobs[id];
    if (job == null) return;
    if (_completed.remove(job.item)) {
      _jobs.remove(id);
      unawaited(_deleteFiles(job.item));
      _changed(save: true);
    }
  }

  @override
  void deleteAllCompleted() {
    for (final item in _completed) {
      _jobs.remove(item.id);
      unawaited(_deleteFiles(item));
    }
    _completed.clear();
    _changed(save: true);
  }

  @override
  bool deleteCompletedFor(DownloadKind kind, String title, num unit) {
    final item = completedFor(kind, title, unit);
    if (item == null) return false;
    deleteCompleted(item.id);
    return true;
  }

  Future<void> _deleteFiles(DownloadItem item) async {
    final path = item.filePath;
    if (path == null) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
    try {
      final dir = Directory(path);
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  // -------------------------------------------------------------- settings

  @override
  void setWifiOnly(bool value) {
    _settings = _settings.copyWith(wifiOnly: value);
    _networkChanged(_wifiAllowed);
    if (value) unawaited(_checkNetwork());
    _changed(save: true);
  }

  @override
  void setQuality(String value) {
    _settings = _settings.copyWith(quality: value);
    _changed(save: true);
  }

  @override
  void setAutoDelete(bool value) {
    _settings = _settings.copyWith(autoDelete: value);
    _changed(save: true);
  }

  @override
  void setAutoNewEpisodes(bool value) {
    _settings = _settings.copyWith(autoNewEpisodes: value);
    _changed(save: true);
  }

  @override
  void setNotifyOnComplete(bool value) {
    _settings = _settings.copyWith(notifyOnComplete: value);
    _changed(save: true);
  }

  // ------------------------------------------------------------------ run

  Future<void> _run(_Job job) {
    final previous = job.task ?? Future<void>.value();
    final task = previous.catchError((Object _) {}).then((_) => _transfer(job));
    job.task = task;
    return task;
  }

  Future<void> _transfer(_Job job) async {
    if (job.cancelled || job.item.paused || _disposed) return;
    final item = job.item;
    final generation = ++job.generation;
    bool stale() => generation != job.generation;
    final transfer = _ownsClient ? http.Client() : _client;
    job.client = transfer;
    try {
      if (_settings.wifiOnly && !await _wifiAvailable()) {
        throw const DownloadFailureException('التنزيل ينتظر اتصال Wi-Fi');
      }
      if (stale() || job.cancelled || item.paused || _disposed) return;
      if (item.kind == DownloadKind.episode) {
        await _downloadFile(job, generation);
      } else {
        await _downloadChapter(job, generation);
      }
      if (stale() || job.cancelled || item.paused || _disposed) return;
      _active.remove(item);
      item.finishing = false;
      item.speed = 0;
      item.downloadedMB = item.sizeMB;
      _completed.insert(0, item);
      _fillSlots();
      _changed();
      await _save();
      if (!_disposed) _events.add(DownloadCompleted(item));
    } catch (e) {
      if (stale() || job.cancelled || item.paused || _disposed) return;
      item.failed = true;
      item.error = _reasonFor(e);
      item.speed = 0;
      // The failed card stays for retry; its slot does not.
      _fillSlots();
      _changed(save: true);
      _events.add(DownloadFailed(item, item.error!));
    } finally {
      if (_ownsClient) transfer.close();
      if (identical(job.client, transfer)) job.client = null;
    }
  }

  /// The honest Arabic line for a failure, per cause — never a
  /// provider name, never a bare "unavailable".
  static String _reasonFor(Object e) {
    if (e is DownloadFailureException) return e.reason;
    if (e is TimeoutException) {
      return 'انقطع الاتصال أثناء التنزيل — حاول مجددًا';
    }
    final text = '$e';
    final httpCode = RegExp(r'HTTP (\d{3})').firstMatch(text)?.group(1);
    if (httpCode != null) {
      return 'تعذّر التنزيل توا — حاول مجددًا أو جرّب جودة أخرى';
    }
    return 'تعذّر إكمال التنزيل — تحقق من الاتصال وحاول مجددًا';
  }

  static const _browserUa =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';

  /// Headers for one request: the source's own, forwarded as-is on
  /// every request (playlist, key and segments included — session
  /// cookies are load-bearing), plus a browser User-Agent for
  /// MediaFire hosts that carry none, mirroring playback. Without
  /// it MediaFire answers downloads with an HTML page.
  static Map<String, String> _headersFor(
    String url,
    Map<String, String> headers,
  ) {
    final out = Map<String, String>.from(headers);
    final host = Uri.tryParse(url)?.host ?? '';
    if (host.contains('mediafire.com') &&
        !out.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      out['User-Agent'] = _browserUa;
    }
    return out;
  }

  static bool _isHtml(http.BaseResponse response) =>
      (response.headers['content-type'] ?? '').contains('text/html');

  static bool _isPlaylist(http.BaseResponse response) {
    final type = response.headers['content-type'] ?? '';
    return type.contains('mpegurl') || type.contains('x-mpegurl');
  }

  /// Streams one file to disk, resuming from the partial file when
  /// the host honours Range (HLS URLs go to [_downloadHls]). Throws
  /// on a non-2xx answer; returns quietly when paused/cancelled/
  /// superseded mid-stream (the caller checks the flags).
  Future<void> _downloadFile(_Job job, int generation) async {
    final item = job.item;
    final url = job.url;
    final path = item.filePath;
    if (url == null || path == null) throw StateError('no url');
    if (isHlsUrl(url)) {
      await _downloadHls(job, generation);
      return;
    }
    final file = File(path);
    await file.parent.create(recursive: true);
    var existing = await file.exists() ? await file.length() : 0;

    final request = http.Request('GET', Uri.parse(url))
      ..headers.addAll(_headersFor(url, job.headers));
    if (existing > 0) request.headers['Range'] = 'bytes=$existing-';
    final response = await (job.client ?? _client).send(request).timeout(requestTimeout);
    if (_isPlaylist(response)) {
      // An HLS playlist behind a URL that does not end in .m3u8:
      // read it and download its segments instead of saving the
      // playlist text as if it were the episode.
      final body = await response.stream
          .transform(utf8.decoder)
          .join()
          .timeout(requestTimeout);
      await _downloadHls(job, generation, playlistBody: body, playlistUrl: url);
      return;
    }
    if (_isHtml(response)) {
      // Cookie/challenge page instead of the file (the MediaFire
      // failure mode): fail honestly instead of "completing" an
      // HTML page that will never play.
      unawaited(response.stream.drain<void>().catchError((Object _) async {}));
      throw const DownloadFailureException(
        'المصدر ردّ بصفحة بدل ملف الحلقة — حاول مجددًا',
      );
    }
    if (response.statusCode == 416 && existing > 0) {
      // Range past the end: the partial file is already the whole file.
      item.sizeMB = existing / _mb;
      item.downloadedMB = item.sizeMB;
      return;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('HTTP ${response.statusCode}');
    }
    final append = existing > 0 && response.statusCode == 206;
    if (!append) existing = 0;
    final total = response.contentLength == null
        ? null
        : existing + response.contentLength!;
    if (total != null) item.sizeMB = total / _mb;
    item.downloadedMB = existing / _mb;

    final sink = file.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );
    job.sink = sink;
    var received = existing;
    var lastBytes = received;
    var lastAt = DateTime.now();
    final done = Completer<void>();
    job.interrupt = done;
    Timer? stall;
    void armStall() {
      stall?.cancel();
      stall = Timer(stallTimeout, () {
        if (!done.isCompleted) {
          done.completeError(
            TimeoutException('download stalled', stallTimeout),
          );
        }
      });
    }

    armStall();
    job.sub = response.stream.listen(
      (chunk) {
        armStall();
        sink.add(chunk);
        received += chunk.length;
        item.downloadedMB = received / _mb;
        if (item.sizeMB < item.downloadedMB) item.sizeMB = item.downloadedMB;
        final now = DateTime.now();
        final dt = now.difference(lastAt).inMilliseconds / 1000;
        if (dt >= 0.5) {
          final instant = (received - lastBytes) / _mb / dt;
          item.speed = item.speed == 0
              ? instant
              : item.speed * 0.6 + instant * 0.4;
          item.baseSpeed = item.speed;
          lastBytes = received;
          lastAt = now;
        }
        _progressChanged();
      },
      onError: (Object e) {
        if (!done.isCompleted) done.completeError(e);
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    try {
      await done.future;
    } finally {
      stall?.cancel();
      // A stalled/errored stream must release its connection.
      unawaited(job.sub?.cancel() ?? Future<void>.value());
      job.sub = null;
      if (job.interrupt == done) job.interrupt = null;
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {
        // Pause/cancel already closed it.
      }
      if (job.sink == sink) job.sink = null;
    }
    if (item.paused || job.cancelled || generation != job.generation) return;
    final length = await file.length();
    if (length == 0) {
      throw const DownloadFailureException(
        'وصل ملف فارغ من المصدر — حاول مجددًا',
      );
    }
    if (total != null && length < total) {
      // The stream ended early without an error: not a completed
      // episode. Failing here keeps the partial for a Range resume.
      throw const DownloadFailureException(
        'انقطع التنزيل قبل اكتماله — حاول مجددًا للاستئناف',
      );
    }
    item.sizeMB = length / _mb;
    item.downloadedMB = item.sizeMB;
  }

  /// HLS: fetch the playlist (following a master to its best
  /// variant), then every segment in order, concatenated into the
  /// item's file. Headers ride on playlist, key and segment
  /// requests alike. Progress is by bytes with the total estimated
  /// from segments done; the final size is exact.
  Future<void> _downloadHls(
    _Job job,
    int generation, {
    String? playlistBody,
    String? playlistUrl,
  }) async {
    final item = job.item;
    var url = playlistUrl ?? job.url!;
    var body = playlistBody;
    HlsPlaylist? playlist;
    for (var hop = 0; hop < 3; hop++) {
      body ??= await _fetchText(job, url);
      playlist = parseHlsPlaylist(body, Uri.parse(url));
      body = null;
      if (!playlist.isMaster) break;
      url = playlist.variantUri.toString();
      playlist = null;
    }
    if (playlist == null || playlist.isMaster) {
      throw const DownloadFailureException(
        'قائمة تشغيل الحلقة غير صالحة — جرّب جودة أخرى',
      );
    }
    if (playlist.unsupportedEncryption) {
      throw const DownloadFailureException(
        'هذا المصدر محمي ولا يمكن تنزيله — جرّب جودة أخرى',
      );
    }
    if (playlist.segments.isEmpty) {
      throw const DownloadFailureException(
        'لا مقاطع في قائمة تشغيل الحلقة — جرّب جودة أخرى',
      );
    }
    final path = item.filePath!;
    final file = File(path);
    await file.parent.create(recursive: true);
    // Restart from zero: segment-level resume is not tracked, and a
    // partial concatenation cannot be appended to safely.
    final sink = file.openWrite(mode: FileMode.write);
    job.sink = sink;
    final keys = <String, List<int>>{};
    var bytes = 0;
    final startedAt = DateTime.now();
    final totalSegments = playlist.segments.length;
    try {
      if (playlist.initUri != null) {
        final init = await _fetchBytes(
          job,
          playlist.initUri.toString(),
          rangeLength: playlist.initRangeLength,
          rangeOffset: playlist.initRangeOffset,
        );
        sink.add(init);
        bytes += init.length;
      }
      for (var i = 0; i < totalSegments; i++) {
        if (item.paused || job.cancelled || generation != job.generation) return;
        final segment = playlist.segments[i];
        var data = await _fetchBytes(
          job,
          segment.uri.toString(),
          rangeLength: segment.byteRangeLength,
          rangeOffset: segment.byteRangeOffset,
        );
        if (item.paused || job.cancelled || generation != job.generation) return;
        if (segment.keyUri != null) {
          final key = keys[segment.keyUri.toString()] ??=
              await _fetchBytes(job, segment.keyUri.toString());
          if (key.length != 16) {
            throw const DownloadFailureException(
              'مفتاح فك تشفير الحلقة غير صالح — جرّب جودة أخرى',
            );
          }
          data = await _decryptSegment(data, key, segment);
        }
        sink.add(data);
        bytes += data.length;
        item.downloadedMB = bytes / _mb;
        // Estimated total from segments done; exact at the end.
        final estimate = bytes * totalSegments / (i + 1) / _mb;
        item.sizeMB = estimate < item.downloadedMB
            ? item.downloadedMB
            : estimate;
        final elapsed =
            DateTime.now().difference(startedAt).inMilliseconds / 1000;
        if (elapsed > 0.5) {
          item.speed = bytes / _mb / elapsed;
          item.baseSpeed = item.speed;
        }
        _progressChanged();
      }
    } finally {
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {
        // Pause/cancel already closed it.
      }
      if (job.sink == sink) job.sink = null;
    }
    if (item.paused || job.cancelled || generation != job.generation) return;
    if (bytes == 0) {
      throw const DownloadFailureException(
        'وصل ملف فارغ من المصدر — حاول مجددًا',
      );
    }
    item.downloadedMB = bytes / _mb;
    item.sizeMB = item.downloadedMB;
    if (playlist.initUri != null && path.endsWith('.ts')) {
      // fMP4 content: name it for what it is.
      final mp4Path = '${path.substring(0, path.length - 3)}.mp4';
      try {
        final target = File(mp4Path);
        if (await target.exists()) await target.delete();
        await file.rename(mp4Path);
        item.filePath = mp4Path;
      } catch (_) {
        // The .ts name still plays; renaming is cosmetic.
      }
    }
  }

  Future<String> _fetchText(_Job job, String url) async {
    final response = await (job.client ?? _client)
        .get(Uri.parse(url), headers: _headersFor(url, job.headers))
        .timeout(requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('HTTP ${response.statusCode}');
    }
    if (_isHtml(response)) {
      throw const DownloadFailureException(
        'المصدر ردّ بصفحة بدل قائمة تشغيل الحلقة — حاول مجددًا',
      );
    }
    return response.body;
  }

  Future<List<int>> _fetchBytes(
    _Job job,
    String url, {
    int? rangeLength,
    int? rangeOffset,
  }) async {
    final headers = _headersFor(url, job.headers);
    if (rangeLength != null) {
      final start = rangeOffset ?? 0;
      headers['Range'] = 'bytes=$start-${start + rangeLength - 1}';
    }
    // A segment can be several MB on a slow line: bound it by three
    // request timeouts, but bound it — never an endless wait.
    final response = await (job.client ?? _client)
        .get(Uri.parse(url), headers: headers)
        .timeout(requestTimeout * 3);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError('HTTP ${response.statusCode}');
    }
    if (_isHtml(response)) {
      throw const DownloadFailureException(
        'المصدر ردّ بصفحة بدل مقطع من الحلقة — حاول مجددًا',
      );
    }
    return response.bodyBytes;
  }

  Future<List<int>> _decryptSegment(
    List<int> data,
    List<int> key,
    HlsSegment segment,
  ) async {
    final iv = segment.keyIv ?? _sequenceIv(segment.sequence);
    try {
      return await crypto.AesCbc.with128bits(
        macAlgorithm: crypto.MacAlgorithm.empty,
      ).decrypt(
        crypto.SecretBox(data, nonce: iv, mac: crypto.Mac.empty),
        secretKey: crypto.SecretKey(key),
      );
    } catch (_) {
      throw const DownloadFailureException(
        'تعذّر فك تشفير مقطع من الحلقة — جرّب جودة أخرى',
      );
    }
  }

  static List<int> _sequenceIv(int sequence) {
    final iv = List<int>.filled(16, 0);
    var value = sequence;
    for (var i = 15; i >= 0 && value > 0; i--) {
      iv[i] = value & 0xff;
      value >>= 8;
    }
    return iv;
  }

  Future<void> _downloadChapter(_Job job, int generation) async {
    final item = job.item;
    final dirPath = item.filePath;
    if (dirPath == null) throw StateError('no dir');
    final dir = Directory(dirPath);
    await dir.create(recursive: true);
    var bytes = 0;
    for (var i = 0; i < job.pages.length; i++) {
      if (item.paused || job.cancelled || generation != job.generation) return;
      final page = job.pages[i];
      final ext = _extensionOf(page.url, fallback: '.jpg');
      final file = File(
        '${dir.path}/page_${(i + 1).toString().padLeft(4, '0')}$ext',
      );
      if (await file.exists() && await file.length() > 0) {
        bytes += await file.length();
        item.pagesDone = i + 1;
        continue;
      }
      final response = await (job.client ?? _client)
          .get(Uri.parse(page.url), headers: page.headers)
          .timeout(requestTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('HTTP ${response.statusCode}');
      }
      if (_isHtml(response)) {
        throw const DownloadFailureException(
          'المصدر ردّ بصفحة بدل صفحة من الفصل — حاول مجددًا',
        );
      }
      await file.writeAsBytes(response.bodyBytes, flush: true);
      bytes += response.bodyBytes.length;
      item.pagesDone = i + 1;
      item.downloadedMB = bytes / _mb;
      // Total size is only known once every page is in; until then the
      // size shown is what is on disk, and progress reads by pages.
      item.sizeMB = item.downloadedMB;
      _progressChanged();
    }
    item.downloadedMB = bytes / _mb;
    item.sizeMB = item.downloadedMB;
  }

  Future<void> eraseLocalData() async {
    final dir = await _dir();
    if (!_disposed) dispose();
    await _registryWrites;
    await Future.wait([
      for (final job in _jobs.values)
        if (job.task != null) job.task!,
    ]);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    unawaited(_networkSubscription?.cancel());
    for (final job in _jobs.values) {
      job.cancelled = true;
      if (_ownsClient) job.client?.close();
      job.generation++;
      if (job.interrupt != null && !job.interrupt!.isCompleted) {
        job.interrupt!.complete();
      }
      unawaited(job.sub?.cancel());
      unawaited(job.sink?.close());
    }
    if (_ownsClient) _client.close();
    _events.close();
    super.dispose();
  }
}

/// The shared engine. Started at app launch (main); screens listen to it
/// and never dispose it.
RealDownloadEngine? _accountEngine;
String? _engineScope;

RealDownloadEngine get downloadEngine {
  final scope = AccountScope.prefix;
  if (_accountEngine == null || scope != _engineScope) {
    _accountEngine?.dispose();
    _engineScope = scope;
    _accountEngine = RealDownloadEngine(accountNamespace: scope);
  }
  return _accountEngine!;
}

/// True when [url]'s path is an HLS playlist. Query strings (signed
/// URLs) do not count.
bool isHlsUrl(String url) =>
    (Uri.tryParse(url)?.path ?? url).toLowerCase().endsWith('.m3u8');

/// One media segment of an HLS playlist, resolved against the
/// playlist URL, with the key/range that applied to it.
class HlsSegment {
  const HlsSegment({
    required this.uri,
    required this.sequence,
    this.byteRangeLength,
    this.byteRangeOffset,
    this.keyUri,
    this.keyIv,
  });
  final Uri uri;
  final int sequence;
  final int? byteRangeLength;
  final int? byteRangeOffset;
  final Uri? keyUri;

  /// Explicit IV from EXT-X-KEY; null means derive it from [sequence].
  final List<int>? keyIv;
}

/// A parsed HLS playlist: either a master (best variant chosen by
/// bandwidth) or a media playlist (segments in order).
class HlsPlaylist {
  const HlsPlaylist({
    required this.isMaster,
    this.variantUri,
    this.segments = const [],
    this.initUri,
    this.initRangeLength,
    this.initRangeOffset,
    this.unsupportedEncryption = false,
  });
  final bool isMaster;
  final Uri? variantUri;
  final List<HlsSegment> segments;

  /// fMP4 init segment (EXT-X-MAP), written before the segments.
  final Uri? initUri;
  final int? initRangeLength;
  final int? initRangeOffset;

  /// A key method other than NONE/AES-128 (e.g. SAMPLE-AES): the
  /// honest answer is a per-source failure, not a corrupt file.
  final bool unsupportedEncryption;
}

Map<String, String> _hlsAttributes(String text) {
  final out = <String, String>{};
  for (final match in RegExp(
    r'([A-Z0-9-]+)=("[^"]*"|[^,]*)',
  ).allMatches(text)) {
    var value = match.group(2)!;
    if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
      value = value.substring(1, value.length - 1);
    }
    out[match.group(1)!] = value;
  }
  return out;
}

List<int>? _parseIv(String? text) {
  if (text == null) return null;
  var hex = text.trim();
  if (hex.startsWith('0x') || hex.startsWith('0X')) hex = hex.substring(2);
  if (hex.isEmpty || hex.length.isOdd) return null;
  final bytes = <int>[];
  for (var i = 0; i < hex.length; i += 2) {
    final byte = int.tryParse(hex.substring(i, i + 2), radix: 16);
    if (byte == null) return null;
    bytes.add(byte);
  }
  if (bytes.length > 16) return null;
  return [...List<int>.filled(16 - bytes.length, 0), ...bytes];
}

(int, int?)? _parseByteRange(String? text) {
  if (text == null) return null;
  final parts = text.split('@');
  final length = int.tryParse(parts.first.trim());
  if (length == null) return null;
  final offset = parts.length > 1 ? int.tryParse(parts[1].trim()) : null;
  return (length, offset);
}

/// Parses an HLS playlist body. Relative URIs resolve against
/// [base] (the playlist's own URL). Pure and public so tests can
/// pin master-variant choice, key/IV and byte-range handling.
HlsPlaylist parseHlsPlaylist(String body, Uri base) {
  final segments = <HlsSegment>[];
  Uri? variantUri;
  var variantBandwidth = -1;
  int? pendingBandwidth;
  var sequence = 0;
  Uri? keyUri;
  List<int>? keyIv;
  var unsupported = false;
  Uri? initUri;
  int? initRangeLength;
  int? initRangeOffset;
  (int, int?)? pendingRange;
  var lastRangeEnd = 0;

  for (final rawLine in body.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    if (line.startsWith('#EXT-X-STREAM-INF')) {
      final attrs = _hlsAttributes(line);
      pendingBandwidth = int.tryParse(attrs['BANDWIDTH'] ?? '') ?? 0;
      continue;
    }
    if (line.startsWith('#EXT-X-MEDIA-SEQUENCE')) {
      sequence = int.tryParse(line.split(':').last.trim()) ?? 0;
      continue;
    }
    if (line.startsWith('#EXT-X-KEY')) {
      final attrs = _hlsAttributes(line);
      final method = (attrs['METHOD'] ?? 'NONE').toUpperCase();
      if (method == 'NONE') {
        keyUri = null;
        keyIv = null;
      } else if (method == 'AES-128') {
        final uri = attrs['URI'];
        keyUri = uri == null ? null : base.resolve(uri);
        keyIv = _parseIv(attrs['IV']);
        if (keyUri == null) unsupported = true;
      } else {
        unsupported = true;
      }
      continue;
    }
    if (line.startsWith('#EXT-X-MAP')) {
      final attrs = _hlsAttributes(line);
      final uri = attrs['URI'];
      if (uri != null) {
        initUri = base.resolve(uri);
        final range = _parseByteRange(attrs['BYTERANGE']);
        initRangeLength = range?.$1;
        initRangeOffset = range?.$2;
      }
      continue;
    }
    if (line.startsWith('#EXT-X-BYTERANGE')) {
      pendingRange = _parseByteRange(line.split(':').last.trim());
      continue;
    }
    if (line.startsWith('#')) continue;
    final uri = base.resolve(line);
    if (pendingBandwidth != null) {
      if (pendingBandwidth > variantBandwidth) {
        variantBandwidth = pendingBandwidth;
        variantUri = uri;
      }
      pendingBandwidth = null;
      continue;
    }
    int? rangeLength;
    int? rangeOffset;
    if (pendingRange != null) {
      rangeLength = pendingRange.$1;
      rangeOffset = pendingRange.$2 ?? lastRangeEnd;
      lastRangeEnd = rangeOffset + rangeLength;
      pendingRange = null;
    }
    segments.add(
      HlsSegment(
        uri: uri,
        sequence: sequence++,
        byteRangeLength: rangeLength,
        byteRangeOffset: rangeOffset,
        keyUri: keyUri,
        keyIv: keyIv,
      ),
    );
  }
  return HlsPlaylist(
    isMaster: variantUri != null,
    variantUri: variantUri,
    segments: segments,
    initUri: initUri,
    initRangeLength: initRangeLength,
    initRangeOffset: initRangeOffset,
    unsupportedEncryption: unsupported,
  );
}
