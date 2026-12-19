// Appearance glass wiring, light-mode contrast fixes, and the
// status sheet's yellow-underline fix.
//
// Glass: the toggle and the داكن/متوازن/حيوي style must visibly change
// the capsule whatever nav colour is chosen, and the design system's
// glass surfaces with it. Light: white-on-neutral foregrounds become
// ink, dark stays byte-identical. Sheet: the dialog route carries a
// transparent Material so text never falls back to the framework's
// underlined default style.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart' show themeModeN;
import 'package:anivio/data/models.dart';
import 'package:anivio/data/nav_colour.dart';
import 'package:anivio/design/anivio_material.dart';
import 'package:anivio/design/anivio_palette.dart';
import 'package:anivio/design/anivio_tokens.dart';
import 'package:anivio/glass/app_glass.dart';
import 'package:anivio/glass/glass_tab_bar.dart';
import 'package:anivio/screens/appearance_reference.dart';
import 'package:anivio/screens/real_data_widgets.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  final loader = FontLoader('Inter');
  final file = File('assets/fonts/Inter-Variable.ttf');
  if (file.existsSync()) {
    loader.addFont(Future.value(ByteData.view(file.readAsBytesSync().buffer)));
  }
  await loader.load();
}

void _reset() {
  anivioLightMode = false;
  liquidGlassN.value = false;
  liquidGlassStyleN.value = 1;
  navColourN.value = NavColour.black;
  themeModeN.value = ThemeMode.dark;
}

Widget _capsule({Brightness brightness = Brightness.dark}) {
  return MaterialApp(
    theme: ThemeData(brightness: brightness),
    home: Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: brightness == Brightness.dark
            ? const Color(0xFF050505)
            : const Color(0xFFF6F3EE),
        child: AppGlassLayer(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: GlassTabBar(index: 0, onChanged: (_) {}),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  setUpAll(_loadFonts);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    _reset();
  });
  tearDown(_reset);

  group('glass style spec', () {
    test('داكن is darker/more opaque, حيوي lighter/crimson/blurrier', () {
      for (final b in Brightness.values) {
        final dark = liquidGlassSpec(style: 0, brightness: b);
        final balanced = liquidGlassSpec(style: 1, brightness: b);
        final lively = liquidGlassSpec(style: 2, brightness: b);
        // Opacity falls as the style livens.
        expect(dark.fill.a, greaterThan(balanced.fill.a));
        expect(balanced.fill.a, greaterThan(lively.fill.a));
        // The balanced style uses more blur; lively uses a lighter tint.
        expect(dark.blur, lessThan(balanced.blur));
        expect(lively.blur, greaterThan(dark.blur));
        expect(lively.blur, lessThan(balanced.blur));
        // حيوي is crimson-tinted; متوازن is the original neutral frost.
        expect(lively.tint.r, greaterThan(0.8)); // crimson channel
        expect(lively.tint.a, greaterThan(0.2));
        expect(balanced.tint.a, 0);
        // All three are visibly different surfaces.
        expect({dark.fill, balanced.fill, lively.fill}, hasLength(3));
      }
      // Balanced keeps the original frosted fills exactly.
      expect(
        liquidGlassSpec(style: 1, brightness: Brightness.dark).fill,
        const Color(0xB3101014),
      );
      expect(
        liquidGlassSpec(style: 1, brightness: Brightness.light).fill,
        const Color(0xB3FFFFFF),
      );
    });

    test('a solid base becomes a frosted tint of itself', () {
      for (final base in [navSwatchBlack, navSwatchDark, navSwatchCrimson]) {
        final specs = [
          for (var s = 0; s < 3; s++)
            liquidGlassSpec(style: s, brightness: Brightness.dark, base: base),
        ];
        // Never the flat solid colour: always translucent.
        for (final spec in specs) {
          expect(spec.fill.a, lessThan(1));
          expect(spec.fill, isNot(base));
        }
        expect(specs[0].fill.a, greaterThan(specs[1].fill.a));
        expect(specs[1].fill.a, greaterThan(specs[2].fill.a));
        // حيوي pulls the tint toward crimson.
        expect(specs[2].fill.r, greaterThan(specs[1].fill.r));
      }
    });
  });

  group('capsule wiring', () {
    testWidgets('glass on frosts even the solid black capsule', (t) async {
      await t.pumpWidget(_capsule());
      await t.pump();
      // Off: the approved solid black, no frost.
      expect(find.byType(FrostedBase), findsNothing);
      expect(
        find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == navSwatchBlack,
        ),
        findsOneWidget,
      );

      liquidGlassN.value = true;
      await t.pump();
      final frosted = t.widget<FrostedBase>(find.byType(FrostedBase));
      expect(frosted.base, navSwatchBlack);
      expect(frosted.style, 1);
      expect(
        find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == navSwatchBlack,
        ),
        findsNothing,
      );

      // The style segment reaches the capsule live.
      liquidGlassStyleN.value = 2;
      await t.pump();
      expect(t.widget<FrostedBase>(find.byType(FrostedBase)).style, 2);
      liquidGlassStyleN.value = 0;
      await t.pump();
      expect(t.widget<FrostedBase>(find.byType(FrostedBase)).style, 0);

      // Glassy colour: plain glass, no solid base.
      navColourN.value = NavColour.glass;
      await t.pump();
      expect(t.widget<FrostedBase>(find.byType(FrostedBase)).base, isNull);

      // Off again: back to solid, whatever the style.
      liquidGlassN.value = false;
      await t.pump();
      expect(find.byType(FrostedBase), findsNothing);
    });

    testWidgets('glass surfaces frost with the toggle, flat without', (
      t,
    ) async {
      await t.pumpWidget(
        MaterialApp(
          home: Material(
            color: const Color(0xFF050505),
            child: Center(
              child: AnivioSurface(
                spec: AnivioMaterial.panel,
                radius: const BorderRadius.all(Radius.circular(22)),
                padding: const EdgeInsets.all(16),
                child: const Text('لوحة'),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      // Off: approved flat panel, no backdrop blur.
      expect(find.byType(BackdropFilter), findsNothing);

      liquidGlassN.value = true;
      await t.pump();
      expect(find.byType(BackdropFilter), findsOneWidget);

      // حيوي lays its crimson tint over the surface; متوازن does not.
      liquidGlassStyleN.value = 2;
      await t.pump();
      expect(
        find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == const Color(0x1FE11D48),
        ),
        findsOneWidget,
      );
      liquidGlassStyleN.value = 1;
      await t.pump();
      expect(
        find.byWidgetPredicate(
          (w) => w is ColoredBox && w.color == const Color(0x1FE11D48),
        ),
        findsNothing,
      );
    });
  });

  group('light-mode contrast', () {
    test('dark is byte-identical, light maps the washed-out colours', () {
      anivioLightMode = false;
      expect(anivioWhiteInDark, const Color(0xFFFFFFFF));
      expect(anivioTone(0xFFDDD9DE), const Color(0xFFDDD9DE));
      expect(anivioTone(0xFFD8D4DA), const Color(0xFFD8D4DA));
      expect(anivioTone(0xFFFBBF24), const Color(0xFFFBBF24));
      expect(AnivioColour.ok, const Color(0xFF34D399));
      expect(anivioKnobRim.a, 0);

      anivioLightMode = true;
      expect(anivioWhiteInDark, AnivioLight.ink);
      // Near-white neutrals that used to stay near-white on white.
      expect(anivioTone(0xFFDDD9DE), const Color(0xFF3A363E));
      expect(anivioTone(0xFFD8D4DA), const Color(0xFF5D545F));
      expect(anivioTone(0xFFCBD5E1), const Color(0xFF5D545F));
      // Status hues deepen so they carry text on white.
      expect(anivioTone(0xFFFBBF24), const Color(0xFFB45309));
      expect(AnivioColour.ok, const Color(0xFF047857));
      expect(anivioKnobRim.a, greaterThan(0));
    });

    testWidgets('appearance selected swatch label is ink in light mode', (
      t,
    ) async {
      anivioLightMode = true;
      themeModeN.value = ThemeMode.light;
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          home: const ReferenceAppearanceScreen(),
        ),
      );
      await t.pump();
      // أسود صلب is the selected swatch (the default nav colour): its
      // label sat white on the pale selected fill before the fix.
      // The value row repeats the name; the swatch label is the last.
      final label = t.widget<Text>(find.text('أسود صلب').last);
      expect(label.style?.color, AnivioLight.ink);
    });
  });

  group('status sheet', () {
    testWidgets('carries a Material ancestor, no yellow underline', (t) async {
      const media = Media('Seeded Show', '', id: 42, episodes: 12);
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Material(
              color: const Color(0xFF050505),
              child: Center(
                child: GestureDetector(
                  onTap: () => showPosterStatusSheet(context, media),
                  child: const Text('افتح'),
                ),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('افتح'));
      await t.pumpAndSettle();

      expect(find.text('حالة العمل في قائمتك'), findsOneWidget);
      // The sheet's text resolves a decoration-free default style and
      // sits under a transparent Material, not the framework fallback.
      final sheetText = find.text('أشاهد الآن');
      expect(sheetText, findsOneWidget);
      final defaultStyle = DefaultTextStyle.of(t.element(sheetText));
      expect(defaultStyle.style.decoration, TextDecoration.none);
      expect(
        find.ancestor(
          of: sheetText,
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.type == MaterialType.transparency,
          ),
        ),
        findsWidgets,
      );
    });
  });

  // Renders appearance + capsule + status sheet in both modes.
  // Writes ../appearance-{light,dark}.png only when ANIVIO_CAPTURE=1,
  // so ordinary test runs stay side-effect free.
  for (final light in [false, true]) {
    testWidgets('render appearance ${light ? 'light' : 'dark'}', (t) async {
      anivioLightMode = light;
      themeModeN.value = light ? ThemeMode.light : ThemeMode.dark;
      liquidGlassN.value = true;
      liquidGlassStyleN.value = 2;
      navColourN.value = NavColour.black;
      t.view.physicalSize = const Size(402, 874);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      final boundaryKey = GlobalKey();
      const media = Media('Seeded Show', '', id: 42, episodes: 12);
      // The boundary wraps the whole app so the status sheet's dialog
      // route (root Navigator overlay) is inside the capture too.
      await t.pumpWidget(
        RepaintBoundary(
          key: boundaryKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(
              brightness: light ? Brightness.light : Brightness.dark,
            ),
            home: Material(
              color: AnivioColour.bg,
              child: AppGlassLayer(
                child: Stack(
                  children: [
                    const Positioned.fill(child: ReferenceAppearanceScreen()),
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: 14,
                      child: GlassTabBar(index: 0, onChanged: (_) {}),
                    ),
                    Builder(
                      builder: (context) => Align(
                        alignment: Alignment.topLeft,
                        child: GestureDetector(
                          key: const ValueKey('openStatus'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => showPosterStatusSheet(context, media),
                          child: const SizedBox(width: 44, height: 44),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pump();
      await t.tap(find.byKey(const ValueKey('openStatus')));
      await t.pumpAndSettle();
      expect(find.text('أشاهد الآن'), findsOneWidget);

      if (Platform.environment['ANIVIO_CAPTURE'] == '1') {
        await t.runAsync(() async {
          final boundary =
              boundaryKey.currentContext!.findRenderObject()
                  as RenderRepaintBoundary;
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final name = light ? 'appearance-light' : 'appearance-dark';
          await File('../$name.png').writeAsBytes(bytes!.buffer.asUint8List());
        });
      }
    });
  }
}
