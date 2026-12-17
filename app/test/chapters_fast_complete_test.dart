// One Piece chapters slow/missing/first-open-empty regressions
// (device 2026-12-17): backend search kept only a colored entry
// whose alt title is "One Piece", the app's exact-title match found
// nothing, and the MangaDex-direct fallback's failure was swallowed
// into [] — shown as «لا فصول عربية لهذا العمل بعد».
import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/arabic_source.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/repositories/manga_repository.dart';
import 'package:anivio/data/sources/backend_chapter_source.dart';
import 'package:anivio/data/sources/chapter_source.dart';
import 'package:anivio/data/sources/mangadex_source.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

BackendClient _backendWithSearch(List<Map<String, dynamic>> search) =>
    BackendClient(
      ApiClient(
        client: MockClient((r) async {
          if (r.url.path == '/manga/search') return _json(search);
          if (r.url.path.contains('/chapters')) {
            return _json({
              'provider': 'manhwalek',
              'complete': false,
              'chapters': [
                {
                  'id': 'pieceone~1',
                  'chapter_number': '1',
                  'title': '',
                  'provider': 'manhwalek',
                },
              ],
            });
          }
          return _json({}, 404);
        }),
      ),
      baseUrlOverride: 'https://backend.example.com',
    );

class _FakeSource implements ChapterSource {
  _FakeSource({this.work, this.error, this.complete = true});
  final MangaWork? work;
  final Object? error;
  final bool complete;
  int chapterCalls = 0;

  @override
  String get lastServedLang => 'ar';

  @override
  bool get lastComplete => complete;

  @override
  Future<MangaWork?> findWork(String title) async {
    final e = error;
    if (e != null) throw e;
    return work;
  }

  @override
  Future<List<Chapter>> chapters(
    String workId, {
    bool forceRefresh = false,
    bool arabicOnly = false,
  }) async {
    chapterCalls++;
    final e = error;
    if (e != null) throw e;
    return const [Chapter('c1', '1', '', 0, language: 'ar')];
  }

  @override
  Future<List<ChapterPage>> pages(
    String chapterId, {
    String? title,
    String? chapterNumber,
  }) async => const [];
}

void main() {
  group('BackendChapterSource.findWork', () {
    test('alt-title exact matches when no primary exact exists', () async {
      final s = BackendChapterSource(
        _backendWithSearch([
          {
            'id': 'colored',
            'title': 'One Piece (Official Colored)',
            'provider': 'mangadex',
            'cover': null,
            'alt_titles': ['One Piece', 'ون بيس'],
          },
        ]),
      );
      final w = await s.findWork('One Piece');
      expect(w?.id, 'mangadex|colored');
    });

    test('primary exact is preferred over an earlier alt exact', () async {
      final s = BackendChapterSource(
        _backendWithSearch([
          {
            'id': 'colored',
            'title': 'One Piece (Official Colored)',
            'provider': 'mangadex',
            'alt_titles': ['One Piece'],
          },
          {'id': 'op', 'title': 'One Piece', 'provider': 'manhwalek'},
        ]),
      );
      expect((await s.findWork('One Piece'))?.id, 'manhwalek|op');
    });

    test('a spin-off alt title never exact-matches the main work', () async {
      // "ONE PIECE学園" used to normalize to "onepiece" when
      // non-Latin/Arabic letters were stripped.
      final s = BackendChapterSource(
        _backendWithSearch([
          {
            'id': 'academy',
            'title': 'One Piece Academy',
            'provider': 'manhwalek',
            'alt_titles': ['ONE PIECE学園'],
          },
        ]),
      );
      expect(await s.findWork('One Piece'), isNull);
    });

    test('chapters reports the backend complete flag', () async {
      final s = BackendChapterSource(_backendWithSearch(const []));
      await s.chapters('mangadex|colored');
      expect(s.lastComplete, isFalse);
    });
  });

  group('MangaRepository honesty', () {
    test('fallback failure throws instead of empty "no Arabic"', () async {
      final repo = MangaRepository(
        _FakeSource(work: null),
        fallback: _FakeSource(error: ApiException('timeout')),
      );
      expect(
        repo.chaptersFor('One Piece', arabicOnly: true),
        throwsA(isA<ApiException>()),
      );
    });

    test('primary 404 does not outrank a fallback transport failure', () async {
      final repo = MangaRepository(
        _FakeSource(
          work: const MangaWork(id: 'x', title: 'One Piece'),
          error: ApiException('no chapters', status: 404),
        ),
        fallback: _FakeSource(error: ApiException('timeout')),
      );
      expect(
        repo.chaptersFor('One Piece', arabicOnly: true),
        throwsA(predicate((e) => e is ApiException && e.status == null)),
      );
    });

    test('both sources honestly empty stays empty', () async {
      final repo = MangaRepository(
        _FakeSource(work: null),
        fallback: _FakeSource(work: null),
      );
      expect(await repo.chaptersFor('Nope'), isEmpty);
    });
  });

  group('MangaDexSource arabicOnly', () {
    test('never requests the English feed', () async {
      final langs = <String?>[];
      final api = ApiClient(
        client: MockClient((r) async {
          langs.add(r.url.queryParameters['translatedLanguage[]']);
          return _json({
            'total': 1,
            'data': [
              {
                'id': 'dex-1',
                'attributes': {
                  'chapter': '1',
                  'title': '',
                  'pages': 20,
                  'externalUrl': null,
                },
              },
            ],
          });
        }),
      );
      final ch = await MangaDexSource(api)
          .chapters('manga-1', arabicOnly: true);
      expect(ch.single.language, 'ar');
      expect(langs, ['ar']);
    });
  });

  group('BackendArabicSource completeness cache', () {
    BackendArabicSource sourceWith(_FakeSource fake) => BackendArabicSource(
      _backendWithSearch(const []),
      MangaRepository(fake),
    );

    test('incomplete list is shown but not cached as final', () async {
      final fake = _FakeSource(
        work: const MangaWork(id: 'op', title: 'One Piece'),
        complete: false,
      );
      final s = sourceWith(fake);
      await s.chapters('One Piece');
      expect(s.lastChaptersComplete, isFalse);
      await s.chapters('One Piece');
      expect(fake.chapterCalls, 2); // re-asked, not served gaps
    });

    test('complete list caches for instant reopen', () async {
      final fake = _FakeSource(
        work: const MangaWork(id: 'op', title: 'One Piece'),
        complete: true,
      );
      final s = sourceWith(fake);
      await s.chapters('One Piece');
      await s.chapters('One Piece');
      expect(fake.chapterCalls, 1);
      expect(s.lastChaptersComplete, isTrue);
    });
  });

  group('Progressive episode listing', () {
    test('incomplete listing shows, re-asks, then caches complete', () async {
      var episodeCalls = 0;
      final backend = BackendClient(
        ApiClient(
          client: MockClient((r) async {
            if (r.url.path == '/anime/search') {
              return _json([
                {
                  'id': 'show',
                  'title': 'Show',
                  'provider': 'arabic_backend',
                  'arabic': true,
                },
              ]);
            }
            if (r.url.path.contains('/episodes')) {
              episodeCalls++;
              return _json({
                'provider': 'arabic_backend',
                'arabic': true,
                'complete': episodeCalls > 1,
                'episodes': episodeCalls > 1 ? [1, 2, 3] : [1, 2],
              });
            }
            return _json({}, 404);
          }),
        ),
        baseUrlOverride: 'https://backend.example.com',
      );
      final s = BackendArabicSource(
        backend,
        MangaRepository(_FakeSource(work: null)),
      );
      final first = await s.episodeListing('Show');
      expect(first?.numbers, [1, 2]);
      expect(first?.complete, isFalse);
      // Partial is not cached as final: retry re-asks for the union.
      final second = await s.episodeListing('Show');
      expect(second?.numbers, [1, 2, 3]);
      expect(second?.complete, isTrue);
      expect(episodeCalls, 2);
      // Complete list caches for instant reopen.
      await s.episodeListing('Show');
      expect(episodeCalls, 2);
    });
  });
}
