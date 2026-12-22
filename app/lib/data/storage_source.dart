// What the storage screen measures, and where from.
//
// The card is Anivio's own footprint on the device, not the device's whole
// used space: downloads + cache + everything else this app stores. All three
// are read from the app's own directories, so nothing on the card is a sample
// figure. Downloads come from the real download engine's registry.
//
// The device's free and total space is read from the same source even though
// the card does not print it, because a later row may need it.
import 'dart:io';
import 'dart:ui' show Color;

import 'package:path_provider/path_provider.dart';

import 'device_storage.dart';
import 'downloads/download_engine.dart';
import 'downloads/real_download_engine.dart';
import 'history_store.dart';

/// One downloaded item from the download store. [hue] is the
/// reference's own pair for the item's thumbnail.
class StorageDownload {
  const StorageDownload({
    required this.id,
    required this.title,
    required this.sub,
    required this.size,
    required this.watched,
    required this.chapter,
    required this.hue,
  });

  final int id;
  final String title;
  final String sub;
  final int size;
  final bool watched;
  final bool chapter;
  final List<Color> hue;
}

/// The three parts of the app's own footprint, in bytes.
class StorageFootprint {
  const StorageFootprint({
    required this.downloadBytes,
    required this.cacheBytes,
    required this.dataBytes,
  });

  /// Files under the app's downloads directory.
  final int downloadBytes;

  /// Files under the app's cache directory.
  final int cacheBytes;

  /// Everything else the app keeps: its documents and support files, with the
  /// downloads directory already taken out of the count.
  final int dataBytes;

  static const int _mb = 1024 * 1024;

  int get totalBytes => downloadBytes + cacheBytes + dataBytes;
  int get downloadMB => (downloadBytes / _mb).round();
  int get cacheMB => (cacheBytes / _mb).round();
  int get dataMB => (dataBytes / _mb).round();
  int get totalMB => (totalBytes / _mb).round();

  static const StorageFootprint empty = StorageFootprint(
    downloadBytes: 0,
    cacheBytes: 0,
    dataBytes: 0,
  );
}

/// Where the storage screen gets its numbers. The screen takes one of these so
/// a capture test can stand in for the device without touching the disk.
abstract class StorageSource {
  /// The device's own total and free bytes, or null when the host has no
  /// native answer.
  Future<DeviceStorage?> device();

  /// The completed downloads on the device, from the download store.
  Future<List<StorageDownload>> downloads();

  /// Deletes one completed download (file and registry entry).
  Future<void> deleteDownload(int id);

  /// Deletes every completed download.
  Future<void> deleteAllDownloads();

  /// The app's own footprint.
  Future<StorageFootprint> footprint();

  /// Deletes the files under the app's cache directory and nothing else.
  Future<void> clearCache();
}

/// The real source: the platform channel for the device, the app's own
/// directories for the footprint.
class DeviceStorageSource implements StorageSource {
  const DeviceStorageSource();

  @override
  Future<DeviceStorage?> device() => DeviceStorageReader.read();

  @override
  Future<List<StorageDownload>> downloads() async {
    downloadEngine.start();
    // Give the registry a beat to load on first read.
    await Future<void>.delayed(Duration.zero);
    return [
      for (final item in downloadEngine.completed)
        StorageDownload(
          id: item.id,
          title: item.title,
          sub: item.quality == null
              ? item.kindLabel
              : '${item.kindLabel} · ${item.quality}',
          size: item.sizeMB.round(),
          watched:
              item.kind == DownloadKind.episode &&
              item.mediaId != null &&
              historyStore.isWatched(item.mediaId!, item.unit.toInt()),
          chapter: item.kind == DownloadKind.chapter,
          hue: const [Color(0xFF7F1D3A), Color(0xFF2A0A14)],
        ),
    ];
  }

  @override
  Future<void> deleteDownload(int id) async =>
      downloadEngine.deleteCompleted(id);

  @override
  Future<void> deleteAllDownloads() async =>
      downloadEngine.deleteAllCompleted();

  @override
  Future<StorageFootprint> footprint() async {
    final docs = await getApplicationDocumentsDirectory();
    final downloads = Directory('${docs.path}/downloads');
    final downloadBytes = await _bytesIn(downloads);
    final dataBytes = (await _bytesIn(docs)) - downloadBytes;
    var cacheBytes = 0;
    try {
      cacheBytes = await _bytesIn(await getApplicationCacheDirectory());
    } on MissingPlatformDirectoryException {
      // No cache directory on this host: nothing cached, so zero is the truth.
    }
    return StorageFootprint(
      downloadBytes: downloadBytes,
      cacheBytes: cacheBytes,
      dataBytes: dataBytes < 0 ? 0 : dataBytes,
    );
  }

  @override
  Future<void> clearCache() async {
    try {
      final dir = await getApplicationCacheDirectory();
      await for (final entry in dir.list(followLinks: false)) {
        try {
          await entry.delete(recursive: true);
        } on FileSystemException {
          // A file another process holds stays; the next read reports it.
        }
      }
    } on MissingPlatformDirectoryException {
      // Nothing to clear.
    }
  }

  /// Total size of the regular files under [dir], following one level of
  /// links. A directory that does not exist is zero bytes, not an error.
  Future<int> _bytesIn(Directory dir) async {
    if (!await dir.exists()) return 0;
    var total = 0;
    try {
      await for (final entry in dir.list(recursive: true, followLinks: false)) {
        if (entry is File) {
          try {
            total += await entry.length();
          } on FileSystemException {
            // A file removed while we walked it contributes nothing.
          }
        }
      }
    } on FileSystemException {
      // An unreadable subdirectory is not counted.
    }
    return total;
  }
}
