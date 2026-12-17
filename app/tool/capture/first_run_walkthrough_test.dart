// Walkthrough capture: the whole first-run flow, one frame every 33 ms.
//   flutter test tool/capture/first_run_walkthrough_test.dart
// Frames land in /downloads/frwalk and are encoded to mp4 outside the test.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/first_run_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

const String _dir = '/downloads/frwalk';
const Duration _tick = Duration(milliseconds: 33);
int _n = 0;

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

const _images = [
  'assets/discover/solo.jpg',
  'assets/discover/jjk.jpg',
  'assets/discover/onepiece.jpg',
  'assets/discover/frieren.jpg',
  'assets/discover/demon.jpg',
  'assets/discover/aot.jpg',
  'assets/discover/chainsaw.jpg',
  'assets/discover/spy.jpg',
  'assets/icons/login_icon_reference.jpg',
];

Future<GlobalKey> _mount(WidgetTester tester) async {
  tester.view.physicalSize = const Size(402, 874);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceFirstRunScreen(),
      ),
    ),
  );
  await tester.pump();
  await tester.runAsync(() async {
    for (final p in _images) {
      try {
        await precacheImage(AssetImage(p), tester.element(find.byType(MaterialApp)));
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });
  return key;
}

Future<void> _frame(WidgetTester tester, GlobalKey key) async {
  await tester.pump(_tick);
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_dir/frame_${_n.toString().padLeft(4, '0')}.png')
        .writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
  _n++;
}

Future<void> _hold(WidgetTester tester, GlobalKey key, int frames) async {
  for (var i = 0; i < frames; i++) {
    await _frame(tester, key);
  }
}

Future<void> _tap(WidgetTester tester, GlobalKey key, String label) async {
  await tester.tap(find.text(label).last);
  await tester.pump();
}

Future<void> _swipe(WidgetTester tester, GlobalKey key, int frames) async {
  final g = await tester.startGesture(const Offset(200, 380));
  for (var i = 0; i < frames; i++) {
    await g.moveBy(const Offset(30, 0));
    await _frame(tester, key);
  }
  await g.up();
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('record the first-run walkthrough', (t) async {
    Directory(_dir).createSync(recursive: true);
    for (final f in Directory(_dir).listSync()) {
      f.deleteSync();
    }
    _n = 0;

    final key = await _mount(t);
    await _hold(t, key, 24);

    // welcome -> slides
    await _tap(t, key, 'ابدأ');
    await _hold(t, key, 16);
    await _hold(t, key, 26);

    // three swipes through the four slides
    for (var i = 0; i < 3; i++) {
      await _swipe(t, key, 10);
      await _hold(t, key, 22);
    }

    // last slide -> language
    await _tap(t, key, 'متابعة');
    await _hold(t, key, 16);
    await _hold(t, key, 22);

    // language -> genres
    await _tap(t, key, 'متابعة');
    await _hold(t, key, 16);
    await _hold(t, key, 14);

    // pick two genres, then continue
    await _tap(t, key, 'أكشن');
    await _hold(t, key, 9);
    await _tap(t, key, 'رومانسي');
    await _hold(t, key, 12);
    await _tap(t, key, 'متابعة');
    await _hold(t, key, 16);
    await _hold(t, key, 26);

    // the system alert, then allow
    await _tap(t, key, 'تفعيل الإشعارات');
    await _hold(t, key, 14);
    await _hold(t, key, 22);
    await _tap(t, key, 'سماح');
    await _hold(t, key, 48);

    // the summary, then start
    await _hold(t, key, 42);
    await _tap(t, key, 'ابدأ المشاهدة');
    await _hold(t, key, 112);

    expect(_n, greaterThan(400));
    // ignore: avoid_print
    print('frames: $_n');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
