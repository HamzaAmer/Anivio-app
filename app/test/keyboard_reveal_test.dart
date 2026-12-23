// Keyboard covering the focused field (forgot-password video
// 2026-12-23): the shell reveal scrolls it above the keyboard.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/design/anivio_sheet.dart';

void main() {
  testWidgets('focused field scrolls above keyboard inset', (t) async {
    t.view.physicalSize = const Size(402, 874);
    t.view.devicePixelRatio = 1.0;
    addTearDown(t.view.reset);
    final focus = FocusNode();
    Widget host(double inset) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(402, 874),
          viewInsets: EdgeInsets.only(bottom: inset),
        ),
        child: Material(
          child: AnivioKeyboardReveal(
            child: SingleChildScrollView(
              padding: EdgeInsets.only(bottom: 36 + inset),
              child: Column(
                children: [
                  const SizedBox(height: 700),
                  TextField(focusNode: focus),
                  const SizedBox(height: 60),
                  const Text('إرسال'),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(host(0));
    focus.requestFocus();
    await t.pump();
    await t.pumpWidget(host(336));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    final field = t.getRect(find.byType(TextField));
    expect(field.bottom, lessThanOrEqualTo(874 - 336 - 40));
  });
}
