import 'dart:convert';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/repositories/news_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('news merges per-title items newest first', () async {
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/seasons/now')) {
        return http.Response(jsonEncode({'data': [{'mal_id': 1, 'title': 'A'}, {'mal_id': 2, 'title': 'B', 'title_english': 'B en'}]}), 200);
      }
      final id = r.url.pathSegments[2];
      return http.Response(jsonEncode({'data': [{'title': 't$id', 'url': 'https://x/$id', 'date': id == '1' ? '2026-01-01T00:00:00+00:00' : '2026-02-01T00:00:00+00:00', 'excerpt': 'e'}]}), 200);
    });
    final items = await NewsRepository(ApiClient(client: client)).latest(titles: 2);
    expect(items.map((e) => e.title), ['t2', 't1']);
    expect(items.first.about, 'B en');
  });
  test('news throws when everything fails', () async {
    final client = MockClient((r) async => r.url.path.endsWith('/seasons/now')
        ? http.Response(jsonEncode({'data': [{'mal_id': 1, 'title': 'A'}]}), 200)
        : http.Response('x', 500));
    expect(() => NewsRepository(ApiClient(client: client)).latest(titles: 1), throwsA(isA<ApiException>()));
  });
}
