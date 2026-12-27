// Smart avatar framing: the subject is framed automatically —
// the user is never forced to pinch-zoom a huge original by hand.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:anivio/data/avatar_smart_crop.dart';

Uint8List _image(
  int w,
  int h,
  List<int> bg,
  void Function(void Function(int, int, List<int>)) paint,
) {
  final rgba = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    rgba.setRange(i * 4, i * 4 + 4, [...bg, 255]);
  }
  paint((x, y, c) {
    if (x < 0 || y < 0 || x >= w || y >= h) return;
    rgba.setRange((y * w + x) * 4, (y * w + x) * 4 + 4, [...c, 255]);
  });
  return rgba;
}

void _rect(
  void Function(int, int, List<int>) p,
  int x0,
  int y0,
  int x1,
  int y1,
  List<int> c,
) {
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      p(x, y, c);
    }
  }
}

void main() {
  test('small dark figure lower-right in pale scene is framed, not the canopy or ground', () {
    // Portrait 90x160 like the Pinterest art Hamza sent: pink canopy
    // top, pale empty middle, dark figure lower right, pink ground.
    final rgba = _image(90, 160, [245, 232, 230], (p) {
      _rect(p, 0, 0, 90, 34, [225, 70, 120]); // canopy band
      _rect(p, 0, 140, 90, 160, [200, 60, 105]); // ground band
      _rect(p, 56, 78, 74, 138, [35, 32, 36]); // figure
      _rect(p, 50, 72, 80, 80, [35, 32, 36]); // hat
    });
    final crop = smartAvatarCrop(rgba, 90, 160);
    // Zoomed in well past the whole original…
    expect(crop.side, lessThan(0.65));
    // …centred on the figure (x ≈ 65/90), upper body (y ≈ 72–105/160).
    expect(crop.centerX, greaterThan(0.58));
    expect(crop.centerY, inInclusiveRange(0.42, 0.68));
  });

  test('compact centred face is framed with breathing room', () {
    final rgba = _image(120, 120, [240, 240, 242], (p) {
      _rect(p, 42, 30, 78, 78, [238, 195, 165]); // skin
      _rect(p, 38, 22, 82, 38, [40, 35, 60]); // hair
    });
    final crop = smartAvatarCrop(rgba, 120, 120);
    expect(crop.centerX, closeTo(0.5, 0.08));
    expect(crop.centerY, inInclusiveRange(0.36, 0.56));
    expect(crop.side, inInclusiveRange(0.4, 0.85));
  });

  test('off-centre subject in landscape is found', () {
    final rgba = _image(160, 90, [235, 238, 240], (p) {
      _rect(p, 112, 18, 140, 78, [45, 40, 70]);
    });
    final crop = smartAvatarCrop(rgba, 160, 90);
    expect(crop.centerX, greaterThan(0.68));
    expect(crop.side, lessThan(0.8));
  });

  test('uniform image falls back to centre, no crash', () {
    final rgba = _image(64, 64, [120, 120, 120], (_) {});
    final crop = smartAvatarCrop(rgba, 64, 64);
    expect(crop.centerX, closeTo(0.5, 0.2));
    expect(crop.centerY, closeTo(0.5, 0.2));
  });
}
