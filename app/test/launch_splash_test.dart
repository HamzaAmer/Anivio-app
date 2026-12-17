// The cold-start opening (approved anivio-app-opening-preview):
// sakura eclipse reveal, welcome with no buttons, auto-enter home at
// ~3.4s (750ms hold added 2026-12-15), always in full — no
// tap-to-skip; reduced motion is a static logo and a plain
// fade. These tests pin the behaviour and timings, not the visuals.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:anivio/screens/launch_splash.dart';

void main() {
  testWidgets('auto-completes: welcome shows, no buttons, home by ~3.4s', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: LaunchGate(child: Text('home'))),
    );
    await tester.pump();
    expect(find.byType(LaunchSplash), findsOneWidget);
    expect(find.text('home'), findsOneWidget);

    // The welcome copy is the preview's, and there are no buttons.
    expect(find.text('أهلاً بك في'), findsOneWidget);
    expect(
      find.text(
        'أنمي ومانجا ومانهوا بترجمة عربية،\n'
        'ومكتبتك وتقدمك معك وين ما كنت.',
      ),
      findsOneWidget,
    );
    for (final letter in ['A', 'n', 'i', 'v', 'o']) {
      expect(find.text(letter), findsWidgets);
    }
    expect(find.byType(ElevatedButton), findsNothing);
    expect(find.byType(TextButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(IconButton), findsNothing);

    // Still opening at 2s and through the 750ms hold; home enters
    // at 2.99s under the fading splash, which leaves at 3.41s.
    await tester.pump(const Duration(milliseconds: 2000));
    expect(find.byType(LaunchSplash), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(LaunchSplash), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('welcome texts carry no debug underline', (tester) async {
    // Regression (device 2026-12-15): the splash overlays the shell,
    // outside its Material, so the welcome inherited MaterialApp's
    // debug text style — yellow double underlines. It must provide
    // its own Material + DefaultTextStyle(decoration: none).
    await tester.pumpWidget(
      const MaterialApp(home: LaunchGate(child: Text('home'))),
    );
    await tester.pump();
    final greet = find.text('أهلاً بك في');
    expect(greet, findsOneWidget);
    expect(
      find.ancestor(of: greet, matching: find.byType(Material)),
      findsWidgets,
    );
    final style = DefaultTextStyle.of(tester.element(greet)).style;
    expect(style.decoration, TextDecoration.none);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a tap does not skip: the opening plays in full', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: LaunchGate(child: Text('home'))),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LaunchSplash), findsOneWidget);

    await tester.tap(find.byType(LaunchSplash));
    await tester.pump();
    expect(find.byType(LaunchSplash), findsOneWidget);

    // It still completes on its own schedule.
    await tester.pump(const Duration(milliseconds: 3200));
    await tester.pump();
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('reduced motion: static welcome, plain fade after 950ms', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: LaunchGate(child: Text('home')),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(LaunchSplash), findsOneWidget);
    expect(find.text('أهلاً بك في'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(LaunchSplash), findsOneWidget);
    // 950ms hold, then the 350ms plain fade.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LaunchSplash), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('reduced motion: a tap does not skip either', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: LaunchGate(child: Text('home')),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byType(LaunchSplash));
    await tester.pump();
    expect(find.byType(LaunchSplash), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.byType(LaunchSplash), findsNothing);
  });

  testWidgets('a first run gets no splash over the walkthrough', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LaunchGate(splash: false, child: Text('walkthrough')),
      ),
    );
    await tester.pump();
    expect(find.byType(LaunchSplash), findsNothing);
    expect(find.text('walkthrough'), findsOneWidget);
  });

  testWidgets('capsule-style reveal waits for the hand-over, then rises', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: LaunchGate(
          child: LaunchEntranceReveal(
            delay: Duration(milliseconds: 500),
            dy: 26,
            child: Text('capsule'),
          ),
        ),
      ),
    );
    await tester.pump();
    double opacity() => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.text('capsule'),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;
    // Hidden behind the opening, still hidden just after home enters
    // at 2.99s (the .5s delay), visible once it has risen.
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 2400));
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));
    expect(opacity(), 1);
  });
}
