// Frieren ep 1 regressions (device report 2026-12-14):
// (a) first open read "no Arabic translation yet", retries played;
// (b) playback then had no subtitles at all.
// Payloads mirror the live backend answers verified 2026-12-14:
// provider is always the umbrella 'arabic_backend', the real source
// is the anime-id prefix, no `hardsub` flag is sent, hardsub sources
// answer subtitles: [], and Anime4Up answers an Arabic VTT track.
import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/sources/arabic_first_stream_source.dart';
import 'package:anivio/data/title_match.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

http.Response _json(Object o, [int code = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(o)), code);

const _english = "Frieren: Beyond Journey's End";
const _romaji = 'Sousou no Frieren';

// Live search answer for the romaji title (season 2 + special included).
const _search = [
  {'id': 'animeify:xSousounoFrieren', 'title': 'Sousou no Frieren', 'provider': 'arabic_backend'},
  {'id': 'animerift:66882f', 'title': 'sousou no frieren', 'provider': 'arabic_backend'},
  {'id': 'anime4up:sousou-no-frieren-jfgt', 'title': 'Sousou no Frieren', 'provider': 'arabic_backend'},
  {'id': 'animecloud-legacy:1958', 'title': 'Sousou no Frieren', 'provider': 'arabic_backend'},
  {'id': 'animerift:675b89', 'title': 'sousou no frieren: ●● no mahou', 'provider': 'arabic_backend'},
  {'id': 'animeify:xSousounoFrieren2', 'title': 'Sousou no Frieren 2nd Season', 'provider': 'arabic_backend'},
];

Map<String, dynamic> _episode(String animeId) {
  switch (animeId.split(':').first) {
    case 'anime4up':
      return {
        'anime_id': animeId,
        'provider': 'arabic_backend',
        'sources': [
          {'quality': '1080p', 'url': 'https://cdn.example/frieren1080.m3u8', 'is_m3u8': true, 'headers': {}},
          {'quality': '720p', 'url': 'https://cdn.example/frieren720.m3u8', 'is_m3u8': true, 'headers': {}},
        ],
        'subtitles': [
          {'lang': 'ar', 'url': 'https://subs.example/frieren.vtt'},
        ],
      };
    case 'animerift':
      return {
        'anime_id': animeId,
        'provider': 'arabic_backend',
        'sources': [
          {'quality': '1080p', 'url': 'https://cdn.example/rift1080.mp4', 'is_m3u8': false, 'headers': {}},
        ],
        'subtitles': [],
      };
    default: // animeify + legacy serve the same MediaFire files
      return {
        'anime_id': animeId,
        'provider': 'arabic_backend',
        'sources': [
          {'quality': '1080p', 'url': 'https://download.example/frieren1080.mp4', 'is_m3u8': false, 'headers': {'Cookie': 's=1'}},
          {'quality': '720p', 'url': 'https://download.example/frieren720.mp4', 'is_m3u8': false, 'headers': {'Cookie': 's=1'}},
          {'quality': '480p', 'url': 'https://download.example/frieren480.mp4', 'is_m3u8': false, 'headers': {'Cookie': 's=1'}},
        ],
        'subtitles': [],
      };
  }
}

BackendClient _backend(
  Future<http.Response> Function(http.Request) handler,
) =>
    BackendClient(
      ApiClient(client: MockClient(handler)),
      baseUrlOverride: 'https://backend.test',
    );

BackendClient _frierenBackend({void Function(String q)? onSearch}) =>
    _backend((req) async {
      final p = req.url.path;
      if (p == '/anime/search') {
        onSearch?.call(req.url.queryParameters['q'] ?? '');
        return _json(_search);
      }
      if (p.endsWith('/episodes')) {
        final id = Uri.decodeComponent(p.split('/')[3]);
        return _json({
          'anime_id': id,
          'provider': 'arabic_backend',
          'episodes': [1, 2, 28],
        });
      }
      if (p.contains('/episode/')) {
        return _json(_episode(Uri.decodeComponent(p.split('/')[3])));
      }
      if (p.endsWith('/frieren.vtt')) {
        return http.Response.bytes(
            utf8.encode('WEBVTT\n\n00:01.000 --> 00:02.000\nفريرن\n'), 200);
      }
      return _json({}, 404);
    });

void main() {
  group('Frieren title matching', () {
    test('pooled live hits match by romaji, season 2 and special excluded', () {
      final hits = matchTitleHits(_search, [_english, _romaji]);
      expect(
        hits.map((h) => h.id),
        [
          'animeify:xSousounoFrieren',
          'animerift:66882f',
          'anime4up:sousou-no-frieren-jfgt',
          'animecloud-legacy:1958',
        ],
      );
    });

    test('English candidate alone cannot recognise the romaji listings', () {
      // This is the false "no Arabic" mechanism when the romaji (or a
      // synonym) variant is not passed: hits exist, none match.
      expect(matchTitleHits(_search, [_english]), isEmpty);
      expect(sameTitle(_english, _romaji), isFalse);
    });

    test('curly apostrophe and case do not break equality', () {
      expect(sameTitle('Frieren: Beyond Journey’s End', _english), isTrue);
      expect(sameTitle('sousou no frieren', _romaji), isTrue);
      expect(sameTitle(_romaji, 'Sousou no Frieren 2nd Season'), isFalse);
    });

    test('queries include the pre-subtitle head, candidates keep variants', () {
      expect(
        searchQueriesFor([_english, _romaji, '葬送のフリーレン']),
        [_english, 'Frieren', _romaji, '葬送のフリーレン'],
      );
      expect(
        titleCandidates(_english,
            altTitles: const [_romaji, _english, 'Frieren']),
        [_english, _romaji, 'Frieren'],
      );
    });
  });

  group('Frieren ep1 source filter (live shape)', () {
    test('default is hardsub MP4; Anime4Up keeps its Arabic VTT', () async {
      final s = ArabicFirstStreamSource(
        title: _english,
        altTitle: _romaji,
        backend: _frierenBackend(),
      );
      final eps = await s.episodes('154587');
      final streams = await s.streams(eps.first);
      // Never raw: every offered variant has Arabic evidence.
      expect(streams.every((v) => v.isArabic), isTrue);
      // Hardsub wins the default over the softsub HLS at equal tier —
      // the old umbrella-hardsub labelling played the Anime4Up video
      // with its track stripped.
      expect(streams.first.hardsub, isTrue);
      expect(streams.first.quality, '1080p');
      expect(streams.first.url, endsWith('.mp4'));
      final soft = streams.where((v) => v.provider == 'anime4up').toList();
      expect(soft, isNotEmpty);
      expect(soft.every((v) => !v.hardsub), isTrue);
      expect(soft.first.subtitles.single.lang, 'ar');
      expect(await soft.first.subtitles.single.loadSrt(), contains('فريرن'));
    });

    test('resolves through a synonym variant when romaji is absent', () async {
      final queries = <String>[];
      final s = ArabicFirstStreamSource(
        title: _english,
        altTitles: const ['葬送のフリーレン', _romaji],
        backend: _frierenBackend(onSearch: queries.add),
      );
      final eps = await s.episodes('154587');
      expect(eps.first.number, 1);
      // Pooled phase-1 hits are matched against every candidate,
      // including the romaji synonym, so resolution succeeds.
      expect(queries, containsAll([_english, 'Frieren']));
    });

    test('softsub without an Arabic track is dropped, never played raw',
        () async {
      for (final subtitles in [
        const [],
        const [
          {'lang': 'en', 'url': 'https://subs.example/en.vtt'},
        ],
      ]) {
        final backend = _backend((req) async {
          final p = req.url.path;
          if (p == '/anime/search') {
            return _json([
              {'id': 'anime4up:x', 'title': _romaji, 'provider': 'arabic_backend'},
            ]);
          }
          if (p.endsWith('/episodes')) {
            return _json({'anime_id': 'anime4up:x', 'provider': 'arabic_backend', 'episodes': [1]});
          }
          return _json({
            'anime_id': 'anime4up:x',
            'provider': 'arabic_backend',
            'sources': [
              {'quality': '720p', 'url': 'https://cdn.example/raw.m3u8', 'is_m3u8': true, 'headers': {}},
            ],
            'subtitles': subtitles,
          });
        });
        final s = ArabicFirstStreamSource(
            title: _english, altTitle: _romaji, backend: backend);
        final eps = await s.episodes('1');
        expect(s.streams(eps.first), throwsA(isA<NoArabicSourceException>()));
      }
    });

    test('unknown umbrella source with no track has no Arabic evidence',
        () async {
      final backend = _backend((req) async {
        final p = req.url.path;
        if (p == '/anime/search') {
          return _json([
            {'id': 'mystery', 'title': _romaji, 'provider': 'arabic_backend'},
          ]);
        }
        if (p.endsWith('/episodes')) {
          return _json({'anime_id': 'mystery', 'provider': 'arabic_backend', 'episodes': [1]});
        }
        return _json({
          'anime_id': 'mystery',
          'provider': 'arabic_backend',
          'sources': [
            {'quality': '720p', 'url': 'https://cdn.example/raw.mp4', 'is_m3u8': false, 'headers': {}},
          ],
          'subtitles': [],
        });
      });
      final s = ArabicFirstStreamSource(
          title: _english, altTitle: _romaji, backend: backend);
      final eps = await s.episodes('1');
      expect(s.streams(eps.first), throwsA(isA<NoArabicSourceException>()));
    });

    test('explicit hardsub flag is kept as Arabic evidence', () async {
      final backend = _backend((req) async {
        final p = req.url.path;
        if (p == '/anime/search') {
          return _json([
            {'id': 'mystery', 'title': _romaji, 'provider': 'arabic_backend'},
          ]);
        }
        if (p.endsWith('/episodes')) {
          return _json({'anime_id': 'mystery', 'provider': 'arabic_backend', 'episodes': [1]});
        }
        return _json({
          'anime_id': 'mystery',
          'provider': 'arabic_backend',
          'hardsub': true,
          'sources': [
            {'quality': '720p', 'url': 'https://cdn.example/hard.mp4', 'is_m3u8': false, 'headers': {}},
          ],
          'subtitles': [],
        });
      });
      final s = ArabicFirstStreamSource(
          title: _english, altTitle: _romaji, backend: backend);
      final eps = await s.episodes('1');
      final streams = await s.streams(eps.first);
      expect(streams.single.hardsub, isTrue);
    });
  });

  group('Frieren first-open failover', () {
    test('first matched source 404 fails over to the next match', () async {
      var episodeCalls = 0;
      final backend = _backend((req) async {
        final p = req.url.path;
        if (p == '/anime/search') return _json(_search);
        if (p.endsWith('/episodes')) {
          episodeCalls++;
          if (episodeCalls == 1) return _json({'detail': 'gone'}, 404);
          final id = Uri.decodeComponent(p.split('/')[3]);
          return _json({
            'anime_id': id,
            'provider': 'arabic_backend',
            'episodes': [1, 28],
          });
        }
        return _json({}, 404);
      });
      final s = ArabicFirstStreamSource(
          title: _english, altTitle: _romaji, backend: backend);
      expect((await s.episodes('154587')).first.number, 1);
    });

    test('matched-but-failed first pass retries once before unavailable',
        () async {
      var round = 0;
      final backend = _backend((req) async {
        final p = req.url.path;
        if (p == '/anime/search') {
          // Count resolution rounds by the English query.
          if (req.url.queryParameters['q'] == _english) round++;
          return _json(_search);
        }
        if (p.endsWith('/episodes')) {
          if (round <= 1) return _json({'detail': 'flaky'}, 404);
          final id = Uri.decodeComponent(p.split('/')[3]);
          return _json({
            'anime_id': id,
            'provider': 'arabic_backend',
            'episodes': [1, 28],
          });
        }
        return _json({}, 404);
      });
      final s = ArabicFirstStreamSource(
          title: _english, altTitle: _romaji, backend: backend);
      expect((await s.episodes('154587')).first.number, 1);
      expect(round, greaterThanOrEqualTo(2));
    });
  });

  group('player subtitle-load failover', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      Prefs.skipIntro = true;
      Prefs.autoplayNext = false;
      Prefs.dataSaver = false;
    });

    Future<FakePlayerBackend> pump(
      WidgetTester t,
      List<PlayableStream> variants,
    ) async {
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final backend = _LoadingFakeBackend();
      await t.pumpWidget(
        MaterialApp(
          home: ReferencePlayerScreen(
            args: const PlayerArgs(mediaId: 154587, title: _english, episode: 1),
            onBack: () {},
            source: FakeStreamSource()..variants = variants,
            backend: backend,
            comments: FakeCommentsSource()..signedIn = false,
          ),
        ),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      // Approved pre-play flow: nothing opens until «مشاهدة».
      await t.tap(find.byKey(const ValueKey('watchButton')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      return backend;
    }

    testWidgets('Arabic track load failure fails over, never plays raw',
        (t) async {
      final broken = SubtitleTrack(
        lang: 'ar',
        label: 'العربية',
        loadSrt: () async => throw Exception('vtt fetch failed'),
      );
      final backend = await pump(t, [
        fakeVariant('720p',
            url: 'https://cdn.example/soft.m3u8',
            hardsub: false,
            isM3u8: true,
            subtitles: [broken]),
        fakeVariant('480p', url: 'https://cdn.example/working.mp4', hardsub: false,
            subtitles: [SubtitleTrack(lang: 'ar', label: 'العربية',
              loadSrt: () async => '1\n00:00:00,000 --> 00:00:02,000\nمرحبا')]),
      ]);
      expect(
        backend.opened.map((v) => v.url),
        ['https://cdn.example/soft.m3u8', 'https://cdn.example/working.mp4'],
      );
      expect(find.byKey(const ValueKey('playerError')), findsNothing);
    });

    testWidgets('no variant can attach Arabic: honest error, not raw',
        (t) async {
      final broken = SubtitleTrack(
        lang: 'ar',
        label: 'العربية',
        loadSrt: () async => throw Exception('vtt fetch failed'),
      );
      await pump(t, [
        fakeVariant('1080p',
            url: 'https://cdn.example/soft.m3u8',
            hardsub: false,
            isM3u8: true,
            subtitles: [broken]),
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
