// Subtitle addons wired: Settings → Player section (approved
// preview anivio-subtitle-addons-preview) and the player's Arabic
// fallback through installed addons. Arabic only is ever shown.
import 'dart:convert';

import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/subtitle_addons/subtitle_addons.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/playback_quality_reference.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

class _MemoryKv implements AddonKeyValueStore {
  final map = <String, String>{};
  @override
  Future<String?> getString(String key) async => map[key];
  @override
  Future<void> setString(String key, String value) async => map[key] = value;
  @override
  Future<void> remove(String key) async => map.remove(key);
}

http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _arSrt =
    '1\n00:00:01,000 --> 00:00:03,000\nمرحبا بالعالم\n\n'
    '2\n00:00:04,000 --> 00:00:06,000\nسطر ثانٍ\n';

/// Fake addon host: manifest for any host, Arabic file for any
/// subtitles query. Manifest name/id derive from the host so the
/// recommended rows and pasted links install as distinct addons.
MockClient _addonHttp() => MockClient((req) async {
  final path = req.url.path;
  if (path.endsWith('/manifest.json')) {
    return _json({
      'id': 'org.example.${req.url.host.split('.').first}',
      'name': req.url.host.split('.').first,
      'version': '1.0.0',
      'resources': ['subtitles'],
      'types': ['series', 'movie'],
      'idPrefixes': ['tt', 'kitsu:', 'anilist:'],
    });
  }
  if (path.contains('/subtitles/')) {
    return _json({
      'subtitles': [
        {'id': '1', 'url': 'https://files.example.com/ar.srt', 'lang': 'ar'},
      ],
    });
  }
  if (req.url.host == 'files.example.com') {
    return http.Response.bytes(utf8.encode(_arSrt), 200);
  }
  return http.Response('not found', 404);
});

SubtitleAddonEngine _engine() => SubtitleAddonEngine(
  client: SubtitleAddonClient(client: _addonHttp()),
  store: SubtitleAddonStore(_MemoryKv()),
);

Future<void> _pumpSettings(WidgetTester t, SubtitleAddonEngine engine) async {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      home: ReferencePlaybackQualityScreen(
        onBack: () {},
        subtitleEngine: engine,
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
}

/// Lets real async work (mock HTTP streams) complete outside the
/// fake-async zone, then rebuilds.
Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
}

Future<void> _scrollTo(WidgetTester t, Finder f) async {
  await t.scrollUntilVisible(
    f,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await Scrollable.ensureVisible(t.element(f), alignment: 0.4);
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Prefs.skipIntro = false;
  });

  group('settings section', () {
    testWidgets('preview section renders; existing options stay', (t) async {
      await _pumpSettings(t, _engine());
      // Existing subtitle options untouched.
      expect(find.text('إظهار الترجمة'), findsOneWidget);
      expect(find.text('حجم خط الترجمة'), findsOneWidget);
      await _scrollTo(t, find.text('إضافات الترجمة'));
      expect(find.text('جديد'), findsOneWidget);
      expect(find.text('ترجمة عربية'), findsOneWidget);
      expect(find.text('إضافات موصى بها'), findsOneWidget);
      expect(find.text('OpenSubtitles'), findsOneWidget);
      expect(find.text('ترجمة عربية فقط'), findsWidgets);
      await _scrollTo(t, find.text('ما فيش إضافات'));
      expect(find.text('الترجمة الآلية للعربية'), findsOneWidget);
      await _scrollTo(t, find.text('الإضافة ترجّع ترجمات بس'));
      expect(find.textContaining('ما تنفّذش أي كود'), findsOneWidget);
    });

    testWidgets('recommended: choose, review sheet, install', (t) async {
      final engine = _engine();
      await _pumpSettings(t, engine);
      await _scrollTo(t, find.text('اختيار').first);
      await t.tap(find.text('اختيار').first);
      await _settle(t);
      // Review sheet before anything is installed.
      expect(find.text('لغة الترجمة'), findsOneWidget);
      expect(find.text('العربية فقط'), findsOneWidget);
      expect(await engine.installed(), isEmpty);
      await t.tap(find.text('تثبيت الإضافة'));
      // Install rides the sheet's slide-out: the dialog result (and
      // the install itself) lands only once the exit spring
      // settles, so step time instead of one 300ms jump (a single
      // pump mounts the spring at t=0).
      await t.pump();
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(await engine.installed(), hasLength(1));
      expect(find.text('مثبّتة'), findsOneWidget);
      await t.pump(const Duration(seconds: 20)); // toast timer
    });

    testWidgets('add by URL, duplicate refused, delete with undo', (t) async {
      final engine = _engine();
      await _pumpSettings(t, engine);
      await _scrollTo(t, find.byType(TextField));
      await t.enterText(
        find.byType(TextField),
        'https://subs.example.com/manifest.json',
      );
      await t.tap(find.text('إضافة'));
      await _settle(t);
      expect(await engine.installed(), hasLength(1));
      expect(find.textContaining('انضافت «subs»'), findsWidgets);

      await t.pump(const Duration(seconds: 20)); // toast expires
      // Same link again: honest duplicate message, still one addon.
      await t.enterText(
        find.byType(TextField),
        'https://subs.example.com/manifest.json',
      );
      await _scrollTo(t, find.text('إضافة'));
      await t.tap(find.text('إضافة'));
      await _settle(t);
      expect(find.text('الإضافة هذي موجودة عندك من قبل.'), findsOneWidget);
      expect(await engine.installed(), hasLength(1));

      // Delete, then undo from the toast.
      await _scrollTo(t, find.text('https://subs.example.com/manifest.json').last);
      await t.tap(find.bySemanticsLabel('حذف الإضافة'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(await engine.installed(), isEmpty);
      expect(find.text('تراجع'), findsOneWidget);
      await t.tap(find.text('تراجع'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(await engine.installed(), hasLength(1));
      await t.pump(const Duration(seconds: 5));
    });

    testWidgets('bad URL is refused in plain Arabic', (t) async {
      final engine = _engine();
      await _pumpSettings(t, engine);
      await _scrollTo(t, find.byType(TextField));
      await t.enterText(find.byType(TextField), 'مش رابط');
      await t.tap(find.text('إضافة'));
      await t.pump();
      expect(find.textContaining('الرابط مش صحيح'), findsOneWidget);
      expect(await engine.installed(), isEmpty);
    });
  });

  group('player addon fallback', () {
    Future<FakePlayerBackend> pumpPlayer(
      WidgetTester t,
      SubtitleAddonEngine engine,
      List<PlayableStream> variants,
    ) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final backend = _LoadingFakeBackend();
      await t.pumpWidget(
        MaterialApp(
          home: ReferencePlayerScreen(
            args: const PlayerArgs(
              mediaId: 154587,
              title: 'Some Anime',
              episode: 1,
            ),
            onBack: () {},
            source: FakeStreamSource()..variants = variants,
            backend: backend,
            comments: FakeCommentsSource()..signedIn = false,
            subtitleEngine: engine,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await t.tap(find.byKey(const ValueKey('watchButton')));
      await _settle(t);
      // Backend id-mapping fails in tests (mock HTTP 400) and
      // retries once after 2s; elapse it, then let the addon
      // query streams complete.
      await t.pump(const Duration(seconds: 20));
      await _settle(t);
      await _settle(t);
      return backend;
    }

    testWidgets('no Arabic track on variant: addon Arabic attaches', (t) async {
      final engine = _engine();
      await t.runAsync(
        () => engine.install('https://subs.example.com/manifest.json'),
      );
      final backend = await pumpPlayer(t, engine, [
        fakeVariant(
          '1080p',
          url: 'https://cdn.example/soft.m3u8',
          hardsub: false,
          isM3u8: true,
          subtitles: const [],
        ),
      ]);
      expect(find.byKey(const ValueKey('playerError')), findsNothing);
      final attached = backend.subtitlesSet.whereType<SubtitleTrack>();
      expect(attached, isNotEmpty);
      expect(attached.last.lang, 'ar');
      expect(await attached.last.loadSrt(), contains('مرحبا بالعالم'));
    });

    testWidgets('no addons installed: honest error, never raw', (t) async {
      await pumpPlayer(t, _engine(), [
        fakeVariant(
          '1080p',
          url: 'https://cdn.example/soft.m3u8',
          hardsub: false,
          isM3u8: true,
          subtitles: const [],
        ),
      ]);
      expect(find.byKey(const ValueKey('playerError')), findsOneWidget);
    });
  });
}

/// Fake engine that actually loads the track, like media_kit does.
class _LoadingFakeBackend extends FakePlayerBackend {
  @override
  Future<void> setSubtitle(SubtitleTrack? t) async {
    if (t != null) await t.loadSrt();
    await super.setSubtitle(t);
  }
}
