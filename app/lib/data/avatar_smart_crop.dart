// Smart avatar framing: find the subject in a picked/resolved image
// and frame it automatically, so the user is never forced to pinch
// and drag a huge original into the circle by hand (Hamza,
// 2026-12-27: «متجبرنيش اني ندير تكبير بروحي»). Manual pinch/drag
// stays available afterwards as an option, never a requirement.
//
// Pure Dart over a downscaled RGBA grid, so it is unit-testable and
// runs the same on iPhone and Android with no new dependency:
//  1. The dominant colour is the background.
//  2. Candidate subject blobs come from three masks — dark shapes
//     (silhouettes, hair), anything unlike the background, and
//     skin-like tones — eroded once so thin connections to ground,
//     branches or petals break instead of swallowing the subject.
//  3. Blobs are scored person-like: vertical or compact, solid,
//     not a band spanning the whole width (blossom canopy, ground).
//  4. A tall subject is framed on its upper body/head, a compact
//     one centred with breathing room. No blob: a saliency window.
import 'dart:math' as math;
import 'dart:typed_data';

/// A square crop in normalised image coordinates: centre as a
/// fraction of width/height, [side] as a fraction of the image's
/// shorter side (1 = the largest square that fits).
class SmartCrop {
  const SmartCrop({
    required this.centerX,
    required this.centerY,
    required this.side,
  });

  final double centerX;
  final double centerY;
  final double side;

  static const SmartCrop center = SmartCrop(
    centerX: 0.5,
    centerY: 0.5,
    side: 1,
  );

  @override
  String toString() =>
      'SmartCrop(cx ${centerX.toStringAsFixed(3)}, cy ${centerY.toStringAsFixed(3)}, side ${side.toStringAsFixed(3)})';
}

class _Blob {
  _Blob(this.minX, this.minY, this.maxX, this.maxY, this.area, this.bonus);
  final int minX, minY, maxX, maxY, area;
  final double bonus;
  int get w => maxX - minX + 1;
  int get h => maxY - minY + 1;
}

/// Frames the subject of an RGBA image ([width]×[height], row-major,
/// 4 bytes per pixel — `ui.ImageByteFormat.rawRgba`).
SmartCrop smartAvatarCrop(Uint8List rgba, int width, int height) {
  if (width < 8 || height < 8 || rgba.length < width * height * 4) {
    return SmartCrop.center;
  }
  final n = width * height;
  final r = Float64List(n), g = Float64List(n), b = Float64List(n);
  // Dominant colour (8×8×8 histogram mode) = background.
  final hist = Int32List(512);
  final binR = Float64List(512),
      binG = Float64List(512),
      binB = Float64List(512);
  for (var i = 0; i < n; i++) {
    r[i] = rgba[i * 4] / 255;
    g[i] = rgba[i * 4 + 1] / 255;
    b[i] = rgba[i * 4 + 2] / 255;
    final bin =
        ((r[i] * 7).toInt() << 6) |
        ((g[i] * 7).toInt() << 3) |
        (b[i] * 7).toInt();
    hist[bin]++;
    binR[bin] += r[i];
    binG[bin] += g[i];
    binB[bin] += b[i];
  }
  // Actual mean colour of a histogram bin — bin centres are far off
  // for bright colours and made pale skin/hair read as background.
  (double, double, double) binMean(int bin) =>
      (binR[bin] / hist[bin], binG[bin] / hist[bin], binB[bin] / hist[bin]);
  var mode = 0;
  for (var i = 1; i < 512; i++) {
    if (hist[i] > hist[mode]) mode = i;
  }
  final (bgR, bgG, bgB) = binMean(mode);
  final bgLum = (bgR + bgG + bgB) / 3;

  // A second backdrop colour: art often sits on a coloured panel
  // inside a pale canvas (Hamza's orange square, 2026-12-28). The
  // panel is scenery, not the subject — pixels unlike BOTH
  // backdrops are the figure standing on the panel.
  var bg2R = -1.0, bg2G = 0.0, bg2B = 0.0;
  var bg2Count = 0;
  for (var bin = 0; bin < 512; bin++) {
    if (bin == mode || hist[bin] <= bg2Count || hist[bin] < n * 0.04) {
      continue;
    }
    final (cr, cg, cb) = binMean(bin);
    final d =
        math.sqrt(
          math.pow(cr - bgR, 2) + math.pow(cg - bgG, 2) + math.pow(cb - bgB, 2),
        ) /
        math.sqrt(3);
    if (d > 0.25) {
      bg2R = cr;
      bg2G = cg;
      bg2B = cb;
      bg2Count = hist[bin];
    }
  }

  final dist = Float64List(n);
  final darkMask = List<bool>.filled(n, false);
  final unlikeMask = List<bool>.filled(n, false);
  final subjectMask = List<bool>.filled(n, false);
  final skinMask = List<bool>.filled(n, false);
  for (var i = 0; i < n; i++) {
    final dr = r[i] - bgR, dg = g[i] - bgG, db = b[i] - bgB;
    dist[i] = math.sqrt(dr * dr + dg * dg + db * db) / math.sqrt(3);
    final lum = (r[i] + g[i] + b[i]) / 3;
    darkMask[i] = bgLum - lum > 0.32 && lum < 0.36;
    unlikeMask[i] = dist[i] > 0.16;
    var unlikePanel = true;
    if (bg2R >= 0) {
      final pr = r[i] - bg2R, pg = g[i] - bg2G, pb = b[i] - bg2B;
      unlikePanel =
          math.sqrt(pr * pr + pg * pg + pb * pb) / math.sqrt(3) > 0.16;
    }
    subjectMask[i] = unlikeMask[i] && unlikePanel;
    // Skin-like: warm, red over green over blue, mid-bright — but
    // never saturated orange: a backdrop panel is not skin.
    skinMask[i] =
        r[i] > 0.45 &&
        r[i] > g[i] + 0.04 &&
        g[i] > b[i] + 0.02 &&
        r[i] - b[i] > 0.12 &&
        r[i] - b[i] < 0.42 &&
        g[i] > r[i] * 0.58;
  }

  final minSide = math.min(width, height).toDouble();
  final blobs = <_Blob>[
    ..._blobs(_erode(darkMask, width, height), width, height, 1.15),
    ..._blobs(_erode(unlikeMask, width, height), width, height, 1.0),
    ..._blobs(_erode(subjectMask, width, height), width, height, 1.3),
    ..._blobs(skinMask, width, height, 1.35),
  ];

  _Blob? best;
  var bestScore = 0.0;
  for (final blob in blobs) {
    final score = _blobScore(blob, width, height, minSide);
    if (score > bestScore) {
      bestScore = score;
      best = blob;
    }
  }
  if (best != null && bestScore > 0.02) {
    return _frameBlob(best, width, height, minSide);
  }
  return _saliencyWindow(dist, r, g, b, width, height, minSide);
}

double _blobScore(_Blob blob, int width, int height, double minSide) {
  final areaFrac = blob.area / (width * height);
  if (areaFrac < 0.0015 || areaFrac > 0.65) return 0;
  final wFrac = blob.w / minSide;
  final hFrac = blob.h / minSide;
  if (wFrac < 0.04 || hFrac < 0.04) return 0;
  final aspect = blob.h / blob.w;
  final solidity = blob.area / (blob.w * blob.h);
  if (solidity < 0.18) return 0; // branches, scattered petals
  // Person-like shape: tall (full figure) or compact (face/head).
  // A wide band (canopy, ground, horizon) is scenery, not subject.
  final double shape;
  if (aspect >= 1.1) {
    shape = 1.0;
  } else if (aspect >= 0.75) {
    shape = 0.85;
  } else if (aspect >= 0.5) {
    shape = 0.45;
  } else {
    shape = 0.12;
  }
  var score = math.sqrt(areaFrac) * shape * (0.45 + solidity) * blob.bonus;
  // A near-perfect solid rectangle is a backdrop panel the figure
  // stands on, never the figure itself.
  if (solidity > 0.72 && blob.w > minSide * 0.55 && blob.h > minSide * 0.55) {
    score *= 0.15;
  }
  // A blob that only starts in the lower half is legs, not a person:
  // the whole figure (head included) must win over it.
  if (blob.minY > height * 0.48) score *= 0.65;
  if (blob.w > width * 0.88) score *= 0.18; // spans the whole width
  if (blob.minY <= 2 && blob.w > width * 0.6) score *= 0.4; // canopy
  if (blob.maxY >= height - 3 && blob.w > width * 0.6) score *= 0.4; // ground
  // Mild centre prior; off-centre subjects still win on shape.
  final cx = (blob.minX + blob.maxX) / 2 / width;
  final cy = (blob.minY + blob.maxY) / 2 / height;
  final centreDist = math.sqrt(math.pow(cx - 0.5, 2) + math.pow(cy - 0.5, 2));
  score *= 1.12 - 0.35 * centreDist;
  // A blob already filling the frame needs no zoom hunt.
  if (wFrac > 0.9 && hFrac > 0.9) score *= 0.6;
  return score;
}

SmartCrop _frameBlob(_Blob blob, int width, int height, double minSide) {
  final aspect = blob.h / blob.w;
  final double sidePx;
  final double centerXPx;
  final double centerYPx;
  if (aspect >= 1.35) {
    // Tall figure: frame head + upper body, not the whole body
    // shrunk into the circle.
    sidePx = math.max(blob.w * 1.8, blob.h * 0.48);
    centerXPx = (blob.minX + blob.maxX) / 2;
    centerYPx = blob.minY - sidePx * 0.10 + sidePx / 2;
  } else {
    // Compact subject (face/head): centred, breathing room, lifted
    // slightly so eyes sit above the circle's middle.
    sidePx = math.max(blob.w, blob.h) * 1.5;
    centerXPx = (blob.minX + blob.maxX) / 2;
    centerYPx = (blob.minY + blob.maxY) / 2 - sidePx * 0.04;
  }
  final side = (sidePx / minSide).clamp(0.34, 1.0);
  final half = side * minSide / 2;
  final cx = centerXPx.clamp(half, math.max(half, width - half));
  final cy = centerYPx.clamp(half, math.max(half, height - half));
  return SmartCrop(centerX: cx / width, centerY: cy / height, side: side);
}

/// No person-like blob: the densest saliency window at a moderate
/// zoom, still better than the whole huge original in the circle.
SmartCrop _saliencyWindow(
  Float64List dist,
  Float64List r,
  Float64List g,
  Float64List b,
  int width,
  int height,
  double minSide,
) {
  final n = width * height;
  final sal = Float64List(n);
  var total = 0.0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = y * width + x;
      final mx = math.max(r[i], math.max(g[i], b[i]));
      final mn = math.min(r[i], math.min(g[i], b[i]));
      final sat = mx > 0 ? (mx - mn) / mx : 0.0;
      var grad = 0.0;
      if (x > 0 && x < width - 1) {
        grad += (dist[i + 1] - dist[i - 1]).abs();
      }
      if (y > 0 && y < height - 1) {
        grad += (dist[i + width] - dist[i - width]).abs();
      }
      sal[i] = 0.55 * dist[i] + 0.25 * sat + 0.45 * math.min(1, grad * 2);
      total += sal[i];
    }
  }
  if (total <= 0) return SmartCrop.center;
  // Integral image for window mass.
  final integ = Float64List((width + 1) * (height + 1));
  for (var y = 0; y < height; y++) {
    var rowSum = 0.0;
    for (var x = 0; x < width; x++) {
      rowSum += sal[y * width + x];
      integ[(y + 1) * (width + 1) + x + 1] =
          integ[y * (width + 1) + x + 1] + rowSum;
    }
  }
  double mass(int x, int y, int s) {
    final x2 = math.min(width, x + s), y2 = math.min(height, y + s);
    return integ[y2 * (width + 1) + x2] -
        integ[y * (width + 1) + x2] -
        integ[y2 * (width + 1) + x] +
        integ[y * (width + 1) + x];
  }

  var bestScore = -1e9;
  var best = SmartCrop.center;
  for (final sf in [0.55, 0.7, 0.85, 1.0]) {
    final s = (minSide * sf).round();
    final step = math.max(2, s ~/ 10);
    for (var y = 0; y + s <= height; y += step) {
      for (var x = 0; x + s <= width; x += step) {
        final m = mass(x, y, s);
        final massFrac = m / total;
        final density = (m / (s * s)) / (total / n);
        final score =
            1.15 * massFrac +
            0.6 * math.log(math.max(density, 0.01)) -
            0.3 * sf;
        if (score > bestScore) {
          bestScore = score;
          best = SmartCrop(
            centerX: (x + s / 2) / width,
            centerY: (y + s / 2) / height,
            side: sf,
          );
        }
      }
    }
  }
  return best;
}

List<bool> _erode(List<bool> mask, int width, int height) {
  final out = List<bool>.filled(width * height, false);
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      final i = y * width + x;
      out[i] =
          mask[i] &&
          mask[i - 1] &&
          mask[i + 1] &&
          mask[i - width] &&
          mask[i + width];
    }
  }
  return out;
}

List<_Blob> _blobs(List<bool> mask, int width, int height, double bonus) {
  final seen = List<bool>.filled(width * height, false);
  final out = <_Blob>[];
  final stack = <int>[];
  for (var start = 0; start < width * height; start++) {
    if (!mask[start] || seen[start]) continue;
    var minX = width, minY = height, maxX = 0, maxY = 0, area = 0;
    stack
      ..clear()
      ..add(start);
    seen[start] = true;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      final x = i % width, y = i ~/ width;
      area++;
      if (x < minX) minX = x;
      if (x > maxX) maxX = x;
      if (y < minY) minY = y;
      if (y > maxY) maxY = y;
      for (final j in [i - 1, i + 1, i - width, i + width]) {
        if (j < 0 || j >= width * height || seen[j] || !mask[j]) continue;
        // No wrap across rows.
        if ((j % width - x).abs() > 1) continue;
        seen[j] = true;
        stack.add(j);
      }
    }
    if (area >= 12) out.add(_Blob(minX, minY, maxX, maxY, area, bonus));
  }
  return out;
}
