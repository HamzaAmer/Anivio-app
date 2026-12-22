// Capture test harness using the preferences test fixture.
// ignore_for_file: invalid_use_of_visible_for_testing_member
// Routing harness: every screen in the new build mounts and renders.
//   flutter test tool/capture/new_routes_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/screens/search_reference.dart';
import 'package:anivio/screens/home_reference.dart';
import 'package:anivio/screens/library_reference.dart';
import 'package:anivio/glass/glass_tab_bar.dart';
import 'package:anivio/design/anivio_icons.dart';
import 'package:anivio/data/first_run.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/screens/profile_reference.dart';
import 'package:anivio/screens/sync_reference.dart';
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
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}

const _assets = [
  'assets/home/brand_icon.jpg',
  'assets/home/hero_frieren.jpg',
  'assets/home/continue_jujutsu.jpg',
  'assets/home/continue_solo.jpg',
  'assets/community/avatar.jpg',
  'assets/community/jjk.jpg',
  'assets/community/frieren.jpg',
  'assets/community/solo.jpg',
  'assets/community/onepiece.jpg',
  'assets/community/spy.jpg',
  'assets/community/aot.jpg',
  'assets/profile/avatar.jpg',
];

void main() {
  setUpAll(_loadFonts);

  // The shell opens on the walkthrough until it has been finished once, so the
  // tab captures ask for the finished state.
  setUp(() async {
    SharedPreferences.setMockInitialValues({FirstRun.key: true});
    await FirstRun.load();
  });

  final routes = newRoutes((_) {});
  for (final entry in routes.entries) {
    testWidgets('route ${entry.key} mounts and renders', (tester) async {
      tester.view.physicalSize = const Size(402, 874);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            home: Builder(builder: (context) => entry.value(context)),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async {
        for (final a in _assets) {
          try {
            await precacheImage(
              AssetImage(a),
              tester.element(find.byType(MaterialApp)),
            );
          } catch (_) {}
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('/downloads/new-${entry.key}.png')
            .writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    });
  }

  // The four tab screens, mounted as the shell mounts them.
  final tabs = <String, WidgetBuilder>{
    'home': (_) => const ReferenceHomeScreen(),
    'library': (_) => const ReferenceLibraryScreen(),
    'community': (_) => const ReferenceCommunityScreen(),
  };
  for (final entry in tabs.entries) {
    testWidgets('tab ${entry.key} mounts and renders', (tester) async {
      tester.view.physicalSize = const Size(402, 874);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            home: Builder(builder: (context) => entry.value(context)),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async {
        for (final a in _assets) {
          try {
            await precacheImage(
              AssetImage(a),
              tester.element(find.byType(MaterialApp)),
            );
          } catch (_) {}
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      final boundary =
          key.currentContext!.findRenderObject() as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        File('/downloads/new-${entry.key}.png')
            .writeAsBytesSync(data!.buffer.asUint8List());
        image.dispose();
      });
    });
  }

  for (final labels in [false, true]) {
    testWidgets(
      'shell mounts with its five tabs${labels ? ' and labels' : ''}',
      (tester) async {
        tester.view.physicalSize = const Size(402, 874);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
        addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        final key = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: key,
            // The shell as the app really mounts it: Arabic, right to left, the
            // dark theme, Thmanyah Sans, and the Material localizations.
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              locale: const Locale('ar'),
              supportedLocales: const [Locale('ar'), Locale('en')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              themeMode: ThemeMode.dark,
              theme: AppTheme.light('Thmanyah Sans'),
              darkTheme: AppTheme.dark('Thmanyah Sans'),
              builder: (context, child) => Directionality(
                textDirection: TextDirection.rtl,
                child: child!,
              ),
              home: NewShell(
                onToggleLocale: () {},
                onToggleTheme: () {},
                barLabels: labels,
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.runAsync(() async {
          for (final a in _assets) {
            try {
              await precacheImage(
                AssetImage(a),
                tester.element(find.byType(NewShell)),
              );
            } catch (_) {}
          }
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        final boundary =
            key.currentContext!.findRenderObject() as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          File(
            labels
                ? '/downloads/new-shell-402.png'
                : '/downloads/new-shell-icons-402.png',
          ).writeAsBytesSync(data!.buffer.asUint8List());
          image.dispose();
        });
      },
    );
  }

  testWidgets('المزيد opens the account screen', (tester) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    final key = GlobalKey();
    await tester.pumpWidget(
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
    await tester.pump();
    await tester.runAsync(() async {
      for (final a in _assets) {
        try {
          await precacheImage(
            AssetImage(a),
            tester.element(find.byType(NewShell)),
          );
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    // المزيد is the last slot; in right-to-left it sits at the bar's left end.
    final bar = find.byType(GlassTabBar);
    final tl = tester.getTopLeft(bar);
    final size = tester.getSize(bar);
    await tester.tapAt(tl + Offset(41, size.height / 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ReferenceProfileScreen), findsOneWidget);
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File('/downloads/new-shell-account-402.png')
          .writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  });

  Future<void> mountShell(WidgetTester tester, GlobalKey key) async {
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpWidget(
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
    await tester.pump();
    await tester.runAsync(() async {
      for (final a in _assets) {
        try {
          await precacheImage(
            AssetImage(a),
            tester.element(find.byType(NewShell)),
          );
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> capture(WidgetTester tester, GlobalKey key, String out) async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      File(out).writeAsBytesSync(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('الموسم is tappable and goes nowhere', (tester) async {
    final key = GlobalKey();
    await mountShell(tester, key);
    final bar = find.byType(GlassTabBar);
    final tl = tester.getTopLeft(bar);
    final size = tester.getSize(bar);
    final slot = (size.width - 10) / 5;
    // Slot 1 from the right in right-to-left.
    final x = size.width - 5 - slot - slot + slot / 2;
    await tester.tapAt(tl + Offset(x, size.height / 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey('miaGreeting')), findsOneWidget);
    await capture(tester, key, '/downloads/new-shell-season-402.png');
  });

  testWidgets('home search opens search', (tester) async {
    final key = GlobalKey();
    await mountShell(tester, key);
    final search = find.byWidgetPredicate(
      (w) => w is AnivioIcon && w.name == 'search',
    );
    await tester.tap(search.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byType(ReferenceSearchScreen), findsOneWidget);
    await capture(tester, key, '/downloads/new-shell-search-402.png');
  });

  testWidgets('the account screen opens sync', (tester) async {
    final key = GlobalKey();
    await mountShell(tester, key);
    final bar = find.byType(GlassTabBar);
    final tl = tester.getTopLeft(bar);
    final size = tester.getSize(bar);
    // المزيد is the last slot, at the bar's left end in right-to-left.
    await tester.tapAt(tl + Offset(41, size.height / 2));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(ReferenceProfileScreen), findsOneWidget);
    await tester.tap(find.text('الحسابات والمزامنة'));
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(ReferenceSyncScreen), findsOneWidget);
    await capture(tester, key, '/downloads/new-shell-sync-402.png');
  });
}
