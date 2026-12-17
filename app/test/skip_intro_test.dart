// AniSkip OP timestamps: parser honesty + MAL mapping client.
// No network: the HTTP layer is a MockClient answering canned
// AniList / AniSkip payloads.
import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/skip_intro.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, dynamic> _payload(List<Map<String, dynamic>> results) => {
  'found': results.isNotEmpty,
  'results': results,
  'message': 'Successfully found skip times',
  'statusCode': 200,
};

Map<String, dynamic> _result(String type, num start, num end) => {
  'interval': {'startTime': start, 'endTime': end},
  'skipType': type,
  'skipId': 'x',
  'episodeLength': 1440,
};

void main() {
  group('parseAniSkipOp', () {
    test('real OP interval after a cold open parses exactly', () {
      final i = parseAniSkipOp(
        _payload([_result('op', 65.5, 155.25)]),
        episodeLength: const Duration(minutes: 24),
      );
      expect(
        i,
        const SkipInterval(
          start: Duration(milliseconds: 65500),
          end: Duration(milliseconds: 155250),
        ),
      );
      expect(i!.contains(const Duration(seconds: 10)), isFalse);
      expect(i.contains(const Duration(seconds: 90)), isTrue);
      expect(i.contains(const Duration(seconds: 156)), isFalse);
    });

    test('ed / mixed-op / recap never count as the intro', () {
      final i = parseAniSkipOp(
        _payload([
          _result('ed', 1300, 1390),
          _result('mixed-op', 60, 150),
          _result('recap', 0, 60),
        ]),
        episodeLength: const Duration(minutes: 24),
      );
      expect(i, isNull);
    });

    test('not found / malformed payloads are honest null', () {
      expect(parseAniSkipOp(_payload([])), isNull);
      expect(parseAniSkipOp(null), isNull);
      expect(parseAniSkipOp({'found': true, 'results': 'nope'}), isNull);
      expect(
        parseAniSkipOp({
          'found': true,
          'results': [
            {'skipType': 'op'},
          ],
        }),
        isNull,
      );
    });

    test('implausible intervals are rejected, never shown', () {
      const len = Duration(minutes: 24);
      // Ends before it starts / negative start.
      expect(
        parseAniSkipOp(_payload([_result('op', 90, 30)]), episodeLength: len),
        isNull,
      );
      expect(
        parseAniSkipOp(_payload([_result('op', -5, 85)]), episodeLength: len),
        isNull,
      );
      // A 10-minute "opening" is bad data, not an OP.
      expect(
        parseAniSkipOp(_payload([_result('op', 0, 600)]), episodeLength: len),
        isNull,
      );
      // Ends past the actual file: wrong cut, do not trust it.
      expect(
        parseAniSkipOp(
          _payload([_result('op', 1400, 1490)]),
          episodeLength: len,
        ),
        isNull,
      );
    });
  });

  group('AniSkipIntroSource', () {
    test('AniList id -> MAL id -> AniSkip op for the episode', () async {
      final seen = <String>[];
      final source = AniSkipIntroSource(
        ApiClient(
          client: MockClient((req) async {
            seen.add('${req.method} ${req.url}');
            if (req.url.host == 'graphql.anilist.co') {
              final body = jsonDecode(req.body) as Map<String, dynamic>;
              expect((body['variables'] as Map)['id'], 154587);
              return http.Response(
                jsonEncode({
                  'data': {
                    'Media': {'idMal': 52991},
                  },
                }),
                200,
              );
            }
            expect(req.url.host, 'api.aniskip.com');
            expect(req.url.path, '/v2/skip-times/52991/3');
            expect(req.url.queryParameters['types[]'], 'op');
            expect(req.url.queryParameters['episodeLength'], '1440');
            return http.Response(
              jsonEncode(_payload([_result('op', 42, 132)])),
              200,
            );
          }),
        ),
      );
      final i = await source.introFor(
        anilistId: 154587,
        episode: 3,
        episodeLength: const Duration(seconds: 1440),
      );
      expect(i?.start, const Duration(seconds: 42));
      expect(i?.end, const Duration(seconds: 132));
      // Session cache: same episode again = no new requests.
      final again = await source.introFor(
        anilistId: 154587,
        episode: 3,
        episodeLength: const Duration(seconds: 1440),
      );
      expect(again, i);
      expect(seen.length, 2);
    });

    test('no MAL id and AniSkip 404 are honest null', () async {
      final noMal = AniSkipIntroSource(
        ApiClient(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'data': {
                  'Media': {'idMal': null},
                },
              }),
              200,
            ),
          ),
        ),
      );
      expect(await noMal.introFor(anilistId: 1, episode: 1), isNull);
      expect(await noMal.introFor(anilistId: null, episode: 1), isNull);

      var calls = 0;
      final notFound = AniSkipIntroSource(
        ApiClient(
          client: MockClient((req) async {
            calls++;
            if (req.url.host == 'graphql.anilist.co') {
              return http.Response(
                jsonEncode({
                  'data': {
                    'Media': {'idMal': 21},
                  },
                }),
                200,
              );
            }
            return http.Response('{"found":false}', 404);
          }),
        ),
      );
      expect(await notFound.introFor(anilistId: 21, episode: 999), isNull);
      // Confirmed none is cached: no repeat AniSkip call.
      expect(await notFound.introFor(anilistId: 21, episode: 999), isNull);
      expect(calls, 2);
    });

    test('transient failure is null but not cached as none', () async {
      var aniskipCalls = 0;
      final source = AniSkipIntroSource(
        ApiClient(
          client: MockClient((req) async {
            if (req.url.host == 'graphql.anilist.co') {
              return http.Response(
                jsonEncode({
                  'data': {
                    'Media': {'idMal': 52991},
                  },
                }),
                200,
              );
            }
            aniskipCalls++;
            if (aniskipCalls == 1) return http.Response('boom', 500);
            return http.Response(
              jsonEncode(_payload([_result('op', 0, 90)])),
              200,
            );
          }),
        ),
      );
      expect(await source.introFor(anilistId: 154587, episode: 1), isNull);
      final retry = await source.introFor(anilistId: 154587, episode: 1);
      expect(retry?.end, const Duration(seconds: 90));
    });
  });
}
