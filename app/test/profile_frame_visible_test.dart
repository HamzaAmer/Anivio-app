import 'package:anivio/screens/rewards_widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('equipped frame blooms outside the avatar', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.rtl,
        child: Center(
          child: FramedAvatar(
            size: 86,
            frameId: 'frame_gen_01',
            child: ColoredBox(color: Color(0xFF333333)),
          ),
        ),
      ),
    );
    await tester.pump();
    // The frame artwork must extend well past the avatar circle:
    // at the old 1.28x box the hole clip ate the decoration ring
    // and only its tips showed (Hamza: frame invisible outside).
    final image = tester.getSize(find.byType(Image));
    expect(image.width, greaterThan(86 * 1.4));
    expect(image.height, greaterThan(86 * 1.4));
  });
}
