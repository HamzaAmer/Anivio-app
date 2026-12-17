// Capture harness: the search screen, every state, at the authoritative
// viewport (402x874, the reference's own width).
//   flutter test tool/capture/search_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/screens/search_reference.dart';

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
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}

const _posters = [
  'assets/discover/onepiece.jpg',
  'assets/discover/demon.jpg',
  'assets/discover/jjk.jpg',
  'assets/discover/aot.jpg',
  'assets/discover/chainsaw.jpg',
  'assets/discover/solo.jpg',
  'assets/discover/frieren.jpg',
  'assets/discover/spy.jpg',
];

Future<void> _precache(WidgetTester tester) async {
  await tester.runAsync(() async {
    for (final p in _posters) {
      try {
        await precacheImage(
          AssetImage(p),
          tester.element(find.byType(MaterialApp)),
        );
      } catch (_) {}
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  });
}

Future<void> _shoot(WidgetTester tester, GlobalKey key, String out) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 700));
  await tester.pump(const Duration(milliseconds: 400));
  final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

Future<GlobalKey> _mount(
  WidgetTester tester, {
  required SearchScreenState state,
  String query = '',
  Size size = const Size(402, 874),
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
        home: ReferenceSearchScreen(initialState: state, initialQuery: query),
      ),
    ),
  );
  await tester.pump();
  await _precache(tester);
  return key;
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture idle', (t) async {
    final key = await _mount(t, state: SearchScreenState.idle);
    await _shoot(t, key, '/downloads/search-idle-flutter-402.png');
  });

  testWidgets('capture idle full height', (t) async {
    final key = await _mount(t, state: SearchScreenState.idle, size: const Size(402, 1400));
    await _shoot(t, key, '/downloads/search-idle-flutter-full.png');
  });

  testWidgets('capture suggestions', (t) async {
    final key = await _mount(
      t,
      state: SearchScreenState.suggesting,
      query: 'Frieren',
    );
    await _shoot(t, key, '/downloads/search-suggest-flutter-402.png');
  });

  testWidgets('capture results', (t) async {
    final key = await _mount(
      t,
      state: SearchScreenState.results,
      query: 'Jujutsu Kaisen',
    );
    await _shoot(t, key, '/downloads/search-results-flutter-402.png');
  });

  testWidgets('capture results full height', (t) async {
    final key = await _mount(
      t,
      state: SearchScreenState.results,
      query: 'a',
      size: const Size(402, 1400),
    );
    await _shoot(t, key, '/downloads/search-results-flutter-full.png');
  });

  testWidgets('capture loading', (t) async {
    final key = await _mount(
      t,
      state: SearchScreenState.loading,
      query: 'Jujutsu Kaisen',
    );
    await _shoot(t, key, '/downloads/search-loading-flutter-402.png');
  });

  testWidgets('capture empty', (t) async {
    final key = await _mount(
      t,
      state: SearchScreenState.empty,
      query: 'naruto',
    );
    await _shoot(t, key, '/downloads/search-empty-flutter-402.png');
  });

  testWidgets('capture the sheet', (t) async {
    final key = await _mount(t, state: SearchScreenState.idle);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Demon Slayer').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await _shoot(t, key, '/downloads/search-sheet-flutter-402.png');
  });

  testWidgets('capture the voice overlay', (t) async {
    final key = await _mount(t, state: SearchScreenState.idle);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byWidgetPredicate((w) => w is AnivioIcon && w.name == 'mic').first);
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await _shoot(t, key, '/downloads/search-voice-flutter-402.png');
  });
}
