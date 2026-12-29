// Audit 2026-12-29: backend translated.vtt first fetch measured
// 22-43s; fetchText used the bare 12s ApiClient default, so the
// Arabic track timed out in the player. Backend subtitle routes
// must get a generation-length timeout.
import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _CapturingApi extends ApiClient {
  Duration? seenTimeout;

  @override
  Future<String> getText(String url, {Duration? timeout}) async {
    seenTimeout = timeout;
    return 'WEBVTT';
  }
}

void main() {
  test('backend subtitle route gets generation timeout', () async {
    final api = _CapturingApi();
    final backend = BackendClient(
      api,
      baseUrlOverride: 'https://backend.test',
    );
    await backend.fetchText(
      'https://backend.test/subtitles/translated.vtt?u=x',
    );
    expect(api.seenTimeout, const Duration(seconds: 150));
  });

  test('external subtitle file gets backend timeout', () async {
    final api = _CapturingApi();
    final backend = BackendClient(
      api,
      baseUrlOverride: 'https://backend.test',
    );
    await backend.fetchText('https://cdn.example/ar.vtt');
    expect(api.seenTimeout, const Duration(seconds: 90));
  });
}
