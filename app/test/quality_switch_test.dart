// Quality switch regression (2026-12-29, Hamza's iPhone): changing
// quality showed «انقطع الاتصال» at 0:00. mpv reports the new
// stream's failure asynchronously, after open() returned, so the
// switch declared success, the generic fallback then excluded the
// previously-working copy (already "tried") and exhausted every
// variant, losing the position. A failed switch must revert to the
// previous quality at the same position, with no error screen.
import 'dart:async';

import 'package:anivio/data/prefs.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

/// Engine whose open() succeeds, then fails a beat later — exactly
/// how mpv surfaces a dead segment host.
class _AsyncFailBackend extends FakePlayerBackend {
  final Set<String> asyncFailUrls = {};

  @override
  Future<void> open(PlayableStream s) async {
    await super.open(s);
    if (asyncFailUrls.contains(s.url)) {
      Timer(const Duration(milliseconds: 30), () => this.fail('segment 403'));
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Prefs.skipIntro = false;
    Prefs.autoplayNext = false;
    Prefs.dataSaver = false;
    Prefs.defaultQuality = 'auto';
  });

  Future<_AsyncFailBackend> pumpPlayer(WidgetTester t) async {
    t.view.physicalSize = const Size(874, 402);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final source = FakeStreamSource()
      ..variants = [fakeVariant('720p'), fakeVariant('480p')];
    final backend = _AsyncFailBackend()
      ..asyncFailUrls.add('https://cdn.example/480p.mp4');
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferencePlayerScreen(
          args: const PlayerArgs(mediaId: 9902, title: 'Test Show', episode: 1),
          onBack: () {},
          source: source,
          backend: backend,
          comments: FakeCommentsSource()..signedIn = false,
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    if (find.byKey(const ValueKey('watchButton')).evaluate().isNotEmpty) {
      await t.tap(find.byKey(const ValueKey('watchButton')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(backend.opened.map((v) => v.quality), ['720p']);
    backend.setPosition(const Duration(minutes: 5));
    await t.pump();
    return backend;
  }

  Future<void> switchTo480(
    WidgetTester t,
    _AsyncFailBackend backend, {
    required bool expectPlaying,
  }) async {
    await t.tap(find.byKey(const ValueKey('gearButton')));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(find.byKey(const ValueKey('gearQuality')));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('quality480p')));
    // Let the async engine error land and the revert complete.
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    expect(find.byKey(const ValueKey('playerError')), findsNothing);
    expect(backend.opened.map((v) => v.quality).toList(), [
      '720p',
      '480p',
      '720p',
    ]);
    expect(backend.position, const Duration(minutes: 5));
    expect(backend.playing, expectPlaying);
    expect(backend.error, isNull);
  }

  testWidgets('async failure after quality switch reverts at same position', (
    t,
  ) async {
    final backend = await pumpPlayer(t);
    await switchTo480(t, backend, expectPlaying: true);
  });

  testWidgets('failed switch while paused reverts paused at same position', (
    t,
  ) async {
    final backend = await pumpPlayer(t);
    await backend.pause();
    await t.pump();
    await switchTo480(t, backend, expectPlaying: false);
  });
}
