// Global light appearance: translucent-white floor, visible
// progress tracks, light poster placeholder, Mia greeting bidi.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart' show miaGreetingLine;
import 'package:anivio/data/my_list.dart';
import 'package:anivio/design/anivio_palette.dart';
import 'package:anivio/screens/real_data_widgets.dart' show CoverImage;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => anivioLightMode = false);

  test('translucent white floors at ~14% ink in light, exact in dark', () {
    anivioLightMode = false;
    expect(anivioTone(0x14FFFFFF), const Color(0x14FFFFFF));

    anivioLightMode = true;
    // Weakest border/track whites (8%, 12%, 15%) all clear the floor.
    for (final argb in [0x14FFFFFF, 0x1FFFFFFF, 0x26FFFFFF]) {
      final c = anivioTone(argb);
      expect(c.a, closeTo(0.14, 0.001), reason: '$argb');
      expect(c.r, closeTo(AnivioLight.ink.r, 0.001));
    }
    // Stronger whites keep their scaled alpha above the floor.
    expect(anivioTone(0x59FFFFFF).a, greaterThan(0.14));
    // Gradient fade stops below border strength still fade out.
    expect(anivioTone(0x0DFFFFFF).a, lessThan(0.14));
    // Opaque progress track reads on the light background.
    expect(anivioTone(0xFF2A2A31), const Color(0xFFCFC3CB));
  });

  testWidgets('poster fallback is light in light mode', (t) async {
    anivioLightMode = true;
    await t.pumpWidget(
      const MaterialApp(
        home: SizedBox(width: 80, height: 120, child: CoverImage('')),
      ),
    );
    final box = t.widget<ColoredBox>(
      find
          .descendant(
            of: find.byType(CoverImage),
            matching: find.byType(ColoredBox),
          )
          .first,
    );
    expect(box.color, AnivioLight.surfaceRaised);
  });

  test(
    'Mia greeting isolates and truncates the title, not the sentence',
    () async {
      SharedPreferences.setMockInitialValues({});
      const longTitle =
          'The Extremely Long English Title Of A Work 2: Electric Boogaloo';
      await myList.set(
        const ListEntry(
          id: 99001,
          manga: false,
          title: longTitle,
          cover: '',
          status: 'watching',
          genres: ['Action'],
        ),
      );
      addTearDown(() => myList.remove(99001));

      var sawTitle = false;
      for (var i = 0; i < 600; i++) {
        final line = miaGreetingLine(
          now: DateTime(2026, 12, 16, 21).add(Duration(seconds: i)),
        );
        final start = line.indexOf('\u2066');
        if (start < 0) continue;
        sawTitle = true;
        final end = line.indexOf('\u2069', start);
        expect(end, greaterThan(start), reason: line);
        final isolated = line.substring(start + 1, end);
        // Title truncated on its own (<=30 runes incl. ellipsis)…
        expect(isolated.runes.length, lessThanOrEqualTo(30), reason: line);
        expect(isolated.endsWith('…'), isTrue, reason: line);
        // …and the Arabic sentence around it survives whole.
        expect(line.substring(end + 1).trim(), isNotEmpty, reason: line);
        expect(line, isNot(contains(longTitle)));
      }
      expect(sawTitle, isTrue);
    },
  );
}
