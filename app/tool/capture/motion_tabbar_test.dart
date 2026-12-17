// Frame harness: the bottom bar's indicator sliding, icon scaling as it lands.
//   flutter test tool/capture/motion_tabbar_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/glass/app_glass.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/glass/glass_tab_bar.dart';

import 'motion_common.dart';

class _Host extends StatefulWidget {
  const _Host();
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int _i = 0;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFF050505),
        body: AppGlassLayer(
          child: Stack(
            children: [
              const Positioned.fill(
                child: ColoredBox(color: Color(0xFF0B0B0E)),
              ),
              Positioned(
                left: 16,
                right: 16,
                bottom: 18,
                child: GlassTabBar(
                  index: _i,
                  onChanged: (v) => setState(() => _i = v),
                ),
              ),
            ],
          ),
        ),
      );
}

void main() {
  testWidgets('tab bar indicator, frame by frame', (tester) async {
    await loadFonts();
    tester.view.physicalSize = const Size(402, 874);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Thmanyah Sans'),
          home: Localizations(
            locale: Locale('ar'),
            delegates: [DefaultWidgetsLocalizations.delegate],
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: _Host(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final sink = FrameSink(tester, key, '/downloads/motion-tabbar');
    await sink.run(8);

    // Slot geometry mirrors the bar: 8px pad, five equal slots, RTL.
    const w = 402.0, pad = 8.0;
    const slot = (w - pad * 2) / 5;
    double cx(int f) => (w - pad - slot) - f * slot + slot / 2;

    for (final target in [2, 0, 4]) {
      await tester.tapAt(Offset(cx(target), 874 - 18 - 34));
      await sink.run(20);
    }
    debugPrint('frames: ${sink.n}');
  });
}
