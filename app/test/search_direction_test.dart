// Search field paragraph direction (Hamza, 2026-12-21): typing an
// English title, the space after "one" vanished until "piece" was
// typed. The field was forced RTL, so the neutral trailing space
// collapsed against the last letter. Direction now follows the first
// strong character: Latin LTR (trailing space keeps its width and the
// cursor sits after it), Arabic RTL, mixed keeps its starting side.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/design/anivio_text_direction.dart';
import 'package:anivio/screens/search_reference.dart';

import 'phase3_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('anivioDirectionForText', () {
    test('Latin is LTR, Arabic is RTL, empty keeps the hint RTL', () {
      expect(anivioDirectionForText('One '), TextDirection.ltr);
      expect(anivioDirectionForText('ون '), TextDirection.rtl);
      expect(anivioDirectionForText(''), TextDirection.rtl);
      expect(anivioDirectionForText('  '), TextDirection.rtl);
    });

    test('mixed text keeps the direction it started in', () {
      expect(anivioDirectionForText('One ون بيس '), TextDirection.ltr);
      expect(anivioDirectionForText('ون بيس One '), TextDirection.rtl);
      // Digits and punctuation are neutral and never decide.
      expect(anivioDirectionForText('86: Eighty Six'), TextDirection.ltr);
      expect(anivioDirectionForText('86 ون'), TextDirection.rtl);
    });
  });

  Future<TextField> pumpSearch(WidgetTester t) async {
    SharedPreferences.setMockInitialValues({});
    final view = t.view;
    view.physicalSize = const Size(402, 1400);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
    await t.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        // The app shell is RTL; the field must not inherit it blindly.
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: ReferenceSearchScreen(
            source: FakeBrowseSource(),
            arabic: FakeArabicSource(),
          ),
        ),
      ),
    );
    await t.pump();
    return t.widget<TextField>(find.byType(TextField));
  }

  double caretX(WidgetTester t, int offset) {
    final state = t.state<EditableTextState>(find.byType(EditableText));
    return state.renderEditable
        .getLocalRectForCaret(TextPosition(offset: offset))
        .left;
  }

  testWidgets("'One ' keeps the trailing space and cursor after it", (t) async {
    var field = await pumpSearch(t);
    // Empty: Arabic hint side.
    expect(field.textDirection, TextDirection.rtl);
    expect(field.textAlign, TextAlign.right);

    await t.enterText(find.byType(TextField), 'One');
    await t.pump();
    field = t.widget<TextField>(find.byType(TextField));
    expect(field.textDirection, TextDirection.ltr);
    expect(field.textAlign, TextAlign.left);
    final caretAfterOne = caretX(t, 3);

    // The space alone, with nothing typed after it: it must keep its
    // width and the cursor must sit after it, indefinitely.
    await t.enterText(find.byType(TextField), 'One ');
    await t.pump(const Duration(seconds: 2));
    field = t.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'One ');
    expect(field.controller!.selection.baseOffset, 4);
    expect(field.textDirection, TextDirection.ltr);
    expect(caretX(t, 4), greaterThan(caretAfterOne + 1));

    await t.enterText(find.byType(TextField), 'One piece');
    await t.pump();
    field = t.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'One piece');
    expect(field.textDirection, TextDirection.ltr);
  });

  testWidgets('Arabic query stays RTL and right-aligned', (t) async {
    await pumpSearch(t);
    await t.enterText(find.byType(TextField), 'ون بيس ');
    await t.pump();
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'ون بيس ');
    expect(field.controller!.selection.baseOffset, 7);
    expect(field.textDirection, TextDirection.rtl);
    expect(field.textAlign, TextAlign.right);
  });
}
