import 'dart:async';
import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('concurrent identical backend GETs share one request', () async {
    var calls = 0;
    final gate = Completer<void>();
    final client = BackendClient(
      ApiClient(
        client: MockClient((req) async {
          calls++;
          await gate.future;
          return http.Response(
            jsonEncode([
              {'id': 'n', 'provider': 'arabic_backend'},
            ]),
            200,
          );
        }),
      ),
      baseUrlOverride: 'https://backend.example.com',
    );

    final a = client.searchAnime('naruto');
    final b = client.searchAnime('naruto');
    final c = client.searchAnime('bleach');
    gate.complete();
    final results = await Future.wait([a, b, c]);

    // naruto twice concurrently = one wire request; bleach is its own.
    expect(calls, 2);
    expect(results[0], results[1]);

    // In-flight only, never a cache: after settling, a repeat refetches.
    await client.searchAnime('naruto');
    expect(calls, 3);
  });
}
