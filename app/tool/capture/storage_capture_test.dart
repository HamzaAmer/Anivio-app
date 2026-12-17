// Capture harness: the storage screen in the states the reference shows,
// the summary, the downloads manager, both confirm sheets, the toast, the
// state after the automatic delete takes the watched episodes away, and the
// fresh-install state the app actually starts in.
//   flutter test tool/capture/storage_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/data/device_storage.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/storage_source.dart';
import 'package:anivio/screens/storage_reference.dart';

/// Stands in for the device so a capture never touches the disk, and hands the
/// manager the reference's own sample items when a state needs them.
class _FakeSource implements StorageSource {
  _FakeSource({this.items = const [], this.cacheMB = 0, this.dataMB = 0});

  final List<StorageDownload> items;
  final int cacheMB;
  final int dataMB;

  /// A 128 GB phone with 44 GB free, in bytes. The card does not show these
  /// any more, but the screen reads them and may use them later.
  @override
  Future<DeviceStorage?> device() async =>
      const DeviceStorage(totalBytes: 137438953472, freeBytes: 47244640256);

  @override
  Future<List<StorageDownload>> downloads() async => items;

  @override
  Future<StorageFootprint> footprint() async => StorageFootprint(
        downloadBytes: 0,
        cacheBytes: cacheMB * 1024 * 1024,
        dataBytes: dataMB * 1024 * 1024,
      );

  @override
  Future<void> clearCache() async {}

  @override
  Future<void> deleteDownload(int id) async {}

  @override
  Future<void> deleteAllDownloads() async {}
}

/// The reference's own card: 1.2 GB of downloads, 412 MB of cache, 96 MB other.
/// Sample content for the design comparison only.
_FakeSource get _referenceSource =>
    _FakeSource(items: storageSampleDownloads, cacheMB: 412, dataMB: 96);

/// What a fresh install measures: nothing downloaded, a little cache and app
/// data. This is the state the app opens in until a download store exists.
_FakeSource get _freshSource => _FakeSource(cacheMB: 3, dataMB: 12);

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  const families = {
    'Inter': ['Inter-Variable.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final file = File('assets/fonts/$f');
      if (file.existsSync()) {
        loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
      }
    }
    await loader.load();
  }
}

Future<void> _capture(
  WidgetTester tester,
  Size size,
  String out, {
  List<String> taps = const [],
  List<Offset> tapsAt = const [],
  int settleMs = 0,
  StorageSource? source,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceStorageScreen(source: source ?? _referenceSource),
      ),
    ),
  );
  await tester.pump();
  for (final t in taps) {
    await tester.tap(find.text(t).first);
    await tester.pump();
  }
  for (final p in tapsAt) {
    await tester.tapAt(p);
    await tester.pump();
  }
  if (settleMs > 0) await tester.pump(Duration(milliseconds: settleMs));
  await tester.pump(const Duration(milliseconds: 700));
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture the storage screen at 402x874', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/st-storage-flutter.png');
  });
  testWidgets('capture the storage screen full height', (t) async {
    await _capture(t, const Size(402, 1000), '/downloads/st-storage-full.png');
  });
  testWidgets('capture the downloads manager', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/st-downloads-flutter.png',
        taps: ['7 عنصر منزّل']);
  });
  testWidgets('capture the downloads manager full height', (t) async {
    await _capture(t, const Size(402, 1400), '/downloads/st-downloads-full.png',
        taps: ['7 عنصر منزّل']);
  });
  testWidgets('capture the cache sheet', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/st-sheetcache-flutter.png',
        taps: ['مسح الذاكرة المؤقتة']);
  });
  testWidgets('capture the delete-all sheet', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/st-sheetdelete-flutter.png',
        taps: ['حذف كل التنزيلات']);
  });
  testWidgets('capture the automatic delete and its toast', (t) async {
    // The switch itself, at the last row's trailing edge.
    await _capture(t, const Size(402, 874), '/downloads/st-autodelete-flutter.png',
        tapsAt: const [Offset(60, 566)]);
  });
  testWidgets('capture the fresh install, nothing downloaded', (t) async {
    // What the app really opens in: no store yet, so no downloads, and only
    // the cache and app data it has actually written.
    await _capture(t, const Size(402, 874), '/downloads/st-fresh-flutter.png',
        source: _freshSource);
  });
  testWidgets('capture the empty downloads manager', (t) async {
    await _capture(t, const Size(402, 874), '/downloads/st-emptymanager-flutter.png',
        source: _freshSource, taps: ['لا توجد تنزيلات']);
  });
}
