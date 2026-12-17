@Tags(['golden'])
library;

import 'package:alchemist/alchemist.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/theme/app_theme.dart';

import 'alchemist_config.dart';

/// A fixture, not a screen. It exists to prove three things before any real
/// screen is gated: the two surfaces render, the golden is compared in CI
/// rather than written, and the harness runs end to end.
Widget _fixture() {
  return Directionality(
    textDirection: TextDirection.rtl,
    child: ColoredBox(
      color: AppColors.darkBg,
      child: Center(
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: const Color(0xFF101013),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: const Color(0xFF232329)),
          ),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('أنيفيو',
                  style: TextStyle(
                      fontFamily: 'ThmanyahSans',
                      color: Color(0xFFF5F3F4),
                      fontSize: 22,
                      fontWeight: FontWeight.w800)),
              SizedBox(height: 6),
              Text('Anivio',
                  style: TextStyle(
                      fontFamily: 'Inter',
                      color: Color(0xFFE11D48),
                      fontSize: 15,
                      fontWeight: FontWeight.w900)),
            ],
          ),
        ),
      ),
    ),
  );
}

void main() {
  AlchemistConfig.runWithConfig(
    config: anivioGoldenConfig(),
    run: () {
      goldenTest(
        'golden harness renders at both reference surfaces',
        fileName: 'harness',
        builder: () => GoldenTestGroup(
          columns: 1,
          children: [
            for (final size in kAnivioSurfaces)
              GoldenTestScenario(
                name: '${size.width.toInt()}x${size.height.toInt()}',
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: _fixture(),
                ),
              ),
          ],
        ),
      );
    },
  );
}
