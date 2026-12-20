import 'package:anivio/design/mia_character.dart';
import 'package:anivio/design/mia_writing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child, {bool reduced = false}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(disableAnimations: reduced),
    child: Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Padding(padding: const EdgeInsets.all(20), child: child),
      ),
    ),
  ),
);

const _text = 'آخر حلقة شاهدتها كانت الحلقة الثانية عشرة من هذا العمل الجميل';
const _style = TextStyle(fontSize: 15, height: 1.75, color: Color(0xFF15151B));

void main() {
  testWidgets('Mia writes word by word, then finishes', (t) async {
    var done = false;
    await t.pumpWidget(
      _host(
        MiaWritingText(
          text: _text,
          style: _style,
          onDone: () => done = true,
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 700));
    // Mid-write: Mia herself is present in writing state.
    expect(find.byType(MiaCharacter), findsOneWidget);
    final mia = t.widget<MiaCharacter>(find.byType(MiaCharacter));
    expect(mia.state, MiaCharacterState.writing);
    expect(done, isFalse);
    await t.pump(const Duration(seconds: 6));
    await t.pump();
    expect(done, isTrue);
    expect(find.byType(MiaCharacter), findsNothing);
    expect(find.textContaining('الثانية عشرة'), findsWidgets);
  });

  testWidgets('tap bubble reveals full reply instantly', (t) async {
    var done = false;
    await t.pumpWidget(
      _host(
        MiaWritingText(
          text: _text,
          style: _style,
          onDone: () => done = true,
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.byType(MiaWritingText));
    await t.pump();
    expect(done, isTrue);
    expect(find.byType(MiaCharacter), findsNothing);
  });

  testWidgets('reduced motion shows reply at once, no writing Mia', (t) async {
    await t.pumpWidget(
      _host(
        const MiaWritingText(text: _text, style: _style),
        reduced: true,
      ),
    );
    await t.pump();
    expect(find.byType(MiaCharacter), findsNothing);
    expect(find.textContaining('الثانية عشرة'), findsWidgets);
  });

}
