import 'dart:async';
import 'dart:io';

import 'package:anivio/data/downloads/real_download_engine.dart';
import 'package:anivio/data/downloads/download_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<void> _until(bool Function() condition) async {
  for (var attempt = 0; attempt < 200 && !condition(); attempt++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Wi-Fi-only download waits on mobile and starts on Wi-Fi', () async {
    final directory = await Directory.systemTemp.createTemp('anivio-wifi-');
    final changes = StreamController<bool>.broadcast();
    var wifi = false;
    var requests = 0;
    final engine = RealDownloadEngine(
      rootOverride: directory,
      wifiAvailable: () async => wifi,
      wifiChanges: changes.stream,
      client: MockClient((request) async {
        requests++;
        return http.Response.bytes([1, 2, 3], 200);
      }),
    );
    try {
      engine.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await engine.enqueueEpisode(
        title: 'Test',
        poster: '',
        episode: 1,
        url: 'https://media.invalid/video.mp4',
      hardsub: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(requests, 0);
      expect(engine.queued, hasLength(1));
      final done = engine.events.firstWhere((event) => event is DownloadCompleted);
      wifi = true;
      changes.add(true);
      await done.timeout(const Duration(seconds: 5));
      expect(requests, 1);
    } finally {
      engine.dispose();
      await changes.close();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await directory.delete(recursive: true);
    }
  });
  test('loss of Wi-Fi pauses a transfer and reconnection resumes its partial file', () async {
    final directory = await Directory.systemTemp.createTemp('anivio-wifi-resume-');
    final changes = StreamController<bool>.broadcast();
    final firstBody = StreamController<List<int>>();
    var wifi = true;
    var requests = 0;
    final engine = RealDownloadEngine(
      rootOverride: directory,
      wifiAvailable: () async => wifi,
      wifiChanges: changes.stream,
      client: MockClient.streaming((request, body) async {
        requests++;
        if (requests == 1) {
          return http.StreamedResponse(firstBody.stream, 200, contentLength: 4);
        }
        expect(request.headers['Range'], 'bytes=2-');
        return http.StreamedResponse(Stream.value([3, 4]), 206, contentLength: 2);
      }),
    );
    try {
      engine.start();
      await engine.enqueueEpisode(title: 'Resume', poster: '', episode: 1,
          url: 'https://media.invalid/video.mp4', hardsub: true);
      await _until(() => requests == 1);
      firstBody.add([1, 2]);
      await _until(() => engine.active.single.downloadedMB > 0);
      wifi = false;
      changes.add(false);
      await _until(() => engine.active.single.paused);
      expect(engine.completed, isEmpty);
      final done = engine.events.firstWhere((event) => event is DownloadCompleted);
      wifi = true;
      changes.add(true);
      await done.timeout(const Duration(seconds: 5));
      expect(await File(engine.completed.single.filePath!).readAsBytes(), [1, 2, 3, 4]);
      expect(requests, 2);
      await engine.eraseLocalData();
      expect(await Directory('${directory.path}/downloads').exists(), isFalse);
    } finally {
      engine.dispose();
      await changes.close();
      await firstBody.close();
      if (await directory.exists()) await directory.delete(recursive: true);
    }
  });

}
