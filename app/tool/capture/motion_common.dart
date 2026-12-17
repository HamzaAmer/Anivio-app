// Shared helpers for the smoothness frame harnesses.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> loadFonts() async {
  const families = {
    'Inter': ['Inter-Variable.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final file = File('assets/fonts/$f');
      if (file.existsSync()) {
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}

/// Writes one PNG per frame into [dir] and pumps [step] between them.
class FrameSink {
  FrameSink(this.tester, this.key, this.dir) {
    Directory(dir).createSync(recursive: true);
  }

  final WidgetTester tester;
  final GlobalKey key;
  final String dir;
  int n = 0;

  Future<void> grab([Duration step = const Duration(milliseconds: 33)]) async {
    final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/f${n.toString().padLeft(4, '0')}.png')
          .writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
    n++;
    await tester.pump(step);
  }

  Future<void> run(int frames, [Duration step = const Duration(milliseconds: 33)]) async {
    for (var i = 0; i < frames; i++) {
      await grab(step);
    }
  }
}
