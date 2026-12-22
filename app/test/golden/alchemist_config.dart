import 'dart:ui' show Size;

import 'package:alchemist/alchemist.dart';

/// The two surfaces the reference is authored for.
///
/// 390x844 and 402x874 are the sizes the design supports: the reference caps the
/// phone at 402 wide, so anything larger is gutters, not a layout. See
/// docs/design/README.md.
const Size kAnivioSurfaceNarrow = Size(390, 844);
const Size kAnivioSurfaceWide = Size(402, 874);

const List<Size> kAnivioSurfaces = [kAnivioSurfaceNarrow, kAnivioSurfaceWide];

/// Shared golden configuration.
///
/// `ci` makes a mismatch fail the run instead of rewriting the file, which is
/// what keeps a golden a check rather than a record of whatever just rendered.
AlchemistConfig anivioGoldenConfig() => const AlchemistConfig(
      ciGoldensConfig: CiGoldensConfig(enabled: true, diffThreshold: 0.01),
      platformGoldensConfig: PlatformGoldensConfig(enabled: false),
    );
