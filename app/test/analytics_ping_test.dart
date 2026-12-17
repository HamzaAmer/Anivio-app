import 'package:anivio/data/analytics_ping.dart';
import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBackend extends BackendClient {
  _FakeBackend(this.stored) : super(ApiClient());
  final bool stored;
  int calls = 0;
  bool? lastFirstSeen;

  @override
  Future<bool> analyticsPing({
    required String platform,
    required String appVersion,
    required bool firstSeen,
  }) async {
    calls++;
    lastFirstSeen = firstSeen;
    return stored;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pings once a day, first_seen only until stored', () async {
    SharedPreferences.setMockInitialValues({});
    final backend = _FakeBackend(true);
    await AnalyticsPing.maybeSend(backend);
    expect(backend.calls, 1);
    expect(backend.lastFirstSeen, isTrue);
    await AnalyticsPing.maybeSend(backend);
    expect(backend.calls, 1, reason: 'same day: no second ping');
  });

  test('unstored ping keeps first_seen for a later launch', () async {
    SharedPreferences.setMockInitialValues({});
    final backend = _FakeBackend(false);
    await AnalyticsPing.maybeSend(backend);
    await AnalyticsPing.maybeSend(backend);
    expect(backend.calls, 2);
    expect(backend.lastFirstSeen, isTrue);
  });
}
