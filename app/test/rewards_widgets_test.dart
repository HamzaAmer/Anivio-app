import 'package:anivio/data/rewards.dart';
import 'package:anivio/screens/rewards_widgets.dart';
import 'package:anivio/screens/store_reference.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

RewardsState _demo() => RewardsState.fromJson({
  'balance': 420,
  'streak_days': 6,
  'cap_used': 0,
  'quests': {'episode': false, 'chapter': true, 'comment': false},
  'inventory': ['mia_calm'],
  'equipped': {'mia_motion': 'mia_calm', 'title_id': 'title_beginning'},
  'titles_unlocked': ['title_beginning', 'title_first_complete'],
  'stats': {
    'episodes': 87,
    'chapters': 142,
    'completed': 4,
    'comments': 12,
    'streak': 6,
  },
  'weekly_points': 214,
  'week_days_left': 3,
});

Widget _host(Widget child) => Directionality(
  textDirection: TextDirection.rtl,
  child: MediaQuery(
    data: const MediaQueryData(size: Size(402, 874)),
    child: child,
  ),
);

void main() {
  setUp(() => rewardsState.value = _demo());
  tearDown(() {
    rewardsState.value = null;
    companionOverride.value = null;
  });

  testWidgets('store shows preview items and balance', (tester) async {
    await tester.pumpWidget(_host(const ReferenceStoreScreen()));
    await tester.pump();
    // No emoji in UI (Hamza): drawn icon + plain title text.
    expect(find.text('متجر البتلات '), findsOneWidget);
    expect(find.text(' 420 بتلة معاك'), findsOneWidget);
    expect(find.text('إطار الساكورا'), findsOneWidget);
    // Several frames cost 200 now; scope the price to Sakura's row.
    expect(
      find.descendant(
        of: find
            .ancestor(of: find.text('إطار الساكورا'), matching: find.byType(Row))
            .first,
        matching: find.text(' 200'),
      ),
      findsOneWidget,
    );
    expect(find.text('إطارات الصورة'), findsOneWidget);
    expect(find.text('حركات المساعدة'), findsOneWidget);
    // Companions are earned by achievements: no store section.
    expect(find.text('الرفقاء'), findsNothing);
    expect(find.text('كاي'), findsNothing);
  });

  testWidgets('companion initial category falls back to frames', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const ReferenceStoreScreen(initialCategory: RewardCategory.companion),
      ),
    );
    await tester.pump();
    expect(find.text('إطار الساكورا'), findsOneWidget);
    expect(find.text('الرفقاء'), findsNothing);
  });

  testWidgets('titles show locked progress and chosen', (tester) async {
    await tester.pumpWidget(_host(const ReferenceTitlesScreen()));
    await tester.pump();
    expect(find.text('الألقاب '), findsOneWidget);
    expect(find.text('مختار '), findsOneWidget);
    expect(find.text('واصل 6 من 7'), findsOneWidget);
  });

  testWidgets('home strip chips (quests live in More)', (tester) async {
    await tester.pumpWidget(
      _host(RewardsHomeStrip(onOpenStore: () {}, onOpenTitles: () {})),
    );
    await tester.pump();
    expect(find.text('420 بتلة'), findsOneWidget);
    expect(find.text('سلسلة 6 أيام'), findsOneWidget);
    expect(find.text('مهام اليوم'), findsNothing);
  });
}
