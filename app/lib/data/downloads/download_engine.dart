// The one boundary between the downloads screen and whatever performs the
// downloads.
//
// The screen reads its sections, settings and storage from a [DownloadEngine]
// and drives it with the commands below. It never touches files, timers or a
// network itself. The real implementation is RealDownloadEngine
// (real_download_engine.dart): HTTP downloads into the app documents
// directory with a persisted registry. SimulatedDownloadEngine remains
// only as a test/preview double and is never the screen's default.
import 'package:flutter/foundation.dart';

import '../typed_models.dart';

enum DownloadKind { episode, chapter }

/// One downloadable unit: an episode or a chapter.
class DownloadItem {
  DownloadItem({
    required this.id,
    required this.title,
    required this.poster,
    required this.kind,
    required this.no,
    this.quality,
    required this.sizeMB,
    this.downloadedMB = 0,
    this.baseSpeed = 4,
    this.mediaId,
    num? unit,
    this.filePath,
  })  : speed = baseSpeed,
        unit = unit ?? no;

  /// Stable id inside the engine. A real engine keeps it stable across
  /// restarts so a download can be resumed.
  final int id;
  final String title;
  final String poster;
  final DownloadKind kind;
  final int no;
  final String? quality;

  /// Total size in MB, and how much of it is on the device. Mutable:
  /// a real download only learns the total from the response headers.
  double sizeMB;
  double downloadedMB;

  /// Speed in MB/s. The screen only displays it.
  double baseSpeed;
  double speed;

  /// True while the user has paused it.
  bool paused = false;

  /// True between the last byte and the moment the item moves to completed.
  bool finishing = false;

  /// AniList media id of the work, when the caller knew it.
  final int? mediaId;

  /// Episode or chapter number as shown (chapters may be fractional).
  final num unit;

  /// On-device file (episode) or directory (chapter pages) once known.
  String? filePath;

  /// True when the last attempt failed; [error] says why, in Arabic.
  bool failed = false;
  String? error;

  /// Chapter page progress (0/0 for episodes).
  int pagesDone = 0;
  int pagesTotal = 0;

  String get kindLabel {
    final n = unit == unit.truncate() ? '${unit.toInt()}' : '$unit';
    return kind == DownloadKind.episode ? 'الحلقة $n' : 'الفصل $n';
  }

  double get progress =>
      sizeMB <= 0 ? 0 : (downloadedMB / sizeMB).clamp(0.0, 1.0);

  /// Seconds left at the current speed; 0 when it is not running.
  double get remainingSeconds {
    if (speed <= 0) return 0;
    final remain = sizeMB - downloadedMB;
    return remain <= 0 ? 0 : remain / speed;
  }
}

@immutable
class DownloadSettings {
  const DownloadSettings({
    this.wifiOnly = true,
    this.quality = '720p',
    this.autoDelete = false,
    this.autoNewEpisodes = false,
    this.notifyOnComplete = true,
  });

  final bool wifiOnly;
  final String quality;

  /// Delete a downloaded episode after it is watched to the end.
  final bool autoDelete;

  /// Persisted marks only: there is no background/push infrastructure
  /// yet, so nothing auto-downloads new episodes and no notification is
  /// sent on completion. The switches keep the user's choice for when
  /// that infrastructure exists; they do not claim to act today.
  final bool autoNewEpisodes;
  final bool notifyOnComplete;

  DownloadSettings copyWith({
    bool? wifiOnly,
    String? quality,
    bool? autoDelete,
    bool? autoNewEpisodes,
    bool? notifyOnComplete,
  }) {
    return DownloadSettings(
      wifiOnly: wifiOnly ?? this.wifiOnly,
      quality: quality ?? this.quality,
      autoDelete: autoDelete ?? this.autoDelete,
      autoNewEpisodes: autoNewEpisodes ?? this.autoNewEpisodes,
      notifyOnComplete: notifyOnComplete ?? this.notifyOnComplete,
    );
  }
}

@immutable
class StorageUsage {
  const StorageUsage({
    required this.anime,
    required this.manga,
    required this.other,
    this.freeGB,
  });

  final double anime;
  final double manga;
  final double other;

  double get total => anime + manga + other;

  /// Free space on the device, in GB, read from the device. Null when
  /// the platform has not answered: the screen then shows no figure
  /// rather than an invented one.
  final double? freeGB;
}

/// What happened, for the screen to say out loud.
sealed class DownloadEvent {
  const DownloadEvent();
}

class DownloadCompleted extends DownloadEvent {
  const DownloadCompleted(this.item);
  final DownloadItem item;
}

class DownloadCancelled extends DownloadEvent {
  const DownloadCancelled(this.item);
  final DownloadItem item;
}

/// Emitted by a real engine when the bytes stop coming. The simulation never
/// emits it.
class DownloadFailed extends DownloadEvent {
  const DownloadFailed(this.item, this.reason);
  final DownloadItem item;
  final String reason;
}

/// A download failure whose [reason] is already the honest Arabic
/// line for the user (protected source, host answered a page instead
/// of the file, …). The engine surfaces it verbatim in the item's
/// error and the failure event instead of a generic line.
class DownloadFailureException implements Exception {
  const DownloadFailureException(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

/// The boundary. Everything the downloads screen can ask for, and everything it
/// can read, is here; nothing else crosses between the screen and a downloader.
abstract class DownloadEngine implements Listenable {
  /// Running downloads, newest first.
  List<DownloadItem> get active;

  /// Waiting downloads, in order.
  List<DownloadItem> get queued;

  /// Finished downloads, newest first.
  List<DownloadItem> get completed;

  DownloadSettings get settings;
  StorageUsage get storage;

  /// Completion, cancellation and failure notices for the screen's toast.
  Stream<DownloadEvent> get events;

  /// Begins work: resumes what can be resumed and fills the free slots from the
  /// queue.
  void start();

  void pause(int id);
  void resume(int id);

  /// Drops a running download and whatever it has stored.
  void cancel(int id);

  void removeFromQueue(int id);

  /// Moves a queued item to the front; starts it when a slot is free.
  void promote(int id);

  void deleteCompleted(int id);
  void deleteAllCompleted();

  void setWifiOnly(bool value);
  void setQuality(String value);
  void setAutoDelete(bool value);
  void setAutoNewEpisodes(bool value) {}
  void setNotifyOnComplete(bool value) {}

  /// Queues one episode for download. [url] is the resolved stream:
  /// an MP4/MKV file, or an HLS playlist (.m3u8) whose segments the
  /// real engine downloads and concatenates into one playable file —
  /// an HLS-only episode is downloadable, never "unavailable".
  /// [headers] are forwarded as-is on every request, playlist and
  /// segments included (MediaFire session cookies are load-bearing).
  /// Returns the item, or the existing one when this episode is
  /// already downloaded/queued.
  Future<DownloadItem?> enqueueEpisode({
    int? mediaId,
    required String title,
    required String poster,
    required int episode,
    required String url,
    Map<String, String> headers = const {},
    String? quality,
  }) async =>
      throw UnimplementedError('enqueueEpisode');

  /// Queues one chapter's page images for download.
  Future<DownloadItem?> enqueueChapter({
    int? mediaId,
    required String title,
    required String poster,
    required num chapter,
    required List<ChapterPage> pages,
  }) async =>
      throw UnimplementedError('enqueueChapter');

  /// The completed download for one unit, when it is on the device.
  DownloadItem? completedFor(DownloadKind kind, String title, num unit) =>
      null;

  /// Deletes the completed download for one unit, if any (auto-delete
  /// after watching). Returns true when something was deleted.
  bool deleteCompletedFor(DownloadKind kind, String title, num unit) =>
      false;

  /// Stops work and releases whatever the engine holds.
  void dispose();
}
