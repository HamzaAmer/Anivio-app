// The voice layer's privacy gate: the microphone opens only where the platform
// can promise the audio stays on the device.
//
// The speech plugin's own channel is mocked and every call to it is recorded,
// so a test can prove that nothing was ever initialised or listened for. No
// audio is captured and no recogniser runs.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/screens/mia_reference.dart';
import 'package:anivio/screens/search_reference.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

const MethodChannel _speech = MethodChannel(
  'plugin.csdcorp.com/speech_to_text',
);
const MethodChannel _voice = MethodChannel('anivio/voice');

Finder _says(String part) => find.byWidgetPredicate(
  (w) =>
      w is Text && (w.textSpan?.toPlainText() ?? w.data ?? '').contains(part),
);

final Finder _mic = find.byWidgetPredicate(
  (w) => w is AnivioIcon && w.name == 'mic',
);

/// Drops the tree and lets the overlay's own delayed callbacks fire, so no
/// timer is left pending when the test ends.
Future<void> _settle(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(milliseconds: 1200));
}

void main() {
  final calls = <String>[];

  setUp(() {
    calls.clear();
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_speech, (call) async {
          calls.add(call.method);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_speech, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_voice, null);
  });

  testWidgets(
    'on Android the mic never opens and the plugin is never touched',
    (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      // Even when the device's own check would say yes.
      var askedNative = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_voice, (call) async {
            askedNative++;
            return true;
          });

      await t.pumpWidget(
        MaterialApp(
          home: ReferenceSearchScreen(
            source: FakeBrowseSource(),
            arabic: FakeArabicSource(),
          ),
        ),
      );
      await t.pump();
      await t.tap(_mic);
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));

      expect(
        askedNative,
        0,
        reason: 'the Android answer is not proof, so it is not asked',
      );
      expect(
        calls,
        isEmpty,
        reason: 'no recogniser was initialised or started',
      );
      expect(_says('متوقف على أندرويد'), findsOneWidget);
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
    },
  );

  testWidgets('on iOS a device that says no keeps the mic closed', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_voice, (call) async => false);

    await t.pumpWidget(
      MaterialApp(
        home: ReferenceSearchScreen(
          source: FakeBrowseSource(),
          arabic: FakeArabicSource(),
        ),
      ),
    );
    await t.pump();
    await t.tap(_mic);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));

    expect(calls, isEmpty);
    expect(_says('غير متاح'), findsOneWidget);
    await _settle(t);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('on iOS a device that says yes does reach the recogniser', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_voice, (call) async => true);

    await t.pumpWidget(
      MaterialApp(
        home: ReferenceSearchScreen(
          source: FakeBrowseSource(),
          arabic: FakeArabicSource(),
        ),
      ),
    );
    await t.pump();
    await t.tap(_mic);
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));

    expect(calls, contains('initialize'));
    await _settle(t);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Mia on Android: mic never opens, plugin/native never touched, '
      'honest stopped-on-Android note', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    var askedNative = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_voice, (call) async {
          askedNative++;
          return true;
        });

    await t.pumpWidget(
      MaterialApp(
        home: ReferenceMiaScreen(onBack: () {}, repo: FakeMiaRepo()),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('miaMic')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));

    expect(
      askedNative,
      0,
      reason: 'the Android answer is not proof, so it is not asked',
    );
    expect(calls, isEmpty, reason: 'no recogniser was initialised or started');
    expect(_says('متوقف على أندرويد'), findsOneWidget);
    expect(_says('الصوت ما يطلع من جهازك'), findsOneWidget);
    await _settle(t);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Mia on iOS a device that says no keeps the mic closed', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_voice, (call) async => false);

    await t.pumpWidget(
      MaterialApp(
        home: ReferenceMiaScreen(onBack: () {}, repo: FakeMiaRepo()),
      ),
    );
    await t.pump();
    await t.tap(find.byKey(const ValueKey('miaMic')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));

    expect(calls, isEmpty);
    expect(_says('غير متاح'), findsOneWidget);
    expect(_says('متوقف على أندرويد'), findsNothing);
    await _settle(t);
    debugDefaultTargetPlatformOverride = null;
  });
}
