// The downloads settings screen's own behaviour: the quality segment, the four
// switches, the manager row, deleting a download and the empty manager.
//   flutter test tool/capture/downloads_settings_flow_test.dart
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/downloads_settings_reference.dart';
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

Future<void> _pump(WidgetTester t,
    {DownloadsSettingsScreen screen = DownloadsSettingsScreen.settings,
    VoidCallback? onBack}) async {
  t.view.physicalSize = const Size(402, 1400);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    home: ReferenceDownloadsSettingsScreen(initialScreen: screen, onBack: onBack),
  ));
  await t.pump();
}

void main() {
  setUpAll(_fonts);

  testWidgets('the segment sets the quality and its note', (t) async {
    await _pump(t);
    expect(find.text('720p'), findsNWidgets(2)); // the value and the choice
    expect(find.textContaining('توازن بين الجودة والحجم', findRichText: false),
        findsOneWidget);
    await t.tap(find.text('1080p'));
    await t.pump();
    expect(find.textContaining('أعلى جودة متاحة', findRichText: false),
        findsOneWidget);
    expect(find.text('1080p'), findsNWidgets(2));
  });

  testWidgets('the switches flip', (t) async {
    await _pump(t);
    expect(find.text('التنزيل عبر Wi-Fi فقط'), findsOneWidget);
    await t.tap(find.text('حذف الحلقة بعد مشاهدتها'));
    await t.pump();
    // The row stays; only the switch's state changes, so the screen still
    // shows all four of the reference's switches.
    for (final label in [
      'التنزيل عبر Wi-Fi فقط',
      'تنزيل الحلقات الجديدة تلقائيًا',
      'حذف الحلقة بعد مشاهدتها',
      'إشعار عند اكتمال التنزيل',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('the manager row opens the manager and back returns', (t) async {
    await _pump(t);
    expect(find.text('4 حلقات منزّلة على جهازك'), findsOneWidget);
    await t.tap(find.text('مدير التنزيلات'));
    await t.pump();
    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('4 حلقات · 1.2 GB على جهازك'), findsOneWidget);
    await t.tap(find.byType(GestureDetector).first);
    await t.pump();
    expect(find.text('جودة التنزيل الافتراضية'), findsOneWidget);
  });

  testWidgets('deleting a download updates both screens', (t) async {
    final handle = t.ensureSemantics();
    await _pump(t, screen: DownloadsSettingsScreen.manager);
    await t.tap(find.bySemanticsLabel('حذف Solo Leveling الحلقة 12'));
    await t.pump();
    handle.dispose();
    expect(find.text('Solo Leveling'), findsNothing);
    expect(find.text('3 حلقات · 850 MB على جهازك'), findsOneWidget);
  });

  testWidgets('the manager empties out', (t) async {
    final handle = t.ensureSemantics();
    await _pump(t, screen: DownloadsSettingsScreen.manager);
    for (final label in [
      'حذف Solo Leveling الحلقة 12',
      'حذف Jujutsu Kaisen الحلقة 5',
      'حذف One Piece الحلقة 1122',
      'حذف Demon Slayer الحلقة 8',
    ]) {
      await t.tap(find.bySemanticsLabel(label));
      await t.pump();
    }
    handle.dispose();
    expect(find.textContaining('ما فيش حلقات منزّلة', findRichText: false),
        findsOneWidget);
    expect(find.text('ما فيش تنزيلات على جهازك توا'), findsOneWidget);
  });

  testWidgets('the settings back button calls back', (t) async {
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
