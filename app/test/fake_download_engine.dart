// Test double for DownloadEngine (the production simulated engine was
// deleted in Batch 4: no screen ever defaulted to it). Seeds the same
// reference catalogue the downloads flow tests drive; performs no
// network or disk work and never advances on its own.
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:anivio/data/downloads/download_engine.dart';
import 'package:anivio/data/typed_models.dart';

class FakeDownloadEngine extends ChangeNotifier implements DownloadEngine {
  final List<DownloadItem> _active = [];
  final List<DownloadItem> _queued = [];
  final List<DownloadItem> _completed = [];
  final StreamController<DownloadEvent> _events =
      StreamController<DownloadEvent>.broadcast();
  DownloadSettings _settings = const DownloadSettings();
  int _seq = 0;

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
  StorageUsage get storage => StorageUsage(
    anime: _completed
        .where((i) => i.kind == DownloadKind.episode)
        .fold(0.0, (a, i) => a + i.sizeMB),
    manga: _completed
        .where((i) => i.kind == DownloadKind.chapter)
        .fold(0.0, (a, i) => a + i.sizeMB),
    other: 60,
  );

  DownloadItem _make(
    String title,
    String poster,
    DownloadKind kind,
    int no,
    String? quality,
    double sizeMB, {
    double downloadedMB = 0,
    double speed = 4,
  }) => DownloadItem(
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

  void seedReferenceState() {
    _active.addAll([
      _make(
        'Jujutsu Kaisen',
        'assets/discover/jjk.jpg',
        DownloadKind.episode,
        15,
        '720p',
        300,
        downloadedMB: 168,
        speed: 3.4,
      ),
      _make(
        'One Piece',
        'assets/discover/onepiece.jpg',
        DownloadKind.chapter,
        1128,
        null,
        50,
        downloadedMB: 20,
        speed: 1.6,
      ),
    ]);
    _queued.addAll([
      _make(
        "Frieren: Beyond Journey's End",
        'assets/discover/frieren.jpg',
        DownloadKind.episode,
        13,
        '720p',
        246,
      ),
      _make(
        'Demon Slayer: Entertainment District Arc',
        'assets/discover/demon.jpg',
        DownloadKind.episode,
        9,
        '1080p',
        428,
      ),
      _make(
        'Solo Leveling',
        'assets/discover/solo.jpg',
        DownloadKind.chapter,
        143,
        null,
        42,
      ),
    ]);
    _completed.addAll([
      _make(
        'Demon Slayer: Entertainment District Arc',
        'assets/discover/demon.jpg',
        DownloadKind.episode,
        8,
        '1080p',
        412,
        downloadedMB: 412,
      ),
      _make(
        'Demon Slayer: Entertainment District Arc',
        'assets/discover/demon.jpg',
        DownloadKind.episode,
        7,
        '720p',
        238,
        downloadedMB: 238,
      ),
      _make(
        "Frieren: Beyond Journey's End",
        'assets/discover/frieren.jpg',
        DownloadKind.episode,
        12,
        '720p',
        228,
        downloadedMB: 228,
      ),
      _make(
        'Solo Leveling',
        'assets/discover/solo.jpg',
        DownloadKind.chapter,
        142,
        null,
        40,
        downloadedMB: 40,
      ),
      _make(
        'Solo Leveling',
        'assets/discover/solo.jpg',
        DownloadKind.chapter,
        141,
        null,
        34,
        downloadedMB: 34,
      ),
    ]);
    notifyListeners();
  }

  @override
  void start() => notifyListeners();

  @override
  void pause(int id) {
    for (final i in _active) {
      if (i.id == id) i.paused = true;
    }
    notifyListeners();
  }

  @override
  void resume(int id) {
    for (final i in _active) {
      if (i.id == id) i.paused = false;
    }
    notifyListeners();
  }

  @override
  void cancel(int id) {
    final removed = _active.where((i) => i.id == id).firstOrNull;
    _active.removeWhere((i) => i.id == id);
    notifyListeners();
    if (removed != null) _events.add(DownloadCancelled(removed));
  }

  @override
  void removeFromQueue(int id) {
    _queued.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  @override
  void promote(int id) {
    final index = _queued.indexWhere((i) => i.id == id);
    if (index < 0) return;
    _queued.insert(0, _queued.removeAt(index));
    notifyListeners();
  }

  @override
  void deleteCompleted(int id) {
    _completed.removeWhere((i) => i.id == id);
    notifyListeners();
  }

  @override
  void deleteAllCompleted() {
    _completed.clear();
    notifyListeners();
  }

  @override
  void setWifiOnly(bool v) {
    _settings = _settings.copyWith(wifiOnly: v);
    notifyListeners();
  }

  @override
  void setQuality(String v) {
    _settings = _settings.copyWith(quality: v);
    notifyListeners();
  }

  @override
  void setAutoDelete(bool v) {
    _settings = _settings.copyWith(autoDelete: v);
    notifyListeners();
  }

  @override
  void setAutoNewEpisodes(bool v) {
    _settings = _settings.copyWith(autoNewEpisodes: v);
    notifyListeners();
  }

  @override
  void setNotifyOnComplete(bool v) {
    _settings = _settings.copyWith(notifyOnComplete: v);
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
    bool hardsub = false,
    String? subtitleSrt,
    String? masterUrl,
  }) async => throw UnimplementedError('fake engine downloads nothing');

  @override
  Future<DownloadItem?> enqueueChapter({
    int? mediaId,
    required String title,
    required String poster,
    required num chapter,
    required List<ChapterPage> pages,
  }) async => throw UnimplementedError('fake engine downloads nothing');

  @override
  DownloadItem? completedFor(
    DownloadKind kind,
    String title,
    num unit, {
    int? mediaId,
  }) => null;

  @override
  bool deleteCompletedFor(
    DownloadKind kind,
    String title,
    num unit, {
    int? mediaId,
  }) => false;

  @override
  void dispose() {
    _events.close();
    super.dispose();
  }
}
