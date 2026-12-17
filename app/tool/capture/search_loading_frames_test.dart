// Frame capture for the loading skeleton, so the animation can be seen as a
// clip instead of a still.
//   flutter test tool/capture/search_loading_frames_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/search_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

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

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture the loading skeleton as a frame sequence', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: const ReferenceSearchScreen(
            initialState: SearchScreenState.loading,
            initialQuery: 'Jujutsu Kaisen',
          ),
        ),
      ),
    );
    await t.pump();
    Directory('/downloads/frames').createSync(recursive: true);
    // One full 1600ms pulse at 80ms a frame.
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 80));
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final n = i.toString().padLeft(2, '0');
        File('/downloads/frames/loading_$n.png').writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }
  });
}
