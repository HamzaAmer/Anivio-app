// Layer 1 <-> layer 2 drift guard: assets/design_tokens.json is the
// single source of values; the Dart Design System constants must match
// it verbatim. Also covers the reusable components' token geometry.
import 'dart:convert';

import 'package:anivio/design/anivio_design_system.dart';
import 'package:anivio/design/anivio_palette.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Color _hex(String v) {
  final h = v.replaceAll('#', '');
  return Color(int.parse(h.length == 6 ? 'FF$h' : h, radix: 16));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Dart constants match design_tokens.json verbatim', () async {
    final raw = await rootBundle.loadString('assets/design_tokens.json');
    final j = jsonDecode(raw) as Map<String, dynamic>;
    final color = j['color'] as Map<String, dynamic>;
    expect(AnivioColors.background, _hex(color['background'] as String));
    expect(AnivioColors.surface, _hex(color['surface'] as String));
    expect(AnivioColors.surfaceRaised, _hex(color['surfaceRaised'] as String));
    expect(AnivioColors.ink, _hex(color['ink'] as String));
    expect(AnivioColors.muted, _hex(color['muted'] as String));
    expect(AnivioColors.accent, _hex(color['accent'] as String));
    expect(AnivioColors.accentSoft, _hex(color['accentSoft'] as String));
    expect(AnivioColors.border, _hex(color['border'] as String));
    expect(AnivioColors.line, _hex(color['line'] as String));
    expect(AnivioColors.faint, _hex(color['faint'] as String));
    final light = color['light'] as Map<String, dynamic>;
    expect(AnivioColors.lightBackground, _hex(light['background'] as String));
    expect(AnivioColors.lightSurface, _hex(light['surface'] as String));
    expect(
      AnivioColors.lightSurfaceRaised,
      _hex(light['surfaceRaised'] as String),
    );
    expect(AnivioColors.lightInk, _hex(light['ink'] as String));
    expect(AnivioColors.lightMuted, _hex(light['muted'] as String));
    expect(AnivioColors.lightFaint, _hex(light['faint'] as String));
    expect(AnivioColors.lightLine, _hex(light['line'] as String));
    expect(AnivioColors.lightCard, _hex(light['card'] as String));
    expect(AnivioColors.lightSheet, _hex(light['sheet'] as String));
    expect(AnivioColors.lightGrab, _hex(light['grab'] as String));
    expect(
      AnivioColors.lightSelectedFill,
      _hex(light['selectedFill'] as String),
    );
    final miaLogin = j['miaLogin'] as Map<String, dynamic>;
    expect(AnivioMiaLogin.medallion, (miaLogin['medallion'] as num).toDouble());
    expect(
      AnivioMiaLogin.medallionTyping,
      (miaLogin['medallionTyping'] as num).toDouble(),
    );
    expect(AnivioMiaLogin.artScale, (miaLogin['artScale'] as num).toDouble());
    expect(AnivioMiaLogin.breathMs, miaLogin['breathMs']);
    expect(AnivioMiaLogin.clipMs, miaLogin['clipMs']);
    final opening = j['opening'] as Map<String, dynamic>;
    double o(String k) => (opening[k] as num).toDouble();
    expect(AnivioOpening.referenceWidth, o('referenceWidth'));
    expect(AnivioOpening.logoWidth, o('logoWidth'));
    expect(AnivioOpening.logoTopFraction, o('logoTopFraction'));
    expect(AnivioOpening.logoAspect, closeTo(o('logoAspect'), 1e-12));
    expect(AnivioOpening.orbInset, o('orbInset'));
    expect(AnivioOpening.heartX, o('heartX'));
    expect(AnivioOpening.heartY, o('heartY'));
    expect(AnivioOpening.revealFrom, o('revealFrom'));
    expect(AnivioOpening.revealTo, o('revealTo'));
    expect(AnivioOpening.revealSoftEdge, o('revealSoftEdge'));
    expect(AnivioOpening.backPetals, opening['backPetals']);
    expect(AnivioOpening.frontPetals, opening['frontPetals']);
    expect(AnivioOpening.motes, opening['motes']);
    expect(AnivioOpening.ringSize, o('ringSize'));
    expect(AnivioOpening.welcomeBottom, o('welcomeBottom'));
    expect(AnivioOpening.greetSize, o('greetSize'));
    expect(AnivioOpening.titleSize, o('titleSize'));
    expect(AnivioOpening.subSize, o('subSize'));
    expect(AnivioOpening.exitStartMs, opening['exitStartMs']);
    expect(AnivioOpening.homeEnterMs, opening['homeEnterMs']);
    expect(AnivioOpening.exitMs, opening['exitMs']);
    expect(AnivioOpening.totalMs, opening['totalMs']);
    expect(AnivioOpening.reducedHoldMs, opening['reducedHoldMs']);
    expect(AnivioOpening.reducedFadeMs, opening['reducedFadeMs']);
    expect(AnivioOpening.petalDeep, _hex(opening['petalDeep'] as String));
    expect(AnivioOpening.petalPale, _hex(opening['petalPale'] as String));
    expect(
      AnivioOpening.petalPaleFrom,
      _hex(opening['petalPaleFrom'] as String),
    );
    expect(AnivioOpening.petalPaleTo, _hex(opening['petalPaleTo'] as String));
    expect(AnivioOpening.heartCore, _hex(opening['heartCore'] as String));
    // Approved preview values, pinned.
    expect(opening['logoWidth'], 218);
    expect(opening['backPetals'], 26);
    expect(opening['frontPetals'], 14);
    expect(opening['homeEnterMs'], 2990);
    expect(opening['totalMs'], 3410);
    // The palette the screens resolve through carries the same values.
    expect(AnivioLight.background, _hex(light['background'] as String));
    expect(AnivioLight.surface, _hex(light['surface'] as String));
    expect(AnivioLight.surfaceRaised, _hex(light['surfaceRaised'] as String));
    expect(AnivioLight.ink, _hex(light['ink'] as String));
    expect(AnivioLight.muted, _hex(light['muted'] as String));
    expect(AnivioLight.faint, _hex(light['faint'] as String));
    expect(AnivioLight.line, _hex(light['line'] as String));
    expect(AnivioLight.card, _hex(light['card'] as String));
    expect(AnivioLight.sheet, _hex(light['sheet'] as String));
    expect(AnivioLight.grab, _hex(light['grab'] as String));
    expect(AnivioLight.selectedFill, _hex(light['selectedFill'] as String));

    final radius = j['radius'] as Map<String, dynamic>;
    expect(AnivioRadius.card, (radius['card'] as num).toDouble());
    expect(AnivioRadius.row, (radius['row'] as num).toDouble());
    expect(AnivioRadius.button, (radius['button'] as num).toDouble());
    expect(AnivioRadius.sheet, (radius['sheet'] as num).toDouble());
    expect(AnivioRadius.capsule, (radius['capsule'] as num).toDouble());
    expect(AnivioRadius.image, (radius['image'] as num).toDouble());

    final capsule = j['capsule'] as Map<String, dynamic>;
    expect(
      AnivioCapsule.bottomInset,
      (capsule['bottomInset'] as num).toDouble(),
    );
    expect(
      AnivioCapsule.inlineInset,
      (capsule['inlineInset'] as num).toDouble(),
    );
    expect(AnivioCapsule.lensWidth, (capsule['lensWidth'] as num).toDouble());
    expect(AnivioCapsule.radius, (capsule['radius'] as num).toDouble());

    final sw = j['switch'] as Map<String, dynamic>;
    expect(
      AnivioSwitchMetrics.trackWidth,
      (sw['trackWidth'] as num).toDouble(),
    );
    expect(
      AnivioSwitchMetrics.trackHeight,
      (sw['trackHeight'] as num).toDouble(),
    );
    expect(AnivioSwitchMetrics.knob, (sw['knob'] as num).toDouble());
    expect(AnivioSwitchMetrics.slide, (sw['slide'] as num).toDouble());
    expect(AnivioSwitchMetrics.duration.inMilliseconds, sw['durationMs']);

    final font = j['font'] as Map<String, dynamic>;
    expect(AnivioFonts.arabic, font['arabic']);
    expect(AnivioFonts.latin, font['latin']);

    final spacing = j['spacing'] as Map<String, dynamic>;
    expect(AnivioSpacing.xs, (spacing['xs'] as num).toDouble());
    expect(AnivioSpacing.lg, (spacing['lg'] as num).toDouble());
    expect(AnivioSpacing.xxl, (spacing['xxl'] as num).toDouble());

    // Approved values, pinned so a JSON edit cannot silently move them.
    expect(color['background'], '#050505');
    expect(color['surface'], '#101013');
    expect(color['surfaceRaised'], '#17171C');
    expect(color['ink'], '#F5F3F4');
    expect(color['muted'], '#A7A3AB');
    expect(color['accent'], '#E11D48');
    expect(color['accentSoft'], '#FB7185');
    expect(radius['card'], 22);
    expect(radius['row'], 18);
    expect(radius['button'], 16);
    expect(radius['sheet'], 28);
    expect(capsule['bottomInset'], 14);
    expect(capsule['inlineInset'], 16);
    expect(capsule['radius'], 26);
    expect(capsule['lensWidth'], 64);
    expect(sw['trackWidth'], 51);
    expect(sw['trackHeight'], 31);
    expect(sw['knob'], 27);
  });

  test('themes carry the token extension and approved values', () {
    final dark = anivioDarkTheme('ThmanyahSans');
    expect(dark.scaffoldBackgroundColor, AnivioColors.background);
    expect(dark.colorScheme.primary, AnivioColors.accent);
    expect(dark.anivio.surface, AnivioColors.surface);
    expect(dark.anivio.cardRadius, 22);
    expect(dark.anivio.sheetRadius, 28);
    final light = anivioLightTheme('Inter');
    expect(light.scaffoldBackgroundColor, AnivioColors.lightBackground);
    expect(light.anivio.ink, AnivioColors.lightInk);
    expect(light.anivio.surface, AnivioColors.lightSurface);
    expect(light.anivio.card, AnivioColors.lightCard);
    expect(light.anivio.sheet, AnivioColors.lightSheet);
    expect(light.anivio.faint, AnivioColors.lightFaint);
  });

  testWidgets('Apple switch paints 51x31 in a 51x44 hit area and toggles', (t) async {
    var value = false;
    await t.pumpWidget(
      MaterialApp(
        theme: anivioDarkTheme('ThmanyahSans'),
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => AnivioAppleSwitch(
                key: const ValueKey('sw'),
                value: value,
                onChanged: (v) => setState(() => value = v),
              ),
            ),
          ),
        ),
      ),
    );
    expect(t.getSize(find.byKey(const ValueKey('sw'))), const Size(51, 44));
    await t.tap(find.byKey(const ValueKey('sw')));
    await t.pump(const Duration(milliseconds: 350));
    expect(value, isTrue);
  });

  testWidgets('primary/secondary buttons use token height and labels', (
    t,
  ) async {
    var taps = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: anivioDarkTheme('ThmanyahSans'),
        home: Scaffold(
          body: Column(
            children: [
              AnivioPrimaryButton(
                key: const ValueKey('watch'),
                label: 'مشاهدة',
                icon: 'play',
                onTap: () => taps++,
              ),
              AnivioSecondaryButton(
                key: const ValueKey('dl'),
                label: 'تحميل',
                icon: 'download',
                onTap: () => taps++,
              ),
            ],
          ),
        ),
      ),
    );
    expect(t.getSize(find.byKey(const ValueKey('watch'))).height, 52);
    await t.tap(find.byKey(const ValueKey('watch')));
    await t.tap(find.byKey(const ValueKey('dl')));
    expect(taps, 2);
  });
}
