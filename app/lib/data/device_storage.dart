// The device's own storage figures.
//
// The storage screen's usage card reads the phone, not the design's sample
// numbers. Both platforms answer the same question natively in a few lines, so
// this is the app's own channel rather than a third-party disk-space package:
// Android asks StatFs for the data partition, iOS asks FileManager for the
// volume's size and free space. Neither needs a permission.
//
// The reference's card is titled "the used space", so the number it shows is
// the device's used bytes: total minus free. The bar draws that used share
// against the total, which is where the free figure lands on screen.
import 'package:flutter/services.dart';

/// Total and free bytes on the device's own storage volume.
class DeviceStorage {
  const DeviceStorage({required this.totalBytes, required this.freeBytes});

  final int totalBytes;
  final int freeBytes;

  /// Bytes in use. Clamped because a volume can report free above total while
  /// it is being resized.
  int get usedBytes => (totalBytes - freeBytes).clamp(0, totalBytes);

  static const int _mb = 1024 * 1024;

  int get totalMB => (totalBytes / _mb).round();
  int get freeMB => (freeBytes / _mb).round();
  int get usedMB => (usedBytes / _mb).round();
}

/// Reads [DeviceStorage] over the `anivio/storage` channel.
abstract final class DeviceStorageReader {
  static const MethodChannel _channel = MethodChannel('anivio/storage');

  /// The device's figures, or null when the host has no answer: a widget test
  /// with no stub, or a platform this app does not ship native code for. The
  /// card then falls back to the reference's own numbers so the layout still
  /// renders, and says nothing it cannot back.
  static Future<DeviceStorage?> read() async {
    try {
      final reply = await _channel.invokeMapMethod<String, Object?>('usage');
      final total = (reply?['total'] as num?)?.toInt() ?? 0;
      final free = (reply?['free'] as num?)?.toInt() ?? 0;
      if (total <= 0) return null;
      return DeviceStorage(totalBytes: total, freeBytes: free.clamp(0, total));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
