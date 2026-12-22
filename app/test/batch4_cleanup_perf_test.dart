// Batch 4: dead-code deletion, honest version defaults, terminology
// guards, https-only avatars, quadratic-append dedupe, Mia writing
// cap/resume, and the runtime-relabelled Thmanyah 800 face.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/bug_report.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/search_merge.dart';
import 'package:anivio/design/mia_writing.dart';
import 'package:anivio/screens/new_shell.dart';
import 'package:anivio/screens/real_data_widgets.dart';
import 'package:anivio/theme/thmanyah_font_data.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('dead routes are gone: no discover, no guest', () {
    final routes = newRoutes((_) {});
    expect(routes.containsKey('discover'), isFalse);
    expect(routes.containsKey('guest'), isFalse);
    expect(routes.containsKey('search'), isTrue);
    expect(routes.containsKey('reader'), isTrue);
  });

  test('version defaults match the published baseline, not stale', () {
    // pubspec.yaml: 0.1.4+16 (published v0.1.4). A build without
    // --dart-define must claim that, never the old 0.1.18+13.
    expect(anivioAppVersion, '0.1.4');
    expect(anivioBuildNumber, '16');
  });

  test('SearchDedupe keys only the new page and drops twins', () {
    final dedupe = SearchDedupe()
      ..reset([const Media('Solo Leveling', '', manga: true)]);
    final fresh = dedupe.fresh([
      const Media('Solo Leveling', '', id: 99, manga: true),
      const Media('Omniscient Reader', '', manga: true),
    ]);
    expect(fresh.map((m) => m.name), ['Omniscient Reader']);
    // A second page with the same work stays deduped.
    expect(
      dedupe.fresh([const Media('Omniscient Reader', '', manga: true)]),
      isEmpty,
    );
  });

  test('relabelFontWeight makes a well-formed 800 from the 700 face', () {
    final original = base64Decode(thmanyahSans700Base64);
    final relabelled = relabelFontWeight(original, 800);
    expect(relabelled.length, original.length);
    final view = ByteData.view(relabelled.buffer);
    final numTables = view.getUint16(4);
    int? os2;
    for (var i = 0; i < numTables; i++) {
      final record = 12 + i * 16;
      final tag = String.fromCharCodes(relabelled.sublist(record, record + 4));
      if (tag == 'OS/2') os2 = view.getUint32(record + 8);
    }
    expect(os2, isNotNull);
    expect(view.getUint16(os2! + 4), 800);
    // Whole-font checksum (with checkSumAdjustment) is the sfnt magic.
    var sum = 0;
    for (var i = 0; i < relabelled.length; i += 4) {
      var word = 0;
      for (var k = 0; k < 4; k++) {
        word =
            (word << 8) | (i + k < relabelled.length ? relabelled[i + k] : 0);
      }
      sum = (sum + word) & 0xFFFFFFFF;
    }
    expect(sum, 0xB1B0AFBA);
    // Garbage in, garbage out (unchanged).
    expect(relabelFontWeight(Uint8List.fromList([1, 2]), 800), [1, 2]);
  });

  test('custom avatar URL is https-only in the store', () async {
    SharedPreferences.setMockInitialValues({});
    await historyStore.setAvatar(index: 1, url: 'http://example.com/a.jpg');
    expect(historyStore.avatarUrl, isNull);
    await historyStore.setAvatar(index: 1, url: 'https://example.com/a.jpg');
    expect(historyStore.avatarUrl, 'https://example.com/a.jpg');
  });

  testWidgets('AvatarImage never loads a cleartext custom URL', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: AvatarImage(index: 0, url: 'http://example.com/a.jpg'),
      ),
    );
    await t.pump();
    // Preset asset (now real JPEG bytes) instead of a network image.
    expect(find.byType(Image), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('long Mia reply finishes within the writing cap', (t) async {
    var done = false;
    final text = List.filled(300, 'كلمة').join(' ');
    await t.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: SingleChildScrollView(
            child: MiaWritingText(
              text: text,
              style: const TextStyle(fontSize: 15, height: 1.75),
              onDone: () => done = true,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 12 && !done; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    // Cap: descend + <=4.2s writing + return, never the old ~11s.
    expect(done, isTrue);
  });

  testWidgets('Mia writing resumes from saved progress', (t) async {
    var done = false;
    double? reported;
    final text = List.filled(60, 'كلمة').join(' ');
    await t.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: MiaWritingText(
            text: text,
            style: const TextStyle(fontSize: 15, height: 1.75),
            initialProgress: 0.95,
            onProgress: (v) => reported = v,
            onDone: () => done = true,
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump();
    expect(done, isTrue);
    expect(reported, isNotNull);
  });
}
