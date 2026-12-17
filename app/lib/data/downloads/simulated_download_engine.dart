// The simulation behind [DownloadEngine], kept as a test/preview double.
//
// It is the reference's own engine: two downloads at a time, every half second
// each running item gains speed × 0.5 with a little variation, and an item that
// reaches its size moves to completed. Nothing is fetched and nothing is
// written to disk. The app's real engine is RealDownloadEngine; no screen
// defaults to this simulation any more.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../typed_models.dart';
import 'download_engine.dart';

class SimulatedDownloadEngine extends ChangeNotifier implements DownloadEngine {
  SimulatedDownloadEngine({bool autoStart = true}) {
    if (autoStart) start();
  }

  static const int maxActive = 2;

  final List<DownloadItem> _active = [];
  final List<DownloadItem> _queued = [];
  final List<DownloadItem> _completed = [];

  final StreamController<DownloadEvent> _events =
      StreamController<DownloadEvent>.broadcast();

  DownloadSettings _settings = const DownloadSettings();
  Timer? _ticker;
  final math.Random _random = math.Random();
  int _seq = 0;
  bool _disposed = false;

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
    void add(DownloadItem item, double mb) {
      if (item.kind == DownloadKind.episode) {
        anime += mb;
      } else {
        manga += mb;
      }
    }

    for (final item in _completed) {
      add(item, item.sizeMB);
    }
    for (final item in _active) {
      add(item, math.min(item.downloadedMB, item.sizeMB));
    }
    return StorageUsage(anime: anime, manga: manga, other: 60);
  }

  DownloadItem _make(
    String title,
    String poster,
    DownloadKind kind,
    int no,
    String? quality,
    double sizeMB, {
    double downloadedMB = 0,
    double speed = 4,
  }) {
    return DownloadItem(
      id: ++_seq,
      title: title,
      poster: poster,
      kind: kind,
      no: no,
      quality: quality,
      sizeMB: sizeMB,
      downloadedMB: downloadedMB,
      baseSpeed: speed,
    );
  }

  /// The reference's own starting point: two running, three waiting, five done,
  /// adding up to exactly 1.2 GB used.
  void seedReferenceState() {
    _active.addAll([
      _make('Jujutsu Kaisen', 'assets/discover/jjk.jpg', DownloadKind.episode,
          15, '720p', 300, downloadedMB: 168, speed: 3.4),
      _make('One Piece', 'assets/discover/onepiece.jpg', DownloadKind.chapter,
          1128, null, 50, downloadedMB: 20, speed: 1.6),
    ]);
    _queued.addAll([
      _make('Frieren: Beyond Journey\'s End', 'assets/discover/frieren.jpg',
          DownloadKind.episode, 13, '720p', 246),
      _make('Demon Slayer: Entertainment District Arc',
          'assets/discover/demon.jpg', DownloadKind.episode, 9, '1080p', 428),
      _make('Solo Leveling', 'assets/discover/solo.jpg', DownloadKind.chapter,
          143, null, 42),
    ]);
    _completed.addAll([
      _make('Demon Slayer: Entertainment District Arc',
          'assets/discover/demon.jpg', DownloadKind.episode, 8, '1080p', 412,
          downloadedMB: 412),
      _make('Demon Slayer: Entertainment District Arc',
          'assets/discover/demon.jpg', DownloadKind.episode, 7, '720p', 238,
          downloadedMB: 238),
      _make('Frieren: Beyond Journey\'s End', 'assets/discover/frieren.jpg',
          DownloadKind.episode, 12, '720p', 228, downloadedMB: 228),
      _make('Solo Leveling', 'assets/discover/solo.jpg', DownloadKind.chapter,
          142, null, 40, downloadedMB: 40),
      _make('Solo Leveling', 'assets/discover/solo.jpg', DownloadKind.chapter,
          141, null, 34, downloadedMB: 34),
    ]);
    notifyListeners();
  }

  @override
  void start() {
    if (_disposed) return;
    _ticker ??= Timer.periodic(const Duration(milliseconds: 500), (_) => _tick());
    _fillSlots();
    notifyListeners();
  }

  void _tick() {
    var changed = false;
    for (final item in List<DownloadItem>.from(_active)) {
      if (item.paused || item.finishing) continue;
      item.speed = item.baseSpeed * (0.75 + _random.nextDouble() * 0.55);
      item.downloadedMB += item.speed * 0.5;
      changed = true;
      if (item.downloadedMB >= item.sizeMB) {
        _finish(item);
      }
    }
    if (changed) notifyListeners();
  }

  void _finish(DownloadItem item) {
    item.finishing = true;
    item.downloadedMB = item.sizeMB;
    notifyListeners();
    Timer(const Duration(milliseconds: 800), () {
      if (_disposed) return;
      _active.removeWhere((x) => x.id == item.id);
      item.finishing = false;
      _completed.insert(0, item);
      _fillSlots();
      notifyListeners();
      _events.add(DownloadCompleted(item));
    });
  }

  void _fillSlots() {
    while (_active.length < maxActive && _queued.isNotEmpty) {
      final item = _queued.removeAt(0);
      item.downloadedMB = 0;
      item.paused = false;
      item.baseSpeed = item.kind == DownloadKind.episode ? 3.2 : 1.8;
      item.speed = item.baseSpeed;
      _active.add(item);
    }
  }

  @override
  void pause(int id) {
    for (final item in _active) {
      if (item.id == id) {
        item.paused = true;
        notifyListeners();
        return;
      }
    }
  }

  @override
  void resume(int id) {
    for (final item in _active) {
      if (item.id == id) {
        item.paused = false;
        notifyListeners();
        return;
      }
    }
  }

  @override
  void cancel(int id) {
    DownloadItem? removed;
    for (final item in _active) {
      if (item.id == id) {
        removed = item;
        break;
      }
    }
    if (removed == null) return;
    _active.remove(removed);
    _fillSlots();
    notifyListeners();
    _events.add(DownloadCancelled(removed));
  }

  @override
  void removeFromQueue(int id) {
    _queued.removeWhere((x) => x.id == id);
    notifyListeners();
  }

  @override
  void promote(int id) {
    final index = _queued.indexWhere((x) => x.id == id);
    if (index < 0) return;
    final item = _queued.removeAt(index);
    _queued.insert(0, item);
    if (_active.length < maxActive) {
      _fillSlots();
    }
    notifyListeners();
  }

  @override
  void deleteCompleted(int id) {
    _completed.removeWhere((x) => x.id == id);
    notifyListeners();
  }

  @override
  void deleteAllCompleted() {
    _completed.clear();
    notifyListeners();
  }

  @override
  void setWifiOnly(bool value) {
    _settings = _settings.copyWith(wifiOnly: value);
    notifyListeners();
  }

  @override
  void setQuality(String value) {
    _settings = _settings.copyWith(quality: value);
    notifyListeners();
  }

  @override
  void setAutoDelete(bool value) {
    _settings = _settings.copyWith(autoDelete: value);
    notifyListeners();
  }

  @override
  void setAutoNewEpisodes(bool value) {
    _settings = _settings.copyWith(autoNewEpisodes: value);
    notifyListeners();
  }

  @override
  void setNotifyOnComplete(bool value) {
    _settings = _settings.copyWith(notifyOnComplete: value);
    notifyListeners();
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
  }) async =>
      throw UnimplementedError('simulated engine downloads nothing');

  @override
  Future<DownloadItem?> enqueueChapter({
    int? mediaId,
    required String title,
    required String poster,
    required num chapter,
    required List<ChapterPage> pages,
  }) async =>
      throw UnimplementedError('simulated engine downloads nothing');

  @override
  DownloadItem? completedFor(DownloadKind kind, String title, num unit) =>
      null;

  @override
  bool deleteCompletedFor(DownloadKind kind, String title, num unit) =>
      false;

  @override
  void dispose() {
    _disposed = true;
    _ticker?.cancel();
    _ticker = null;
    _events.close();
    super.dispose();
  }
}
