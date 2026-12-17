// Thmanyah Sans replaces Tajawal as the Arabic face: it registers from
// the embedded base64 data, and weight 800 renders the 700 outlines
// (the family has no real 800; the design maps 800 -> 700).
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_tokens.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

double _width(FontWeight weight, {String family = thmanyahSansFamily}) {
  final painter = TextPainter(
    text: TextSpan(
      text: 'أنيفيو مشاهدة الأنمي',
      style: TextStyle(fontFamily: family, fontSize: 20, fontWeight: weight),
    ),
    textDirection: TextDirection.rtl,
  )..layout();
  return painter.width;
}

void main() {
  setUpAll(loadThmanyahSans);

  test('the Arabic token names Thmanyah Sans, Latin stays Inter', () {
    expect(AnivioType.arabicFace, 'ThmanyahSans');
    expect(AnivioType.latinFace, 'Inter');
  });

  test('Arabic text measures with the embedded face, not a fallback', () {
    // A missing family falls back to the test font, whose widths differ.
    expect(_width(FontWeight.w400), isNot(_width(FontWeight.w400, family: 'NoSuchFace')));
    expect(_width(FontWeight.w400), greaterThan(0));
  });

  test('weight 800 renders the 700 outlines, 900 is its own face', () {
    expect(_width(FontWeight.w800), _width(FontWeight.w700));
    expect(_width(FontWeight.w900), isNot(_width(FontWeight.w700)));
    expect(_width(FontWeight.w500), isNot(_width(FontWeight.w400)));
  });
}
