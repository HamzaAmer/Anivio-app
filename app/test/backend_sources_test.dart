import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/sources/arabic_first_stream_source.dart';
import 'package:anivio/data/sources/backend_chapter_source.dart';
import 'package:anivio/data/sources/mangadex_source.dart';
import 'package:anivio/data/title_match.dart' show TitleHit;
import 'package:anivio/player/backend_stream_source.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _mangaSearch = [
  {
    'id': 'dex-1',
    'title': 'Solo Leveling',
    'provider': 'mangadex',
    'cover': 'http://x/c.jpg',
  },
  {
    'id': 'ar-1',
    'title': 'Other Title',
    'provider': 'arabic_scrape',
    'cover': null,
  },
];

const _mangaChapters = {
  'manga_id': 'dex-1',
  'provider': 'arabic_scrape',
  'requested_provider': 'mangadex',
  'fallback': true,
  'lang': 'ar',
  'chapters': [
    {'id': 'ch-1', 'chapter_number': '1', 'title': 'Chapter 1'},
    {'id': 'ch-2', 'chapter_number': '2', 'title': 'Chapter 2'},
  ],
};

const _mangaChaptersEn = {
  'manga_id': 'dex-1',
  'provider': 'mangadex',
  'requested_provider': 'mangadex',
  'fallback': false,
  'lang': 'en',
  'chapters': [
    {'id': 'ch-en-1', 'chapter_number': '1', 'title': 'Chapter 1'},
    {'id': 'ch-en-1b', 'chapter_number': '1', 'title': 'Chapter 1 (dup)'},
    {'id': 'ch-en-3', 'chapter_number': '3', 'title': 'Chapter 3'},
  ],
};

const _mangaPages = {
  'pages': ['http://x/p1.jpg', 'http://x/p2.jpg'],
  'headers': {'Referer': 'https://arabic.example/'},
};

const _animeSearch = [
  {
    'id': 'naruto',
    'title': 'Naruto',
    'provider': 'consumet_gogo',
    'poster': 'http://x/n.jpg',
  },
];

const _animeEpisodes = {
  'anime_id': 'naruto',
  'provider': 'consumet_gogo',
  'requested_provider': 'consumet_gogo',
  'fallback': false,
  'episodes': [1, 2, 3],
};

const _animeEpisode = {
  'anime_id': 'naruto',
  'episode_number': 1,
  'title': 'Episode 1',
  'provider': 'consumet_gogo',
  'requested_provider': 'consumet_gogo',
  'fallback': false,
  'sources': [
    {
      'quality': '360p',
      'url': 'http://x/360.m3u8',
      'is_m3u8': true,
      'headers': {'Referer': 'https://gogo.example/'},
    },
    {
      'quality': '1080p',
      'url': 'http://x/1080.m3u8',
      'is_m3u8': true,
      'headers': {'Referer': 'https://gogo.example/'},
    },
    {
      'quality': '720p',
      'url': 'http://x/720.m3u8',
      'is_m3u8': true,
      'headers': {},
    },
  ],
  'subtitles': [
    {'lang': 'ar', 'url': 'http://x/subs.srt'},
  ],
};

const _srt = '1\n00:00:01,000 --> 00:00:05,000\nHello\n';

http.Response _json(Object o, [int code = 200]) =>
    http.Response(jsonEncode(o), code);

// Arabic backend, live shape (verified 2026-12-14): provider is the
// umbrella 'arabic_backend', the real source is the id prefix, and a
// hardsub answer carries no `hardsub` flag and no subtitle tracks.
const _arabicSearch = [
  {
    'id': 'animeify:naruto',
    'title': 'Naruto',
    'provider': 'arabic_backend',
    'poster': 'http://x/n.jpg',
  },
];

const _arabicEpisodes = {
  'anime_id': 'animeify:naruto',
  'provider': 'arabic_backend',
  'requested_provider': 'arabic_backend',
  'fallback': false,
  'episodes': [1, 2, 3],
};

const _arabicEpisode = {
  'anime_id': 'animeify:naruto',
  'episode_number': 1,
  'title': 'Episode 1',
  'provider': 'arabic_backend',
  'requested_provider': 'arabic_backend',
  'fallback': false,
  'sources': [
    {
      'quality': '720p',
      'url': 'http://x/ar720.mp4',
      'is_m3u8': false,
      'headers': {},
    },
    {
      'quality': '480p',
      'url': 'http://x/ar480.mp4',
      'is_m3u8': false,
      'headers': {},
    },
  ],
  'subtitles': [],
};

// Attack on Titan ep 1 shape: the top tier is an MKV, the lower tiers
// are MP4. The MKV must never be the automatic default on iOS.
const _mkvEpisode = {
  'anime_id': 'animeify:naruto',
  'episode_number': 1,
  'title': 'Episode 1',
  'provider': 'arabic_backend',
  'requested_provider': 'arabic_backend',
  'fallback': false,
  'sources': [
    {
      'quality': '1080p',
      'url': 'http://x/aot1080.mkv',
      'is_m3u8': false,
      'headers': {},
    },
    {
      'quality': '720p',
      'url': 'http://x/aot720.mp4',
      'is_m3u8': false,
      'headers': {},
    },
    {
      'quality': '480p',
      'url': 'http://x/aot480.mp4',
      'is_m3u8': false,
      'headers': {},
    },
  ],
  'subtitles': [],
};

// anime-sdk: one adaptive HLS URL, no fixed tiers.
const _sdkEpisode = {
  'anime_id': 'naruto',
  'episode_number': 1,
  'title': 'Episode 1',
  'provider': 'animesdk_gogo',
  'requested_provider': 'animesdk_gogo',
  'fallback': false,
  'sources': [
    {
      'quality': 'default',
      'url': 'http://x/adaptive.m3u8',
      'is_m3u8': true,
      'headers': {},
    },
  ],
  'subtitles': [],
};

// anime-sdk serving labelled tiers (English-subbed HLS). The old
// quality-first sort put this 1080p stream ahead of the Arabic 720p
// hardsub — the exact silent-English case the Arabic-first wrapper fixes.
const _sdkEpisode1080 = {
  'anime_id': 'naruto',
  'episode_number': 1,
  'title': 'Episode 1',
  'provider': 'animesdk_gogo',
  'requested_provider': 'animesdk_gogo',
  'fallback': false,
  'sources': [
    {
      'quality': '1080p',
      'url': 'http://x/sdk1080.m3u8',
      'is_m3u8': true,
      'headers': {},
    },
    {
      'quality': '720p',
      'url': 'http://x/sdk720.m3u8',
      'is_m3u8': true,
      'headers': {},
    },
  ],
  'subtitles': [],
};

// anime-sdk serving one playable MP4 tier (English-subbed).
const _sdkMp4Episode = {
  'anime_id': 'naruto',
  'episode_number': 1,
  'title': 'Episode 1',
  'provider': 'animesdk_gogo',
  'requested_provider': 'animesdk_gogo',
  'fallback': false,
  'sources': [
    {
      'quality': '720p',
      'url': 'http://x/sdk720.mp4',
      'is_m3u8': false,
      'headers': {},
    },
  ],
  'subtitles': [],
};

// Same title, SDK only: no Arabic source has it.
const _sdkOnlySearch = [
  {
    'id': 'naruto',
    'title': 'Naruto',
    'provider': 'animesdk_gogo',
    'poster': 'http://x/n.jpg',
  },
];

// Same title on a soft-Arabic-subbed source and on anime-sdk: the soft
// Arabic subtitles must win at equal quality.
const _softArSearch = [
  {
    'id': 'naruto',
    'title': 'Naruto',
    'provider': 'consumet_gogo',
    'poster': 'http://x/n.jpg',
  },
  {
    'id': 'naruto',
    'title': 'Naruto',
    'provider': 'animesdk_gogo',
    'poster': 'http://x/n.jpg',
  },
];

// Attack on Titan: the app title is the AniList English title, the Arabic
// backend lists the same show under its romaji title.
const _sdkOnlySearchAoT = [
  {
    'id': 'aot-sdk',
    'title': 'Attack on Titan',
    'provider': 'animesdk_gogo',
    'poster': 'http://x/a.jpg',
  },
];

const _arabicSearchAoT = [
  {
    'id': 'animeify:aot-ar',
    'title': 'Shingeki no Kyojin',
    'provider': 'arabic_backend',
    'poster': 'http://x/a.jpg',
  },
];

const _arabicEpisodesAoT = {
  'anime_id': 'animeify:aot-ar',
  'provider': 'arabic_backend',
  'requested_provider': 'arabic_backend',
  'fallback': false,
  'episodes': [1, 2, 3],
};

// Same title on two backend providers: the source switcher case.
const _multiSearch = [
  {
    'id': 'animeify:naruto',
    'title': 'Naruto',
    'provider': 'arabic_backend',
    'poster': 'http://x/n.jpg',
  },
  {
    'id': 'naruto',
    'title': 'Naruto',
    'provider': 'animesdk_gogo',
    'poster': 'http://x/n.jpg',
  },
];

// The top tier's token is bound to the backend's address
// (`ip_bound: true` per source, the live router shape): it parses
// into PlayableStream.ipBound and sorts below every playable copy.
const _ipBoundEpisode = {
  'anime_id': 'animeify:naruto',
  'episode_number': 1,
  'title': 'Episode 1',
  'provider': 'arabic_backend',
  'requested_provider': 'arabic_backend',
  'fallback': false,
  'sources': [
    {
      'quality': '1080p',
      'url': 'http://x/bound1080.mp4',
      'is_m3u8': false,
      'headers': {},
      'ip_bound': true,
    },
    {
      'quality': '480p',
      'url': 'http://x/free480.mp4',
      'is_m3u8': false,
      'headers': {},
      'ip_bound': false,
    },
    {
      'quality': '720p',
      'url': 'http://x/bound720.mp4',
      'is_m3u8': false,
      'headers': {},
      'ip_bound': true,
    },
  ],
  'subtitles': [],
};

BackendClient _backend({
  String base = 'https://backend.example.com',
  List<Map<String, dynamic>>? animeSearch,
  Map<String, dynamic>? animeEpisodes,
  Map<String, dynamic>? animeEpisode,
  Map<String, Map<String, dynamic>>? animeEpisodeByProvider,
  // Per-language chapter payloads for the merge tests. Null means
  // that language 404s ("no chapters in that language"); ar defaults
  // to [_mangaChapters] so the older tests keep their fixture.
  Map<String, dynamic>? mangaChaptersAr,
  Map<String, dynamic>? mangaChaptersEn,
  bool mangaChaptersAr404 = false,
}) => BackendClient(
  ApiClient(
    client: MockClient((r) async {
      final p = r.url.path;
      if (p == '/anime/search') return _json(animeSearch ?? _animeSearch);
      if (p.endsWith('/episodes')) {
        return _json(animeEpisodes ?? _animeEpisodes);
      }
      if (p.contains('/episode/')) {
        if (animeEpisodeByProvider != null) {
          final provider = r.url.pathSegments.length > 1
              ? r.url.pathSegments[1]
              : '';
          final ep = animeEpisodeByProvider[provider];
          if (ep != null) return _json(ep);
        }
        return _json(animeEpisode ?? _animeEpisode);
      }
      if (p == '/manga/search') return _json(_mangaSearch);
      if (p.contains('/chapters')) {
        if ((r.url.queryParameters['lang'] ?? 'ar') == 'en') {
          return mangaChaptersEn == null
              ? _json({}, 404)
              : _json(mangaChaptersEn);
        }
        if (mangaChaptersAr404) return _json({}, 404);
        return _json(mangaChaptersAr ?? _mangaChapters);
      }
      if (p.contains('/pages')) return _json(_mangaPages);
      if (p == '/subs.srt') return http.Response(_srt, 200);
      return _json({}, 404);
    }),
  ),
  baseUrlOverride: base,
);

void main() {
  group('MangaDexSource', () {
    test('chapters pages through the whole feed and merges ar + en', () async {
      // Arabic feed: 250 chapters over 3 pages (100 + 100 + 51, with
      // chapter 205 uploaded twice), English feed: 2 chapters. The old
      // _feed read only the first page (100) and only Arabic-when-present.
      final api = ApiClient(
        client: MockClient((r) async {
          final lang = r.url.queryParameters['translatedLanguage[]'];
          final offset =
              int.tryParse(r.url.queryParameters['offset'] ?? '0') ?? 0;
          late final List<String> numbers;
          late final int total;
          if (lang == 'en') {
            numbers = ['1', '2'];
            total = 2;
          } else if (offset == 0) {
            numbers = [for (var i = 1; i <= 100; i++) '$i'];
            total = 250;
          } else if (offset == 100) {
            numbers = [for (var i = 101; i <= 200; i++) '$i'];
            total = 250;
          } else {
            numbers = [for (var i = 201; i <= 250; i++) '$i', '205'];
            total = 250;
          }
          return _json({
            'total': total,
            'data': [
              for (final n in numbers)
                {
                  'id': 'dex-$lang-$offset-$n',
                  'attributes': {
                    'chapter': n,
                    'title': '',
                    'pages': 20,
                    'externalUrl': null,
                  },
                },
            ],
          });
        }),
      );
      final s = MangaDexSource(api);
      final ch = await s.chapters('manga-1');
      expect(
        ch.length,
        250 + 2,
      ); // 251 entries with 205 twice, so 250 unique ar, plus 2 en
      expect(ch.first.number, '1');
      expect(ch.first.language, 'ar'); // same number: Arabic first
      expect(ch.last.number, '250');
      expect(ch.last.language, 'ar');
      expect(s.lastServedLang, 'mixed');
    });
  });

  group('BackendClient', () {
    test(
      'builds endpoint URLs under the base URL, trailing slash trimmed',
      () async {
        final seen = <String>[];
        final b = BackendClient(
          ApiClient(
            client: MockClient((r) async {
              seen.add(r.url.toString());
              return _json(_animeSearch);
            }),
          ),
          baseUrlOverride: 'https://backend.example.com/',
        );
        await b.searchAnime('Naruto');
        expect(
          seen.single,
          'https://backend.example.com/anime/search?q=Naruto',
        );
      },
    );

    test(
      'sakura force refresh sends force_refresh=true, plain calls omit it',
      () async {
        final seen = <Uri>[];
        final b = BackendClient(
          ApiClient(
            client: MockClient((r) async {
              seen.add(r.url);
              return _json(
                r.url.path.endsWith('/episodes')
                    ? _animeEpisodes
                    : _mangaChapters,
              );
            }),
          ),
          baseUrlOverride: 'https://backend.example.com',
        );
        await b.animeEpisodes('p', 'a1', animeTitle: 'Naruto');
        await b.animeEpisodes(
          'p',
          'a1',
          animeTitle: 'Naruto',
          forceRefresh: true,
        );
        await b.mangaChapters('p', 'm1', mangaTitle: 'Solo Leveling');
        await b.mangaChapters(
          'p',
          'm1',
          mangaTitle: 'Solo Leveling',
          forceRefresh: true,
        );
        expect(seen[0].queryParameters.containsKey('force_refresh'), isFalse);
        expect(seen[1].queryParameters['force_refresh'], 'true');
        expect(seen[2].queryParameters.containsKey('force_refresh'), isFalse);
        expect(seen[3].queryParameters['force_refresh'], 'true');
      },
    );

    test('throws when no backend URL is configured', () async {
      final b = BackendClient(
        ApiClient(client: MockClient((_) async => _json({}))),
        baseUrlOverride: '',
      );
      expect(b.isConfigured, isFalse);
      expect(b.searchAnime('Naruto'), throwsA(isA<StateError>()));
    });

    test('retries a failed backend call once (cold start wake)', () async {
      var calls = 0;
      final b = BackendClient(
        ApiClient(
          client: MockClient((r) async {
            calls++;
            if (calls == 1) return http.Response('{"error":"waking"}', 500);
            return _json(_animeSearch);
          }),
        ),
        baseUrlOverride: 'https://backend.example.com',
      );
      final res = await b.searchAnime('Naruto');
      expect(res.length, 1);
      expect(calls, 2);
    });
  });

  group('BackendChapterSource', () {
    test(
      'findWork returns the exact match with the provider encoded in the id',
      () async {
        final s = BackendChapterSource(_backend());
        final w = await s.findWork('Solo Leveling');
        expect(w?.id, 'mangadex|dex-1');
        expect(w?.title, 'Solo Leveling');
      },
    );

    test(
      'findWork returns null without an exact match, never a different manga',
      () async {
        final s = BackendChapterSource(_backend());
        expect(await s.findWork('Solo Leveling 2'), isNull);
      },
    );

    test('chapters maps backend chapters and uses the serving provider in chapter ids', () async {
      final s = BackendChapterSource(_backend());
      final ch = await s.chapters('mangadex|dex-1');
      expect(ch.length, 2);
      expect(
        ch.first.id,
        'arabic_scrape|ch-1',
      ); // backend fell back; ids follow the serving provider
      expect(ch.first.number, '1');
      expect(ch.first.pages, 0); // the backend returns no page count
      expect(ch.first.language, 'ar');
      expect(s.lastServedLang, 'ar'); // English 404s in this fixture: ar only
    });

    test('chapters is Arabic-only: English chapters never merge in', () async {
      // Arabic-only rule: one lang=ar request; the English payload
      // existing on the backend must not leak into the list.
      final s = BackendChapterSource(
        _backend(mangaChaptersEn: _mangaChaptersEn),
      );
      final ch = await s.chapters('mangadex|dex-1');
      expect(ch.map((c) => c.number), ['1', '2']);
      expect(ch.every((c) => c.language == 'ar'), isTrue);
      expect(s.lastServedLang, 'ar');
    });

    test('chapters throws on Arabic 404 instead of serving English', () async {
      final s = BackendChapterSource(
        _backend(mangaChaptersAr404: true, mangaChaptersEn: _mangaChaptersEn),
      );
      expect(s.chapters('mangadex|dex-1'), throwsA(isA<ApiException>()));
    });

    test('chapters throws when neither language has chapters', () async {
      final s = BackendChapterSource(_backend(mangaChaptersAr404: true));
      expect(s.chapters('mangadex|dex-1'), throwsA(isA<ApiException>()));
    });

    test('pages returns chapter pages with their headers', () async {
      final s = BackendChapterSource(_backend());
      final pages = await s.pages('arabic_scrape|ch-1');
      expect(pages.length, 2);
      expect(pages.first.url, 'http://x/p1.jpg');
      expect(pages.first.headers['Referer'], 'https://arabic.example/');
    });
  });

  group('BackendStreamSource', () {
    test(
      'episodes resolves by title and encodes provider and id in episode ids',
      () async {
        final s = BackendStreamSource(title: 'Naruto', backend: _backend());
        final eps = await s.episodes(
          '999',
        ); // AniList id; the backend resolves by title
        expect(eps.length, 3);
        expect(eps.first.id, 'consumet_gogo|naruto|1');
        expect(eps.first.number, 1);
        expect(eps.first.title, 'الحلقة 1');
      },
    );

    test('episodes throws when the title is not on the backend', () async {
      final s = BackendStreamSource(title: 'No Such Show', backend: _backend());
      // Phase 4: no exact backend match is the honest Arabic-unavailable
      // signal the player renders, not a generic failure.
      expect(s.episodes('999'), throwsA(isA<NoArabicSourceException>()));
    });

    test(
      'streams returns best quality first, with headers and Arabic subtitles',
      () async {
        final s = BackendStreamSource(title: 'Naruto', backend: _backend());
        final eps = await s.episodes('999');
        final streams = await s.streams(eps.first);
        expect(streams.first.url, 'http://x/1080.m3u8');
        expect(streams.first.audio, AudioKind.sub);
        expect(streams.first.headers['Referer'], 'https://gogo.example/');
        expect(streams.first.subtitles.length, 1);
        expect(streams.first.subtitles.first.lang, 'ar');
        expect(await streams.first.subtitles.first.loadSrt(), _srt);
      },
    );

    test('streams surfaces real quality tiers and drops 360p when better tiers exist', () async {
      final s = BackendStreamSource(title: 'Naruto', backend: _backend());
      final eps = await s.episodes('999');
      final streams = await s.streams(eps.first);
      expect(streams.length, 2); // 1080p + 720p; the 360p source is not offered
      expect(streams.map((v) => v.quality), ['1080p', '720p']);
      expect(streams.map((v) => v.qualityKey), ['1080p', '720p']);
      expect(streams.every((v) => v.isM3u8), isTrue);
      expect(streams.every((v) => v.provider == 'consumet_gogo'), isTrue);
      expect(streams.every((v) => !v.hardsub), isTrue);
    });

    test(
      'streams from a hardsub source are hardsub with no soft track',
      () async {
        final s = BackendStreamSource(
          title: 'Naruto',
          backend: _backend(
            animeSearch: _arabicSearch,
            animeEpisodes: _arabicEpisodes,
            animeEpisode: _arabicEpisode,
          ),
        );
        final eps = await s.episodes('999');
        final streams = await s.streams(eps.first);
        expect(streams.map((v) => v.quality), ['720p', '480p']);
        expect(streams.every((v) => v.hardsub), isTrue);
        expect(streams.every((v) => !v.isM3u8), isTrue);
        expect(streams.every((v) => v.subtitles.isEmpty), isTrue);
        expect(streams.every((v) => v.provider == 'animeify'), isTrue);
      },
    );

    test(
      'streams merges every matched provider so the source switcher has both',
      () async {
        final s = BackendStreamSource(
          title: 'Naruto',
          backend: _backend(
            animeSearch: _multiSearch,
            animeEpisodes: _arabicEpisodes,
            animeEpisodeByProvider: {
              'arabic_backend': _arabicEpisode,
              'animesdk_gogo': _sdkEpisode,
            },
          ),
        );
        final eps = await s.episodes('999');
        final streams = await s.streams(eps.first);
        expect(streams.map((v) => v.quality), ['720p', '480p', 'default']);
        expect(streams.map((v) => v.provider), [
          'animeify',
          'animeify',
          'animesdk_gogo',
        ]);
        final adaptive = streams.last;
        expect(adaptive.isAdaptive, isTrue);
        expect(adaptive.qualityKey, 'auto');
        expect(adaptive.isM3u8, isTrue);
      },
    );

    test('streams never defaults to an MKV when an MP4 tier exists', () async {
      final s = BackendStreamSource(
        title: 'Naruto',
        backend: _backend(
          animeSearch: _arabicSearch,
          animeEpisodes: _arabicEpisodes,
          animeEpisode: _mkvEpisode,
        ),
      );
      final eps = await s.episodes('999');
      final streams = await s.streams(eps.first);
      expect(streams.map((v) => v.quality), ['720p', '480p', '1080p']);
      expect(streams.first.url, 'http://x/aot720.mp4');
      expect(streams.first.isMp4, isTrue);
      expect(
        streams.last.isMkv,
        isTrue,
      ); // still listed, just never the default
    });
    test(
      'streams parses ip_bound and demotes bound copies below playable',
      () async {
        final s = BackendStreamSource(
          title: 'Naruto',
          backend: _backend(
            animeSearch: _arabicSearch,
            animeEpisodes: _arabicEpisodes,
            animeEpisode: _ipBoundEpisode,
          ),
        );
        final eps = await s.episodes('999');
        final streams = await s.streams(eps.first);
        // Playable 480p first; bound copies stay listed, tier order
        // among themselves, as the final fallback only.
        expect(streams.map((v) => v.url), [
          'http://x/free480.mp4',
          'http://x/bound1080.mp4',
          'http://x/bound720.mp4',
        ]);
        expect(streams.map((v) => v.ipBound), [false, true, true]);
      },
    );
    test(
      'IP-bound-only answer waits past 450ms for a playable hit',
      () async {
        // Bound copy answers at once; the playable hit lands at
        // 600ms. The old flat 450ms grace would have cut it off
        // and left only the bound copy to fail on the phone.
        final b = BackendClient(
          ApiClient(
            client: MockClient((r) async {
              final path = r.url.path;
              if (path == '/anime/search') return _json(_multiSearch);
              if (path.endsWith('/episodes')) return _json(_arabicEpisodes);
              if (path.contains('/episode/')) {
                if (path.contains('animesdk_gogo')) {
                  await Future<void>.delayed(
                    const Duration(milliseconds: 600),
                  );
                  return _json(_animeEpisode);
                }
                // Bound copies only (no playable 480p in this one).
                return _json({
                  ..._ipBoundEpisode,
                  'sources': [
                    for (final src in _ipBoundEpisode['sources'] as List)
                      if ((src as Map)['ip_bound'] == true) src,
                  ],
                });
              }
              return _json({}, 404);
            }),
          ),
          baseUrlOverride: 'https://backend.example.com',
        );
        final s = BackendStreamSource(title: 'Naruto', backend: b);
        final eps = await s.episodes('999');
        final streams = await s.streams(eps.first);
        expect(streams.first.ipBound, isFalse);
        expect(streams.any((v) => v.url == 'http://x/1080.m3u8'), isTrue);
        expect(streams.last.ipBound, isTrue);
      },
    );
  });

  group('ArabicFirstStreamSource', () {
    test('searchAnime sorts Arabic-family results first', () async {
      final b = _backend(
        animeSearch: const [
          {
            'id': 's1',
            'title': 'Naruto',
            'provider': 'animesdk_gogo',
            'poster': 'http://x/s.jpg',
          },
          {
            'id': 'a1',
            'title': 'Naruto',
            'provider': 'arabic_backend',
            'poster': 'http://x/a.jpg',
          },
        ],
      );
      final res = await b.searchAnime('Naruto');
      expect((res.first as Map<String, dynamic>)['provider'], 'arabic_backend');
      expect((res.last as Map<String, dynamic>)['provider'], 'animesdk_gogo');
    });

    test(
      'streams drops English variants and puts the Arabic hardsub first',
      () async {
        final s = ArabicFirstStreamSource(
          title: 'Naruto',
          backend: _backend(
            animeSearch: _multiSearch,
            animeEpisodes: _arabicEpisodes,
            animeEpisodeByProvider: {
              'arabic_backend': _arabicEpisode,
              'animesdk_gogo': _sdkEpisode1080,
            },
          ),
        );
        final eps = await s.episodes('999');
        final streams = await s.streams(eps.first);
        // Arabic-only: the English variants are dropped, never kept as a
        // fallback; no tier is invented for the Arabic ones.
        expect(streams.length, 2);
        expect(streams.map((v) => v.quality), ['720p', '480p']);
        expect(streams.map((v) => v.provider), ['animeify', 'animeify']);
        expect(
          streams.first.hardsub,
          isTrue,
        ); // the player plays the first variant
        expect(streams.first.url, 'http://x/ar720.mp4');
      },
    );

    test('streams prefers a soft Arabic subtitle track over English-only at equal quality', () async {
      final s = ArabicFirstStreamSource(
        title: 'Naruto',
        backend: _backend(
          animeSearch: _softArSearch,
          animeEpisodes: _animeEpisodes,
          animeEpisodeByProvider: {
            'consumet_gogo': _animeEpisode,
            'animesdk_gogo': _sdkEpisode1080,
          },
        ),
      );
      final eps = await s.episodes('999');
      final streams = await s.streams(eps.first);
      expect(streams.first.url, 'http://x/1080.m3u8');
      expect(streams.first.subtitles.map((t) => t.lang), ['ar']);
    });

    test('streams still never defaults to an MKV, even when the MKV is the Arabic variant', () async {
      final s = ArabicFirstStreamSource(
        title: 'Naruto',
        backend: _backend(
          animeSearch: _multiSearch,
          animeEpisodes: _arabicEpisodes,
          animeEpisodeByProvider: {
            'arabic_backend': _mkvEpisode,
            'animesdk_gogo': _sdkMp4Episode,
          },
        ),
      );
      final eps = await s.episodes('999');
      final streams = await s.streams(eps.first);
      expect(
        streams.first.url,
        'http://x/aot720.mp4',
      ); // Arabic MP4, not the MKV
      expect(streams.first.hardsub, isTrue);
      expect(
        streams.last.isMkv,
        isTrue,
      ); // still listed, just never the default
    });

    test(
      'episodes resolves the Arabic source through the romaji alt title',
      () async {
        // 'Attack on Titan' (app title) has no Arabic exact match; the
        // Arabic backend lists the same show as 'Shingeki no Kyojin'.
        final b = BackendClient(
          ApiClient(
            client: MockClient((r) async {
              final p = r.url.path;
              final q = r.url.queryParameters['q'] ?? '';
              if (p == '/anime/search') {
                if (q == 'Shingeki no Kyojin') return _json(_arabicSearchAoT);
                return _json(_sdkOnlySearchAoT);
              }
              if (p.endsWith('/episodes')) return _json(_arabicEpisodesAoT);
              if (p.contains('/episode/')) return _json(_arabicEpisode);
              return _json({}, 404);
            }),
          ),
          baseUrlOverride: 'https://backend.example.com',
        );
        final s = ArabicFirstStreamSource(
          title: 'Attack on Titan',
          altTitle: 'Shingeki no Kyojin',
          backend: b,
        );
        final eps = await s.episodes('999');
        expect(eps.first.id.startsWith('arabic_backend|'), isTrue);
        final streams = await s.streams(eps.first);
        expect(streams.first.hardsub, isTrue);
      },
    );

    test(
      'preset hits + episodes skip search and listing entirely',
      () async {
        // Details already searched and listed the work; opening the
        // episode must go straight to the stream fetch.
        var searches = 0;
        var listings = 0;
        var streamFetches = 0;
        final b = BackendClient(
          ApiClient(
            client: MockClient((r) async {
              final p = r.url.path;
              if (p == '/anime/search') {
                searches++;
                return _json(_multiSearch);
              }
              if (p.endsWith('/episodes')) {
                listings++;
                return _json(_arabicEpisodes);
              }
              if (p.contains('/episode/')) {
                streamFetches++;
                return _json(_arabicEpisode);
              }
              return _json({}, 404);
            }),
          ),
          baseUrlOverride: 'https://backend.example.com',
        );
        final s = ArabicFirstStreamSource(
          title: 'Naruto',
          backend: b,
          presetHits: const [
            TitleHit(
              'arabic_backend',
              'animeify:naruto',
              'Naruto',
              exact: true,
              arabic: true,
            ),
          ],
          presetEpisodes: const [1, 2, 3],
        );
        final eps = await s.episodes('999');
        expect(eps.map((e) => e.number), [1, 2, 3]);
        final streams = await s.streams(eps.first);
        expect(streams.first.hardsub, isTrue);
        expect(searches, 0);
        expect(listings, 0);
        expect(streamFetches, 1);
      },
    );

    test('checkArabicAvailability: arabic, english-only, unknown', () async {
      expect(
        await ArabicFirstStreamSource.checkArabicAvailability(
          _backend(animeSearch: _multiSearch),
          'Naruto',
        ),
        ArabicAvailability.arabic,
      );
      expect(
        await ArabicFirstStreamSource.checkArabicAvailability(
          _backend(animeSearch: _sdkOnlySearch),
          'Naruto',
        ),
        ArabicAvailability.englishOnly,
      );
      expect(
        await ArabicFirstStreamSource.checkArabicAvailability(
          _backend(animeSearch: const []),
          'Naruto',
        ),
        ArabicAvailability.unknown,
      );
    });

    test(
      'checkArabicAvailability finds Arabic through the alt title',
      () async {
        final b = BackendClient(
          ApiClient(
            client: MockClient((r) async {
              final p = r.url.path;
              final q = r.url.queryParameters['q'] ?? '';
              if (p == '/anime/search') {
                if (q == 'Shingeki no Kyojin') return _json(_arabicSearchAoT);
                return _json(_sdkOnlySearchAoT);
              }
              return _json({}, 404);
            }),
          ),
          baseUrlOverride: 'https://backend.example.com',
        );
        expect(
          await ArabicFirstStreamSource.checkArabicAvailability(
            b,
            'Attack on Titan',
            altTitle: 'Shingeki no Kyojin',
          ),
          ArabicAvailability.arabic,
        );
        expect(
          await ArabicFirstStreamSource.checkArabicAvailability(
            b,
            'Attack on Titan',
          ),
          ArabicAvailability.englishOnly,
        );
      },
    );
  });
}
