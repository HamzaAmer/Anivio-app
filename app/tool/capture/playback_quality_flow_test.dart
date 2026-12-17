// The playback and quality screen's own behaviour: the two segments, the five
// switches, the data saver's cap and the subtitle preview.
//   flutter test tool/capture/playback_quality_flow_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/playback_quality_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

Future<void> _fonts() async {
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

Future<void> _pump(WidgetTester t, {VoidCallback? onBack}) async {
  t.view.physicalSize = const Size(402, 2000);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: ReferencePlaybackQualityScreen(onBack: onBack),
  ));
  await t.pump();
}

void main() {
  setUpAll(_fonts);

  testWidgets('the quality segment sets the value and its note', (t) async {
    await _pump(t);
    expect(find.text('تلقائي يختار أفضل جودة تناسب سرعة نتّك لحظة بلحظة.'),
        findsOneWidget);
    await t.tap(find.text('1080p'));
    await t.pump();
    expect(
        find.text('كل حلقة تبدأ بجودة 1080p، وتقدر تغيّرها من المشغّل في أي وقت.'),
        findsOneWidget);
  });

  testWidgets('the speed segment sets its value', (t) async {
    await _pump(t);
    expect(find.text('1×'), findsNWidgets(2)); // the caption and the choice
    await t.tap(find.text('1.5×'));
    await t.pump();
    expect(find.text('1.5×'), findsNWidgets(2));
  });

  testWidgets('data saver caps the quality and dims its choices', (t) async {
    await _pump(t);
    await t.tap(find.text('وضع توفير البيانات'));
    await t.pump();
    expect(find.textContaining('وضع توفير البيانات مفعّل', findRichText: false),
        findsOneWidget);
    // The capped choices are still drawn, but they take no taps.
    await t.tap(find.text('1080p'), warnIfMissed: false);
    await t.pump();
    expect(find.textContaining('وضع توفير البيانات مفعّل', findRichText: false),
        findsOneWidget);
  });

  testWidgets('switching the subtitles off dims their segment and hides the line',
      (t) async {
    await _pump(t);
    // The caption row's value and the segment's own choice both read متوسط.
    expect(find.text('متوسط'), findsNWidgets(2));
    await t.tap(find.text('إظهار الترجمة'));
    await t.pump();
    expect(find.text('الترجمة مخفية'), findsOneWidget);
    // The caption chip fades to nothing while the segment only dims.
    expect(find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0),
        findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.36),
        findsOneWidget);
  });

  testWidgets('the subtitle size changes the caption line', (t) async {
    await _pump(t);
    final before = t.widget<Text>(find.text('لن أتراجع… هذه هي قوتي الحقيقية!'));
    expect(before.style?.fontSize, 16);
    await t.tap(find.text('كبير'));
    await t.pump();
    final after = t.widget<Text>(find.text('لن أتراجع… هذه هي قوتي الحقيقية!'));
    expect(after.style?.fontSize, 20);
  });

  testWidgets('the back button calls back', (t) async {
    var backs = 0;
    await _pump(t, onBack: () => backs++);
    await t.tap(find.byType(GestureDetector).first);
    expect(backs, 1);
  });

  testWidgets('the approved bar carries its five tabs', (t) async {
    await _pump(t);
    for (final label in ['الرئيسية', 'الموسم', 'المجتمع', 'مكتبتي', 'المزيد']) {
      expect(find.text(label), findsOneWidget);
    }
  });
}
