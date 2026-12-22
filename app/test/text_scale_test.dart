// Text scaling honoured to 2.0x (main.dart clamp, raised from 1.6x).
// With the real Thmanyah metrics loaded, the main screens must lay
// out without RenderFlex overflow at 2.0 on a phone viewport.
// Beyond 2.0 the app clamps: player/reader/sheets and scrolled
// real-data content are not covered here and need a device pass.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/glass/glass_tab_bar.dart';
import 'package:anivio/screens/about_reference.dart';
import 'package:anivio/screens/appearance_reference.dart';
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/language_reference.dart';
import 'package:anivio/screens/library_reference.dart';
import 'package:anivio/screens/mia_reference.dart';
import 'package:anivio/screens/myprofile_reference.dart';
import 'package:anivio/screens/playback_quality_reference.dart';
import 'package:anivio/screens/search_reference.dart';
import 'package:anivio/screens/season_reference.dart';
import 'package:anivio/screens/support_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

Widget _host(Widget child, double scale) => MaterialApp(
  debugShowCheckedModeBanner: false,
  builder: (context, c) => MediaQuery(
    data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
    child: c!,
  ),
  home: child,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadThmanyahSans);

  testWidgets('main screens lay out clean at 2.0x text scale', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});

    final errors = <String>[];
    final old = FlutterError.onError;
    FlutterError.onError = (d) => errors.add(d.exception.toString());
    addTearDown(() => FlutterError.onError = old);

    final screens = <String, Widget Function()>{
      'mia': () => ReferenceMiaScreen(onBack: () {}, repo: FakeMiaRepo()),
      'search': () => ReferenceSearchScreen(
        source: FakeBrowseSource(),
        arabic: FakeArabicSource(),
      ),
      'library': () => const ReferenceLibraryScreen(),
      'community': () =>
          ReferenceCommunityScreen(source: FakeCommunitySource()),
      'home': () => const ReferenceHomeScreen(),
      'season': () => const ReferenceSeasonScreen(),
      'myprofile': () => const ReferenceMyProfileScreen(),
      'appearance': () => const ReferenceAppearanceScreen(),
      'playback': () => const ReferencePlaybackQualityScreen(),
      'language': () => const ReferenceLanguageScreen(),
      'support': () => const ReferenceSupportScreen(),
      'about': () => const ReferenceAboutScreen(),
      'tabbar': () => Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: GlassTabBar(index: 0, onChanged: (_) {}),
        ),
      ),
    };

    for (final e in screens.entries) {
      errors.clear();
      await t.pumpWidget(_host(e.value(), 2.0));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      expect(errors, isEmpty, reason: '${e.key} at 2.0x: $errors');
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(milliseconds: 1200));
      t.takeException();
    }
  });
}
