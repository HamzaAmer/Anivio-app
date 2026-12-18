import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  for (final status in [400, 401, 403, 404]) {
    test('backend does not retry permanent HTTP $status', () async {
      var requests = 0;
      final api = ApiClient(
        client: MockClient((request) async {
          requests++;
          return http.Response('{}', status);
        }),
      );
      final backend = BackendClient(
        api,
        baseUrlOverride: 'https://api.example.com',
      );
      await expectLater(
        backend.searchAnime('test'),
        throwsA(isA<ApiException>()),
      );
      expect(requests, 1);
    });
  }
}
