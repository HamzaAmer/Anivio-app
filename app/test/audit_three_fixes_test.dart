import 'package:anivio/data/prefs.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/account_reference.dart';
import 'package:anivio/screens/email_confirm_reference.dart';
import 'package:anivio/screens/language_reference.dart';
import 'package:anivio/screens/playback_quality_reference.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_auth.dart';

Future<void> _pump(WidgetTester t, Widget home) async {
  t.view.physicalSize = const Size(402, 1200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(home: home));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  setUpAll(loadThmanyahSans);
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
  });

  test('preferred quality wins, data saver still caps', () {
    PlayableStream v(String q) => PlayableStream(
      url: 'https://x/$q.mp4',
      audio: AudioKind.sub,
      quality: q,
      hardsub: true,
    );
    final variants = [v('1080p'), v('720p'), v('480p')];
    expect(
      playerDefaultVariant(
        variants,
        dataSaver: false,
        preferredQuality: '1080p',
      ).quality,
      '1080p',
    );
    expect(
      playerDefaultVariant(
        variants,
        dataSaver: true,
        preferredQuality: '1080p',
      ).quality,
      '480p',
    );
    expect(
      playerDefaultVariant(
        variants,
        dataSaver: false,
        preferredQuality: 'auto',
      ).quality,
      '720p',
    );
  });

  testWidgets('playback settings persist every control', (t) async {
    await _pump(t, const ReferencePlaybackQualityScreen());
    await t.tap(find.text('1080p').first);
    await t.tap(find.text('1.5×'));
    await t.ensureVisible(find.text('التشغيل التلقائي للحلقة التالية'));
    await t.tap(find.text('التشغيل التلقائي للحلقة التالية'));
    await t.tap(find.text('استئناف من حيث توقفت'));
    await t.ensureVisible(find.text('كبير'));
    await t.tap(find.text('كبير'));
    await t.pump();
    expect(Prefs.defaultQuality, '1080p');
    expect(Prefs.defaultSpeed, 1.5);
    expect(Prefs.autoplayNext, isTrue);
    expect(Prefs.resumePlayback, isFalse);
    expect(Prefs.subtitleSize, 20);
    final p = await SharedPreferences.getInstance();
    expect(p.getString('pref_default_quality'), '1080p');
    expect(p.getBool('pref_autoplay_next'), isTrue);
  });

  testWidgets('English is disabled قريباً until a real translation', (
    t,
  ) async {
    String? applied;
    await _pump(
      t,
      ReferenceLanguageScreen(onLocaleChanged: (c) => applied = c),
    );
    expect(find.text('فصول مترجمة للإنجليزية'), findsNothing);
    expect(find.text('لغة الترجمة المفضلة'), findsNothing);
    expect(find.text('قريباً — الواجهة العربية حالياً'), findsOneWidget);
    await t.tap(find.text('English').first);
    await t.pump();
    // Tapping the disabled row changes nothing; Arabic stays.
    expect(applied, isNot('en'));
    expect(Prefs.locale, isNot('en'));
  });

  testWidgets('Google + Apple soon on login and signup', (t) async {
    await _pump(
      t,
      ReferenceAccountScreen(
        initialState: AccountScreenState.login,
        auth: FakeAuthGateway(),
      ),
    );
    expect(find.text('Google'), findsOneWidget);
    expect(find.text('قريباً'), findsOneWidget);
    await _pump(
      t,
      ReferenceAccountScreen(
        initialState: AccountScreenState.signup,
        auth: FakeAuthGateway(),
      ),
    );
    expect(find.text('Google'), findsOneWidget);
    expect(find.text('قريباً'), findsOneWidget);
  });

  testWidgets('email sent state shows the real address, no fake fields', (
    t,
  ) async {
    final auth = FakeAuthGateway()
      ..signedIn = true
      ..email = 'sara@example.com'
      ..cachedDisplayName = 'سارة';
    await _pump(
      t,
      ReferenceEmailConfirmScreen(
        initialState: EmailConfirmState.sent,
        email: 'sara@example.com',
        auth: auth,
      ),
    );
    expect(find.text('sara@example.com'), findsWidgets);
    expect(find.text('حمزة'), findsNothing);
    expect(find.textContaining('المستوى 12'), findsNothing);
    expect(find.textContaining('عضو منذ 2025'), findsNothing);
  });
}
