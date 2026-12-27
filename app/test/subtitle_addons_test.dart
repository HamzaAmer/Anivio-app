import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/subtitle_addons/subtitle_addons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _MemoryKv implements AddonKeyValueStore {
  final map = <String, String>{};
  @override
  Future<String?> getString(String key) async => map[key];
  @override
  Future<void> setString(String key, String value) async => map[key] = value;
  @override
  Future<void> remove(String key) async => map.remove(key);
}

const _manifest = {
  'id': 'org.example.subs',
  'name': 'Example Subs',
  'version': '1.2.3',
  'description': 'Subtitles for tests',
  'resources': ['subtitles'],
  'types': ['series', 'movie'],
  'idPrefixes': ['tt', 'kitsu:'],
};

// Response.bytes + utf8: http.Response(String) latin1-encodes and
// throws on Arabic fixture text.
http.Response _json(Object body, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(body)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// Routes manifest/subtitles/file requests for one fake addon host.
MockClient _addonHttp({
  Map<String, dynamic> manifest = _manifest,
  List<dynamic> subtitles = const [],
  Map<String, String> files = const {},
  List<String>? log,
  int manifestStatus = 200,
}) {
  return MockClient((req) async {
    log?.add(req.url.toString());
    final path = req.url.path;
    if (path.endsWith('/manifest.json')) {
      return _json(manifest, manifestStatus);
    }
    if (path.contains('/subtitles/')) {
      return _json({'subtitles': subtitles});
    }
    final file = files[req.url.toString()];
    if (file != null) return http.Response.bytes(utf8.encode(file), 200);
    return http.Response('not found', 404);
  });
}

SubtitleAddonEngine _engine(
  http.Client client, {
  CueTranslator translator = const UnavailableCueTranslator(),
  _MemoryKv? kv,
}) {
  return SubtitleAddonEngine(
    client: SubtitleAddonClient(client: client),
    store: SubtitleAddonStore(kv ?? _MemoryKv()),
    translator: translator,
  );
}

const _arSrt =
    '1\n00:00:01,000 --> 00:00:03,000\nمرحبا بالعالم\n\n'
    '2\n00:00:04,000 --> 00:00:06,000\nسطر ثانٍ\n';
const _enSrt =
    '1\n00:00:01,000 --> 00:00:03,000\nHello world\n\n'
    '2\n00:00:04,000 --> 00:00:06,000\nSecond line\n';

void main() {
  group('install link normalization', () {
    test('accepts manifest, bare host, config path, stremio://', () {
      expect(
        SubtitleAddonClient.normalizeManifestUrl(
          'https://subs.example.com/manifest.json',
        ),
        'https://subs.example.com/manifest.json',
      );
      expect(
        SubtitleAddonClient.normalizeManifestUrl('subs.example.com'),
        'https://subs.example.com/manifest.json',
      );
      expect(
        SubtitleAddonClient.normalizeManifestUrl(
          'https://subs.example.com/myconfig/',
        ),
        'https://subs.example.com/myconfig/manifest.json',
      );
      expect(
        SubtitleAddonClient.normalizeManifestUrl(
          'stremio://subs.example.com/manifest.json',
        ),
        'https://subs.example.com/manifest.json',
      );
    });

    test('rejects http and garbage with Arabic messages', () {
      expect(
        () => SubtitleAddonClient.normalizeManifestUrl(
          'http://subs.example.com/manifest.json',
        ),
        throwsA(
          isA<AddonInstallException>().having(
            (e) => e.failure,
            'failure',
            AddonInstallFailure.notHttps,
          ),
        ),
      );
      expect(
        () => SubtitleAddonClient.normalizeManifestUrl('  '),
        throwsA(isA<AddonInstallException>()),
      );
    });
  });

  group('manifest parse + validation', () {
    test('string resources inherit types/idPrefixes', () {
      final m = AddonManifest.tryParse(_manifest)!;
      expect(m.offersSubtitles, isTrue);
      expect(m.accepts('series', 'tt0903747:1:2'), isTrue);
      expect(m.accepts('series', 'kitsu:123:2'), isTrue);
      expect(m.accepts('series', 'mal:123:2'), isFalse);
      expect(m.accepts('channel', 'tt0903747'), isFalse);
    });

    test('object resources narrow types/idPrefixes', () {
      final m = AddonManifest.tryParse({
        ..._manifest,
        'resources': [
          {
            'name': 'subtitles',
            'types': ['series'],
            'idPrefixes': ['kitsu:'],
          },
          'catalog',
        ],
      })!;
      expect(m.accepts('series', 'kitsu:1:1'), isTrue);
      expect(m.accepts('movie', 'kitsu:1'), isFalse);
      expect(m.accepts('series', 'tt1:1:1'), isFalse);
    });

    test('missing fields are refused', () {
      expect(AddonManifest.tryParse({'id': 'x'}), isNull);
      expect(AddonManifest.tryParse('nope'), isNull);
    });

    test('install fetch refuses addon without subtitles resource', () async {
      final engine = _engine(
        _addonHttp(
          manifest: {
            ..._manifest,
            'resources': ['stream'],
          },
        ),
      );
      await expectLater(
        engine.previewInstall('https://subs.example.com/manifest.json'),
        throwsA(
          isA<AddonInstallException>().having(
            (e) => e.failure,
            'failure',
            AddonInstallFailure.noSubtitlesResource,
          ),
        ),
      );
    });

    test('install fetch refuses unreachable and oversize manifests', () async {
      final down = _engine(_addonHttp(manifestStatus: 500));
      await expectLater(
        down.previewInstall('https://subs.example.com/manifest.json'),
        throwsA(
          isA<AddonInstallException>().having(
            (e) => e.failure,
            'failure',
            AddonInstallFailure.unreachable,
          ),
        ),
      );
      final huge = _engine(
        MockClient(
          (req) async => http.Response(
            'x' * (SubtitleAddonClient.maxManifestBytes + 1),
            200,
          ),
        ),
      );
      await expectLater(
        huge.previewInstall('https://subs.example.com/manifest.json'),
        throwsA(
          isA<AddonInstallException>().having(
            (e) => e.failure,
            'failure',
            AddonInstallFailure.tooLarge,
          ),
        ),
      );
    });

    test('preview does not persist; install does, deduped by id', () async {
      final kv = _MemoryKv();
      final engine = _engine(_addonHttp(), kv: kv);
      final preview = await engine.previewInstall(
        'https://subs.example.com/manifest.json',
      );
      expect(preview.host, 'subs.example.com');
      expect(await engine.installed(), isEmpty);
      await engine.installPreviewed(preview);
      await engine.install('https://subs.example.com/manifest.json');
      final installed = await engine.installed();
      expect(installed, hasLength(1));
      expect(installed.single.id, 'org.example.subs');
      // A fresh engine over the same store sees the persisted addon.
      expect(await _engine(_addonHttp(), kv: kv).installed(), hasLength(1));
    });
  });

  group('store', () {
    test('corrupt data reads as empty; toggles persist', () async {
      final kv = _MemoryKv()..map['subtitle_addons_v1'] = '{broken';
      final store = SubtitleAddonStore(kv);
      expect(await store.load(), isEmpty);
      // Approved preview: auto-translate on by default.
      expect(await store.autoTranslateEnabled(), isTrue);
      await store.setAutoTranslateEnabled(false);
      expect(await store.autoTranslateEnabled(), isFalse);
    });
  });

  group('priority order', () {
    test('move swaps priority; restore undoes a removal in place', () async {
      final engine = _engine(_addonHttp());
      final a = await engine.previewInstall(
        'https://subs.example.com/manifest.json',
      );
      await engine.installPreviewed(a);
      final b = await SubtitleAddonClient(
        client: MockClient(
          (req) async => _json({..._manifest, 'id': 'org.example.two'}),
        ),
      ).fetchForInstall('https://two.example.com/manifest.json');
      await engine.installPreviewed(b);
      expect((await engine.installed()).map((e) => e.id), [
        'org.example.subs',
        'org.example.two',
      ]);
      final moved = await engine.move('org.example.two', -1);
      expect(moved.map((e) => e.id), ['org.example.two', 'org.example.subs']);
      // Out-of-range move is a no-op.
      expect(
        (await engine.move('org.example.two', -1)).first.id,
        'org.example.two',
      );
      final removed = moved[1];
      await engine.uninstall(removed.id);
      final restored = await engine.restore(removed, 1);
      expect(restored.map((e) => e.id), [
        'org.example.two',
        'org.example.subs',
      ]);
    });
  });

  group('subtitle file parsing', () {
    test('SRT', () {
      final cues = parseSubtitleFile(_arSrt);
      expect(cues, hasLength(2));
      expect(cues.first.text, 'مرحبا بالعالم');
      expect(cues.first.start, const Duration(seconds: 1));
      expect(cuesToSrt(cues), contains('00:00:04,000 --> 00:00:06,000'));
    });

    test('WebVTT with header, NOTE, tags, short timings', () {
      final cues = parseSubtitleFile(
        'WEBVTT\n\nNOTE a comment\n\n'
        '00:01.500 --> 00:03.000 align:center\n<i>Hello</i> there\n\n'
        'cue-2\n00:00:04.000 --> 00:00:05.000\nSecond\n',
      );
      expect(cues, hasLength(2));
      expect(cues.first.text, 'Hello there');
      expect(cues.first.start, const Duration(milliseconds: 1500));
    });

    test('ASS dialogue, long cue clamp, duplicate cues', () {
      final cues = parseSubtitleFile(
        '[Events]\n'
        'Format: Layer, Start, End, Style, Name, MarginL, MarginR, '
        'MarginV, Effect, Text\n'
        'Dialogue: 0,0:00:01.00,0:00:40.00,Default,,0,0,0,,'
        '{\\pos(10,10)}مذكرات الصيدلانية\n'
        'Dialogue: 0,0:00:05.00,0:00:07.00,Default,,0,0,0,,'
        'مرحبا\\Nبالعالم\n'
        'Dialogue: 0,0:00:05.00,0:00:07.00,Default,,0,0,0,,'
        'مرحبا\\Nبالعالم\n',
      );
      expect(cues, hasLength(2));
      expect(cues.first.end, const Duration(seconds: 11));
      expect(cues.last.text, 'مرحبا\nبالعالم');
    });

    test('windows-1256 Arabic decodes', () {
      // مرحبا in windows-1256 bytes.
      expect(decodeWindows1256([0xDF, 0xD0, 0xCC, 0xC7, 0xC6]), 'مرحبا');
    });

    test('entry dedupe ignores signed query strings', () {
      SubtitleEntry e(String url, String id) => SubtitleEntry(
        id: id,
        url: url,
        lang: 'ar',
        addonId: 'a',
        addonName: 'A',
      );
      expect(
        SubtitleAddonEngine.subtitleEntryKey(
          e('https://x.example/sub.srt?token=1', ''),
        ),
        SubtitleAddonEngine.subtitleEntryKey(
          e('https://x.example/sub.srt?token=2', ''),
        ),
      );
    });

    test('garbage is not a subtitle file', () {
      expect(parseSubtitleFile('<html><body>404</body></html>'), isEmpty);
      expect(parseSubtitleFile('{"subtitles":[]}'), isEmpty);
    });

    test('language normalization', () {
      expect(normalizeSubtitleLang('ara'), 'ar');
      expect(normalizeSubtitleLang('ar-EG'), 'ar');
      expect(normalizeSubtitleLang('eng'), 'en');
      expect(normalizeSubtitleLang('en_US'), 'en');
      expect(normalizeSubtitleLang('fr'), 'fr');
    });
  });

  group('query + engine selection', () {
    final query = SubtitleQuery.episode(
      episode: 2,
      season: 1,
      imdbId: 'tt0903747',
      anilistId: 42,
    );

    test('episode id forms', () {
      expect(query.candidateIds, ['tt0903747:1:2', 'anilist:42:2']);
    });

    test(
      'only declared id prefixes are asked; ar/en split, rest dropped',
      () async {
        final log = <String>[];
        final engine = _engine(
          _addonHttp(
            log: log,
            subtitles: [
              {
                'id': '1',
                'url': 'https://files.example.com/ar.srt',
                'lang': 'ara',
              },
              {
                'id': '2',
                'url': 'https://files.example.com/en.srt',
                'lang': 'eng',
              },
              {
                'id': '3',
                'url': 'https://files.example.com/fr.srt',
                'lang': 'fr',
              },
              {
                'id': '4',
                'url': 'http://files.example.com/x.srt',
                'lang': 'ar',
              },
            ],
          ),
        );
        await engine.install('https://subs.example.com/manifest.json');
        log.clear();
        final result = await engine.findSubtitles(query);
        expect(result.addonsAsked, 1);
        expect(result.arabic.map((e) => e.id), ['1']);
        expect(result.englishFallback.map((e) => e.id), ['2']);
        // IMDb id asked (encoded as one segment); anilist id never sent
        // because the addon did not declare that prefix.
        expect(log, hasLength(1));
        expect(
          log.single,
          contains('/subtitles/series/tt0903747%3A1%3A2.json'),
        );
      },
    );

    test('no matching id form asks nobody', () async {
      final engine = _engine(_addonHttp());
      await engine.install('https://subs.example.com/manifest.json');
      final result = await engine.findSubtitles(
        SubtitleQuery.episode(episode: 1, anilistId: 42),
      );
      expect(result.addonsAsked, 0);
      expect(result.hasArabic, isFalse);
    });

    test('disabled addon is skipped; failing addon is isolated', () async {
      final kv = _MemoryKv();
      final engine = _engine(
        MockClient((req) async {
          if (req.url.host == 'down.example.com') {
            return http.Response('err', 500);
          }
          if (req.url.path.endsWith('/manifest.json')) return _json(_manifest);
          return _json({
            'subtitles': [
              {
                'id': '1',
                'url': 'https://files.example.com/ar.srt',
                'lang': 'ar',
              },
            ],
          });
        }),
        kv: kv,
      );
      await engine.install('https://subs.example.com/manifest.json');
      // Second addon, same manifest id would dedupe; give it its own.
      final down = await SubtitleAddonClient(
        client: MockClient(
          (req) async => _json({..._manifest, 'id': 'org.example.down'}),
        ),
      ).fetchForInstall('https://down.example.com/manifest.json');
      await engine.installPreviewed(down);
      final result = await engine.findSubtitles(query);
      expect(result.addonsAsked, 2);
      expect(result.arabic, hasLength(1));

      await engine.setEnabled('org.example.subs', false);
      final after = await engine.findSubtitles(query);
      expect(after.arabic, isEmpty);
    });
  });

  group('arabicTrackFor', () {
    final query = SubtitleQuery.episode(
      episode: 2,
      season: 1,
      imdbId: 'tt0903747',
    );

    SubtitleAddonEngine engineWith(
      List<dynamic> subtitles,
      Map<String, String> files, {
      CueTranslator translator = const UnavailableCueTranslator(),
      List<String>? log,
    }) => _engine(
      _addonHttp(subtitles: subtitles, files: files, log: log),
      translator: translator,
    );

    test('arabic entry becomes an ar track; download is cached', () async {
      final log = <String>[];
      final engine = engineWith(
        [
          {'id': '1', 'url': 'https://files.example.com/ar.srt', 'lang': 'ar'},
        ],
        {'https://files.example.com/ar.srt': _arSrt},
        log: log,
      );
      await engine.install('https://subs.example.com/manifest.json');
      final track = await engine.arabicTrackFor(query, autoTranslate: false);
      expect(track!.lang, 'ar');
      expect(await track.loadSrt(), contains('مرحبا بالعالم'));
      final downloads = log
          .where((u) => u.contains('files.example.com'))
          .length;
      await track.loadSrt();
      expect(
        log.where((u) => u.contains('files.example.com')).length,
        downloads,
      );
    });

    test('declared arabic without Arabic script is refused', () async {
      final engine = engineWith(
        [
          {'id': '1', 'url': 'https://files.example.com/ar.srt', 'lang': 'ar'},
        ],
        {'https://files.example.com/ar.srt': _enSrt},
      );
      await engine.install('https://subs.example.com/manifest.json');
      final track = await engine.arabicTrackFor(query, autoTranslate: false);
      await expectLater(track!.loadSrt(), throwsFormatException);
    });

    test('english only + auto-translate off means no track', () async {
      final engine = engineWith(
        [
          {'id': '2', 'url': 'https://files.example.com/en.srt', 'lang': 'en'},
        ],
        {'https://files.example.com/en.srt': _enSrt},
      );
      await engine.install('https://subs.example.com/manifest.json');
      expect(await engine.arabicTrackFor(query, autoTranslate: false), isNull);
    });

    test(
      'english + auto-translate on yields Arabic SRT, never English',
      () async {
        final engine = engineWith(
          [
            {
              'id': '2',
              'url': 'https://files.example.com/en.srt',
              'lang': 'en',
            },
          ],
          {'https://files.example.com/en.srt': _enSrt},
          translator: _FakeTranslator(),
        );
        await engine.install('https://subs.example.com/manifest.json');
        final track = await engine.arabicTrackFor(query, autoTranslate: true);
        final srt = await track!.loadSrt();
        expect(srt, contains('ترجمة: Hello world'));
        expect(srt, contains('00:00:04,000 --> 00:00:06,000'));
      },
    );

    test(
      'translator unavailable fails honestly, no English fallback',
      () async {
        final engine = engineWith(
          [
            {
              'id': '2',
              'url': 'https://files.example.com/en.srt',
              'lang': 'en',
            },
          ],
          {'https://files.example.com/en.srt': _enSrt},
        );
        await engine.install('https://subs.example.com/manifest.json');
        final track = await engine.arabicTrackFor(query, autoTranslate: true);
        await expectLater(track!.loadSrt(), throwsFormatException);
      },
    );

    test('HTML download is refused', () async {
      final engine = engineWith(
        [
          {'id': '1', 'url': 'https://files.example.com/ar.srt', 'lang': 'ar'},
        ],
        {'https://files.example.com/ar.srt': '<html>blocked</html>'},
      );
      await engine.install('https://subs.example.com/manifest.json');
      final track = await engine.arabicTrackFor(query, autoTranslate: false);
      await expectLater(track!.loadSrt(), throwsFormatException);
    });
  });

  group('BackendCueTranslator', () {
    BackendCueTranslator translatorReturning(
      Object body, {
      int status = 200,
      List<String>? log,
    }) {
      final backend = BackendClient(
        ApiClient(
          client: MockClient((req) async {
            log?.add(req.url.path);
            expect(req.url.path, '/subtitles/translate');
            final sent = jsonDecode(req.body) as Map<String, dynamic>;
            expect(sent['anilist_id'], 42);
            expect(sent['episode'], 2);
            return _json(body, status);
          }),
        ),
        baseUrlOverride: 'https://backend.example.com',
      );
      return BackendCueTranslator(backend);
    }

    test('episode lines translate in order via the dedicated route', () async {
      final t = translatorReturning({
        'lines_ar': ['مرحبا بالعالم', 'سطر ثانٍ'],
        'source': 'translated',
      });
      expect(
        await t.translateCues(
          ['Hello world', 'Second line'],
          anilistId: 42,
          episode: 2,
        ),
        ['مرحبا بالعالم', 'سطر ثانٍ'],
      );
    });

    test(
      'count mismatch or backend 503 means unavailable, not a guess',
      () async {
        final short = translatorReturning({
          'lines_ar': ['مرحبا'],
        });
        expect(
          await short.translateCues(
            ['Hello', 'Second'],
            anilistId: 42,
            episode: 2,
          ),
          isNull,
        );
        final down = translatorReturning({
          'detail': 'translation routes unavailable',
        }, status: 503);
        expect(
          await down.translateCues(['Hello'], anilistId: 42, episode: 2),
          isNull,
        );
      },
    );
  });
}

class _FakeTranslator implements CueTranslator {
  @override
  Future<List<String>?> translateCues(
    List<String> englishCues, {
    int? anilistId,
    int? episode,
    String sourceLang = 'en',
  }) async => [for (final c in englishCues) 'ترجمة: $c'];
}
