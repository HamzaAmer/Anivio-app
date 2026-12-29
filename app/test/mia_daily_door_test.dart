import 'package:anivio/data/mia_daily.dart';
import 'package:anivio/data/models.dart' show Media;
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/rewards.dart' show rewardTitleById;
import 'package:anivio/screens/mia_daily_reference.dart';
import 'package:anivio/screens/nav_args.dart' show PlayerArgs, ReaderArgs;
import 'package:anivio/screens/mia_first_reference.dart'
    show miaFirstGenresReady;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

// 2026-12-26 Sat … 2027-01-01 Fri.
DateTime _day(int offset) => DateTime(2026, 12, 26 + offset, 10);

ListEntry _anime(int id, String title, {String status = 'watching'}) =>
    ListEntry(
      id: id,
      manga: false,
      title: title,
      cover: '',
      status: status,
      genres: const ['Action'],
      totalUnits: 24,
    );

ListEntry _manga(int id, String title) => ListEntry(
  id: id,
  manga: true,
  title: title,
  cover: '',
  status: 'reading',
  genres: const ['Fantasy'],
);

Widget _host(Widget child) => Directionality(
  textDirection: TextDirection.rtl,
  child: MediaQuery(
    data: const MediaQueryData(size: Size(402, 874), disableAnimations: true),
    child: child,
  ),
);

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await tester.pump();
}

void main() {
  group('weekday doors', () {
    test('seven fixed types with preview petals and CTAs', () {
      final expected = [
        (MiaDoorKind.watchNight, 10, 'ابدأ الليلة'),
        (MiaDoorKind.chapter, 5, 'اقرأ الفصل'),
        (MiaDoorKind.memory, 5, 'جاوب ميا'),
        (MiaDoorKind.challenge, 8, 'اقبل التحدي'),
        (MiaDoorKind.prediction, 5, 'سجّل توقعك'),
        (MiaDoorKind.pick, 5, 'شوف اختيارها'),
        (MiaDoorKind.versus, 5, 'صوّت توّا'),
      ];
      for (var i = 0; i < 7; i++) {
        final spec = miaDoorSpecForDate(_day(i));
        expect(spec.kind, expected[i].$1, reason: 'day $i');
        expect(spec.petals, expected[i].$2, reason: 'day $i');
        expect(spec.cta, expected[i].$3, reason: 'day $i');
      }
      expect(miaDoorWeekSpecs.first.weekday, DateTime.saturday);
      expect(miaDoorWeekSpecs.last.weekday, DateTime.friday);
    });
  });

  group('deterministic work pick', () {
    test('current first, same date same work, dropped never', () {
      final entries = [
        _anime(3, 'Planned One', status: 'planned'),
        _anime(1, 'Current A'),
        _anime(2, 'Current B'),
        _anime(4, 'Dropped', status: 'dropped'),
      ];
      final a = pickDoorWork(entries, _day(2));
      final b = pickDoorWork(entries.reversed.toList(), _day(2));
      expect(a, isNotNull);
      expect(a!.id, b!.id);
      expect(a.status, 'watching');
    });

    test('medium filter and empty pool', () {
      expect(pickDoorWork([_anime(1, 'A')], _day(1), manga: true), isNull);
      expect(pickDoorWork(const [], _day(1)), isNull);
    });
  });

  group('content is spoiler-capped and honest', () {
    test('memory question names the ceiling, opinion options only', () {
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(2)), // Monday
        date: _day(2),
        entries: [_anime(1, 'Frieren')],
        lastUnitOf: (_) => 7,
      );
      expect(content.isEmpty, isFalse);
      expect(content.question, contains('Frieren'));
      expect(content.question, contains('7'));
      expect(content.options, hasLength(3));
      expect(content.reactions, hasLength(3));
    });

    test('empty library invents no work or question', () {
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(2)),
        date: _day(2),
        entries: const [],
        lastUnitOf: (_) => 0,
      );
      expect(content.isEmpty, isTrue);
      expect(content.work, isNull);
      expect(content.options, isEmpty);
    });

    test('useLibrary off blocks personalization', () {
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(2)),
        date: _day(2),
        entries: [_anime(1, 'Frieren')],
        lastUnitOf: (_) => 3,
        useLibrary: false,
      );
      expect(content.isEmpty, isTrue);
    });

    test('versus sides are the user work titles, no characters', () {
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(6)), // Friday
        date: _day(6),
        entries: [_anime(1, 'Alpha'), _manga(2, 'Beta')],
        lastUnitOf: (_) => 0,
      );
      expect(content.options, containsAll(['Alpha', 'Beta']));
    });

    test('saturday queues the next two episodes from progress', () {
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(0)),
        date: _day(0),
        entries: [_anime(1, 'Alpha')],
        lastUnitOf: (_) => 4,
      );
      expect(content.nextUnit, 5);
      expect(content.bodyLine, contains('الحلقة 5'));
      expect(content.bodyLine, contains('الحلقة 6'));
    });

    test('thursday pick is a real catalog work, no subs claim', () {
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(5)), // Thursday
        date: _day(5),
        entries: [_anime(1, 'Alpha')],
        lastUnitOf: (_) => 0,
        catalog: const [
          Media('Beta', '', id: 2, genres: ['Action']),
          Media('Gamma', '', id: 3, genres: ['Romance']),
        ],
      );
      expect(content.media?.name, 'Beta');
      expect(content.whyLine, isNot(contains('ترجمة عربية جاهزة')));
    });
  });

  group('catalog recommendation', () {
    test('excludes known works; Frieren only when in catalog', () {
      const catalog = [
        Media('One Piece', '', id: 21, genres: ['Action']),
        Media('Beta', '', id: 2, genres: ['Action']),
      ];
      final pick = pickCatalogRecommendation(
        catalog,
        genresAr: const ['أكشن'],
        excludeTitles: const {'One Piece'},
      );
      expect(pick?.name, 'Beta');
      expect(
        pickCatalogRecommendation(const [], genresAr: const ['أكشن']),
        isNull,
      );
    });
  });

  group('countdown and reminder', () {
    test('until local midnight formats HH:MM:SS', () {
      final left = untilLocalMidnight(DateTime(2026, 12, 28, 22, 30, 15));
      expect(formatCountdown(left), '01:29:45');
    });

    test('reminder is today before the hour, tomorrow after/done', () {
      final morning = DateTime(2026, 12, 28, 7);
      expect(
        miaDoorReminderTime(
          now: morning,
          hour: 9,
          minute: 0,
          doorDoneToday: false,
        ),
        DateTime(2026, 12, 28, 9),
      );
      expect(
        miaDoorReminderTime(
          now: morning,
          hour: 9,
          minute: 0,
          doorDoneToday: true,
        ),
        DateTime(2026, 12, 29, 9),
      );
      expect(
        miaDoorReminderTime(
          now: DateTime(2026, 12, 28, 10),
          hour: 9,
          minute: 0,
          doorDoneToday: false,
        ),
        DateTime(2026, 12, 29, 9),
      );
    });
  });

  test('first-30s genre gate needs three', () {
    expect(miaFirstGenresReady(2), isFalse);
    expect(miaFirstGenresReady(3), isTrue);
  });

  test('door opener title exists at 14', () {
    final title = rewardTitleById('title_door_opener');
    expect(title?.name, 'فاتح أبواب الفجر');
    expect(title?.goal, 14);
  });

  group('door screen', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      miaDailyLocalStatus.value = 'unopened';
      miaDailyState.value = null;
      miaDailyError.value = null;
      for (final e in myList.entries.toList()) {
        await myList.remove(e.id, sync: false);
      }
      await myList.set(_anime(1, 'Alpha'), sync: false);
      await myList.set(_manga(2, 'Beta'), sync: false);
    });

    testWidgets('closed door opens to the monday question', (tester) async {
      await tester.pumpWidget(
        _host(ReferenceMiaDailyScreen(nowOverride: _day(2))),
      );
      await tester.pump();
      expect(find.text('باب \u2068ميا\u2069 اليومي'), findsOneWidget);
      expect(find.text('افتح باب اليوم'), findsOneWidget);
      await _tapVisible(tester, find.text('افتح باب اليوم'));
      expect(find.textContaining('انفتح الباب'), findsOneWidget);
      expect(find.text('سؤال من ذاكرتك'), findsOneWidget);
    });

    testWidgets('skip keeps the door openable', (tester) async {
      await tester.pumpWidget(
        _host(ReferenceMiaDailyScreen(nowOverride: _day(2))),
      );
      await tester.pump();
      await _tapVisible(
        tester,
        find.text('مش اليوم — تخطّي بلا ما تنكسر السلسلة'),
      );
      expect(find.textContaining('تمام، الباب يستنى'), findsOneWidget);
      expect(find.text('غيّرت رأيي — افتح الباب'), findsOneWidget);
      await _tapVisible(tester, find.text('غيّرت رأيي — افتح الباب'));
      expect(find.text('سؤال من ذاكرتك'), findsOneWidget);
    });

    testWidgets('answer locks, reacts, and fails honestly offline', (
      tester,
    ) async {
      await tester.pumpWidget(
        _host(ReferenceMiaDailyScreen(nowOverride: _day(2))),
      );
      await tester.pump();
      await _tapVisible(tester, find.text('افتح باب اليوم'));
      // First option of whichever template the date picked.
      final options = find.byType(Opacity);
      expect(options, findsWidgets);
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(2)),
        date: _day(2),
        entries: myList.entries,
        lastUnitOf: miaDoorLastUnit,
      );
      await _tapVisible(tester, find.text(content.options.first));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(content.reactions.first), findsOneWidget);
      // Server unavailable in tests: honest error, no fake reward.
      expect(find.textContaining('ما قدرناش نحسبوا بتلات'), findsOneWidget);
      expect(find.textContaining('بتلات ساكورا —'), findsNothing);
      // Locked: tapping another option does not change the reaction.
      await _tapVisible(tester, find.text(content.options[1]));
      expect(find.text(content.reactions.first), findsOneWidget);
      expect(find.text(content.reactions[1]), findsNothing);
    });

    testWidgets('tuesday challenge goes straight to the episode', (
      tester,
    ) async {
      PlayerArgs? played;
      ReaderArgs? read;
      await tester.pumpWidget(
        _host(
          ReferenceMiaDailyScreen(
            nowOverride: _day(3), // Tuesday: challenge
            onOpenPlayer: (a) => played = a,
            onOpenReader: (a) => read = a,
          ),
        ),
      );
      await tester.pump();
      await _tapVisible(tester, find.text('افتح باب اليوم'));
      final content = buildDoorContent(
        spec: miaDoorSpecForDate(_day(3)),
        date: _day(3),
        entries: myList.entries,
        lastUnitOf: miaDoorLastUnit,
      );
      expect(content.work, isNotNull);
      // Direct go option exists BEFORE completing (Hamza: never
      // make him search for the challenge episode himself).
      final go = find.byKey(const ValueKey('miaDoorGo'));
      expect(go, findsOneWidget);
      await _tapVisible(tester, go);
      if (content.work!.manga) {
        expect(read?.title, content.work!.title);
        expect(read?.chapter, content.nextUnit ?? 1);
      } else {
        expect(played?.title, content.work!.title);
        expect(played?.episode, content.nextUnit ?? 1);
      }
    });

    testWidgets('week screen marks today and previews a day', (tester) async {
      await tester.pumpWidget(
        _host(ReferenceMiaWeekScreen(nowOverride: _day(2))),
      );
      await tester.pump();
      expect(find.text('أسبوع الباب'), findsOneWidget);
      expect(find.text('كل يوم شكل'), findsOneWidget);
      expect(find.text('اليوم'), findsOneWidget);
      await tester.tap(find.text('سبت'));
      await tester.pump();
      expect(find.textContaining('ليلة مشاهدة'), findsWidgets);
    });

    testWidgets('streak screen is honest without the server', (tester) async {
      await tester.pumpWidget(
        _host(ReferenceMiaStreakScreen(nowOverride: _day(2))),
      );
      await tester.pump();
      expect(find.text('سلسلة الباب'), findsOneWidget);
      expect(find.textContaining('ما فيش أرقام تنعرض'), findsOneWidget);
      expect(find.text('باب بكرة مقفل… لتوّا'), findsOneWidget);
      expect(find.text('ذكّرني لما يفتح الباب'), findsOneWidget);
    });
  });
}
