// Capture test harness using the preferences test fixture.
// ignore_for_file: invalid_use_of_visible_for_testing_member
// Proof: the one shared bar in each of Appearance's four colours.
//   flutter test tool/capture/nav_colour_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/first_run.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/nav_colour.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/theme/app_theme.dart';

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  const families = {
    'Inter': ['Inter-Variable.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final file = File('assets/fonts/$f');
      if (file.existsSync()) {
        loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
      }
    }
    await loader.load();
  }
}

const _assets = [
  'assets/discover/solo.jpg',
  'assets/discover/jjk.jpg',
  'assets/discover/onepiece.jpg',
  'assets/discover/frieren.jpg',
  'assets/discover/demon.jpg',
  'assets/discover/aot.jpg',
  'assets/discover/chainsaw.jpg',
  'assets/discover/spy.jpg',
  'assets/profile/avatar.jpg',
  'assets/icons/login_icon_reference.jpg',
];

void main() {
  setUpAll(_loadFonts);

  testWidgets('capture the bar in its four colours', (t) async {
    SharedPreferences.setMockInitialValues({FirstRun.key: true});
    await FirstRun.load();
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);

    final key = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const [Locale('ar'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          themeMode: ThemeMode.dark,
          theme: AppTheme.light('Thmanyah Sans'),
          darkTheme: AppTheme.dark('Thmanyah Sans'),
          builder: (context, child) =>
              Directionality(textDirection: TextDirection.rtl, child: child!),
          home: NewShell(onToggleLocale: () {}, onToggleTheme: () {}),
        ),
      ),
    );
    await t.pump();
    await t.runAsync(() async {
      for (final a in _assets) {
        try {
          await precacheImage(AssetImage(a), t.element(find.byType(NewShell)));
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });

    for (final c in NavColour.values) {
      navColourN.value = c;
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      final boundary = key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await t.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('/downloads/nav-${c.name}.png').writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
