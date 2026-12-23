// Approved watch-loading preview (2026-12-23) in the player gate:
// canonical sakura rotating in the button, real stages
// (نجهز الحلقة / نلقى النسخة العربية / نبدأ التشغيل), honest elapsed
// seconds, reassurance at 5s/8s, cancel, auto-play on arrival.
// Playback fallback: IP-bound variants demoted below playable, next
// variant/source on failure, one fresh re-resolution (other hits)
// before the honest «انقطع الاتصال». Fakes only.
import 'dart:async';

import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/sources/arabic_first_stream_source.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

/// Source with gated answers, so a test can hold resolution at each
/// real stage, and queued stream answers for the fresh re-resolution.
class _QueuedSource implements StreamSource {
  Completer<List<Episode>>? episodesGate;
  Completer<List<PlayableStream>>? streamsGate;
  final List<List<PlayableStream>> answers = [];
  int streamsCalls = 0;

  @override
  Future<List<Episode>> episodes(String animeId) =>
      episodesGate?.future ?? Future.value([Episode(id: 'fake|1', number: 1)]);

  @override
  Future<List<PlayableStream>> streams(Episode episode) {
    streamsCalls++;
    final gate = streamsGate;
    if (gate != null) return gate.future;
    return Future.value(answers.removeAt(0));
  }
}

class _GatedBackend extends FakePlayerBackend {
  Completer<void>? openGate;

  @override
  Future<void> open(PlayableStream s) async {
    final gate = openGate;
    if (gate != null) await gate.future;
    await super.open(s);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Prefs.skipIntro = false;
    Prefs.autoplayNext = false;
    Prefs.dataSaver = false;
  });

  Future<(_QueuedSource, _GatedBackend)> pump(
    WidgetTester t,
    _QueuedSource source,
    _GatedBackend backend,
  ) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: ReferencePlayerScreen(
          args: const PlayerArgs(mediaId: 9903, title: 'Test Show', episode: 1),
          onBack: () {},
          source: source,
          backend: backend,
          comments: FakeCommentsSource()..signedIn = false,
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    return (source, backend);
  }

  String stageLabel(WidgetTester t) =>
      t.widget<Text>(find.byKey(const ValueKey('watchStageLabel'))).data!;
  String hint(WidgetTester t) =>
      t.widget<Text>(find.byKey(const ValueKey('watchHint'))).data!;
  Finder elapsed(String secs) => find.descendant(
    of: find.byKey(const ValueKey('watchElapsed')),
    matching: find.text(secs),
  );

  testWidgets(
    'queued tap: real stages, honest seconds, 5s/8s reassurance, auto-play',
    (t) async {
      final source = _QueuedSource()
        ..episodesGate = Completer<List<Episode>>()
        ..streamsGate = Completer<List<PlayableStream>>();
      final backend = _GatedBackend();
      await pump(t, source, backend);

      // Button is live while still resolving; tap queues the watch.
      await t.tap(find.byKey(const ValueKey('watchButton')));
      await t.pump();
      expect(stageLabel(t), 'نجهز الحلقة…');
      expect(find.byKey(const ValueKey('watchStages')), findsOneWidget);
      expect(find.text('نلقى النسخة العربية'), findsOneWidget);
      expect(find.text('نبدأ التشغيل'), findsOneWidget);
      expect(find.byKey(const ValueKey('watchCancel')), findsOneWidget);
      expect(elapsed('0'), findsOneWidget);
      expect(hint(t), 'مرّت أقل من ثانية من التجهيز.');
      expect(backend.opened, isEmpty);

      // Episode known, Arabic variants still resolving: stage two.
      source.episodesGate!.complete([Episode(id: 'fake|1', number: 1)]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(stageLabel(t), 'نلقى النسخة العربية…');

      await t.pump(const Duration(seconds: 5));
      expect(elapsed('5'), findsOneWidget);
      expect(hint(t), 'ما زلنا نجهزوا فيها — النسخة العربية تستاهل الانتظار.');

      await t.pump(const Duration(seconds: 3));
      expect(elapsed('8'), findsOneWidget);
      expect(hint(t), 'قريب تجهز، خليك معانا.');

      // Arrival starts playback by itself, no second tap.
      source.streamsGate!.complete([fakeVariant('720p')]);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(backend.opened.single.quality, '720p');
      expect(backend.playing, isTrue);
      expect(find.byKey(const ValueKey('watchStages')), findsNothing);
    },
  );

  testWidgets('cancel while queued: no auto-play when it arrives', (t) async {
    final source = _QueuedSource()
      ..streamsGate = Completer<List<PlayableStream>>();
    final backend = _GatedBackend();
    await pump(t, source, backend);

    await t.tap(find.byKey(const ValueKey('watchButton')));
    await t.pump();
    expect(stageLabel(t), 'نلقى النسخة العربية…');

    await t.tap(find.byKey(const ValueKey('watchCancel')));
    await t.pump();
    expect(find.byKey(const ValueKey('watchStages')), findsNothing);
    expect(find.text('مشاهدة'), findsOneWidget);
    expect(hint(t), 'تم الإلغاء — الحلقة ما بدتش. اضغط شاهد لما تبي تبدأ.');

    source.streamsGate!.complete([fakeVariant('720p')]);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(backend.opened, isEmpty);

    // The gate is live again: a fresh tap plays.
    await t.tap(find.byKey(const ValueKey('watchButton')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(backend.opened.single.quality, '720p');
  });

  testWidgets('cancel while opening: gate back, nothing plays', (t) async {
    final source = _QueuedSource()..answers.add([fakeVariant('720p')]);
    final backend = _GatedBackend()..openGate = Completer<void>();
    await pump(t, source, backend);

    await t.tap(find.byKey(const ValueKey('watchButton')));
    await t.pump();
    expect(stageLabel(t), 'نبدأ التشغيل…');
    expect(find.byKey(const ValueKey('watchCancel')), findsOneWidget);

    await t.tap(find.byKey(const ValueKey('watchCancel')));
    await t.pump();
    expect(find.text('مشاهدة'), findsOneWidget);
    expect(hint(t), 'تم الإلغاء — الحلقة ما بدتش. اضغط شاهد لما تبي تبدأ.');

    backend.openGate!.complete();
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(backend.opened, hasLength(1)); // the in-flight open landed…
    expect(backend.playing, isFalse); // …and was paused, never played
    expect(find.text('انقطع الاتصال'), findsNothing);
    expect(find.text('مشاهدة'), findsOneWidget);
  });

  testWidgets(
    'fallback: playable first, IP-bound next, fresh re-resolve last',
    (t) async {
      final bound = fakeVariant(
        '720p',
        url: 'https://cdn.example/bound720.mp4',
        ipBound: true,
      );
      final free480 = fakeVariant(
        '480p',
        url: 'https://cdn.example/free480.mp4',
      );
      final fresh720 = fakeVariant(
        '720p',
        url: 'https://cdn.example/fresh720.mp4',
      );
      final source = _QueuedSource()
        ..answers.addAll([
          [bound, free480],
          [fresh720, bound, free480],
        ]);
      final backend = _GatedBackend()
        ..failUrls.addAll([bound.url, free480.url]);
      await pump(t, source, backend);

      await t.tap(find.byKey(const ValueKey('watchButton')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));

      // Default demoted the bound 720p below the playable 480p; both
      // failed, then one fresh resolution (other hits) played.
      expect(backend.opened.map((v) => v.url), [
        free480.url,
        bound.url,
        fresh720.url,
      ]);
      expect(source.streamsCalls, 2); // initial + exactly one fresh
      expect(backend.playing, isTrue);
      expect(find.text('انقطع الاتصال'), findsNothing);
    },
  );

  testWidgets('all copies fail + fresh same: honest انقطع الاتصال', (t) async {
    final a = fakeVariant('720p', url: 'https://cdn.example/a720.mp4');
    final b = fakeVariant('480p', url: 'https://cdn.example/b480.mp4');
    final source = _QueuedSource()
      ..answers.addAll([
        [a, b],
        [a, b],
      ]);
    final backend = _GatedBackend()..failUrls.addAll([a.url, b.url]);
    await pump(t, source, backend);

    await t.tap(find.byKey(const ValueKey('watchButton')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));

    expect(backend.opened.map((v) => v.url), [a.url, b.url]);
    expect(source.streamsCalls, 2); // one fresh re-resolve, no loop
    expect(find.text('انقطع الاتصال'), findsOneWidget);
  });

  test('IP-bound demotion: default, Arabic sort, download pick', () {
    final bound = fakeVariant(
      '1080p',
      url: 'https://cdn.example/bound1080.mp4',
      ipBound: true,
    );
    final free = fakeVariant('480p', url: 'https://cdn.example/free480.mp4');
    // Even the user's preferred tier does not promote a bound copy.
    expect(
      playerDefaultVariant(
        [bound, free],
        dataSaver: false,
        preferredQuality: '1080p',
      ),
      same(free),
    );
    expect(
      ArabicFirstStreamSource.sortArabicFirst([bound, free]).first,
      same(free),
    );
    expect(
      playerDownloadVariant([bound, free], wantQuality: '1080p'),
      same(free),
    );
    // Bound-only still plays/downloads: last resort, not dropped.
    expect(playerDefaultVariant([bound], dataSaver: false), same(bound));
  });
}
