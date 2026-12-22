// Notifications against fake community rows plus derived new-episode rows.
// No sample notifications, invites, downloads, or sync-complete rows.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/app_state.dart' show lastEpisode;
import 'package:anivio/data/models.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/community_repository.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/notifications_reference.dart';

import 'phase3_fakes.dart';

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  const families = {
    'Inter': ['Inter-Variable.ttf'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final file = File('assets/fonts/$f');
      if (file.existsSync()) {
        loader.addFont(
          Future.value(ByteData.view(file.readAsBytesSync().buffer)),
        );
      }
    }
    await loader.load();
  }
}

FakeCommunitySource _source() {
  final now = DateTime.now();
  return FakeCommunitySource()
    ..notificationsList = [
      AppNotification('n1', 'reply', 'Sara', 'p1', false, now),
      AppNotification(
        'n2',
        'like',
        'Omar',
        'p2',
        false,
        now.subtract(const Duration(days: 1)),
      ),
      AppNotification(
        'n3',
        'system',
        'Maintenance tonight',
        null,
        false,
        now.subtract(const Duration(days: 5)),
      ),
    ];
}

Future<List<AiredEpisode>> _aired() async => [
  AiredEpisode(fakeMedia(801, 'Followed Show'), 3, DateTime.now()),
];

Widget _app(
  FakeCommunitySource source, {
  Future<List<AiredEpisode>> Function()? airedLoader,
  OpenPlayer? onOpenPlayer,
  VoidCallback? onOpenCommunity,
}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  home: ReferenceNotificationsScreen(
    source: source,
    airedLoader: airedLoader ?? _aired,
    onOpenPlayer: onOpenPlayer,
    onOpenCommunity: onOpenCommunity,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
    for (final e in [...myList.entries]) {
      await myList.remove(e.id);
    }
    await myList.set(
      const ListEntry(
        id: 801,
        manga: false,
        title: 'Followed Show',
        cover: '',
        status: 'watching',
        totalUnits: 12,
      ),
    );
    lastEpisode.value = {801: 2};
    final view = TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .views
        .first;
    view.physicalSize = const Size(402, 2200);
    view.devicePixelRatio = 1.0;
    addTearDown(view.resetPhysicalSize);
    addTearDown(view.resetDevicePixelRatio);
  });

  testWidgets('real rows group by day with an honest unread line', (t) async {
    await t.pumpWidget(_app(_source()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('اليوم'), findsOneWidget);
    expect(find.text('أمس'), findsWidgets);
    expect(find.text('أقدم'), findsOneWidget);
    expect(find.text('4 إشعارات غير مقروءة'), findsOneWidget);
    expect(find.textContaining('حلقة جديدة من'), findsOneWidget);
    expect(find.text('Sara'), findsOneWidget);
    expect(find.text('Maintenance tonight'), findsOneWidget);
    expect(find.text('اكتمل التنزيل'), findsNothing);
    expect(find.text('قبول'), findsNothing);
  });

  testWidgets('marking all read calls the source and clears unread', (t) async {
    final source = _source();
    await t.pumpWidget(_app(source));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('تعليم الكل كمقروء'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('كل شيء مقروء'), findsOneWidget);
    expect(source.calls, contains('markAllRead'));
    await t.pump(const Duration(milliseconds: 2700));
  });

  testWidgets('filters narrow to system and community rows', (t) async {
    await t.pumpWidget(_app(_source()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('النظام').first);
    await t.pump();
    expect(find.text('Maintenance tonight'), findsOneWidget);
    expect(find.textContaining('حلقة جديدة من'), findsNothing);
    await t.tap(find.text('المجتمع').first);
    await t.pump();
    expect(find.text('Sara'), findsOneWidget);
    expect(find.text('Omar'), findsOneWidget);
    expect(find.text('Maintenance tonight'), findsNothing);
  });

  testWidgets('episode and community sheets run their real actions', (t) async {
    PlayerArgs? played;
    var communityOpened = false;
    final source = _source();
    await t.pumpWidget(
      _app(
        source,
        onOpenPlayer: (a) => played = a,
        onOpenCommunity: () => communityOpened = true,
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.textContaining('حلقة جديدة من').first);
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    expect(find.text('مشاهدة الآن'), findsOneWidget);
    await t.tap(find.text('مشاهدة الآن'));
    await t.pump();
    expect(played?.mediaId, 801);
    expect(played?.episode, 3);

    await t.tap(find.text('Sara'));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    expect(source.calls, contains('markRead:n1'));
    // The notification names its post, so the action opens it
    // (falls back to the community tab without a post handler).
    await t.tap(find.text('فتح المنشور'));
    await t.pump();
    expect(communityOpened, isTrue);
  });

  testWidgets('swipe delete is local and undo restores the row', (t) async {
    await t.pumpWidget(_app(_source()));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.drag(
      find.ancestor(of: find.text('Sara'), matching: find.byType(Dismissible)),
      const Offset(600, 0),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Sara'), findsNothing);
    expect(find.text('تراجع'), findsOneWidget);
    await t.tap(find.text('تراجع'));
    await t.pump();
    expect(find.text('Sara'), findsOneWidget);
  });

  testWidgets('empty state refreshes real sources, never sample rows', (
    t,
  ) async {
    var loads = 0;
    final source = FakeCommunitySource()..signedIn = false;
    await t.pumpWidget(
      _app(
        source,
        airedLoader: () async {
          loads++;
          return const [];
        },
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('لا إشعارات بعد'), findsOneWidget);
    expect(find.text('كل شيء مقروء'), findsOneWidget);
    final before = loads;
    await t.tap(find.text('تحديث'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(loads, greaterThan(before));
    expect(find.text('لا إشعارات بعد'), findsOneWidget);
  });
}
