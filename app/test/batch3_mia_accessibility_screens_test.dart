// Batch3 (audit items 15-16 + home/season/search/details/comments/
// notifications/community/library/settings/shell mediums): exact Mia
// context matching, manhwa medium, accessibility semantics, efficient
// like counts, community report/block/delete-confirm, notification
// pagination + post deep-link, library filters. Fakes only.
import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/mia_repository.dart' show miaTitleMentioned;
import 'package:anivio/data/models.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/community_repository.dart';
import 'package:anivio/design/anivio_design_system.dart' show AnivioAppleSwitch;
import 'package:anivio/design/anivio_motion.dart' show AnivioPressable;
import 'package:anivio/glass/glass_tab_bar.dart';
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/screens/library_reference.dart';
import 'package:anivio/screens/notifications_reference.dart';

import 'phase3_fakes.dart';

Widget _host(Widget child) =>
    MaterialApp(debugShowCheckedModeBanner: false, home: child);

void _phone(WidgetTester t, {double height = 874}) {
  t.view.physicalSize = Size(402, height);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Mia exact context matching', () {
    test('whole phrase only, never a substring of another title', () {
      expect(miaTitleMentioned('شن صار في Naruto؟', 'Naruto'), isTrue);
      expect(miaTitleMentioned('أحب Narutopia', 'Naruto'), isFalse);
      expect(miaTitleMentioned('naruto shippuden', 'Naruto'), isTrue);
      expect(miaTitleMentioned('أي شيء', 'A'), isFalse);
      expect(miaTitleMentioned('Solo Leveling قوي', 'Solo'), isTrue);
    });
  });

  group('manhwa is real, never guessed', () {
    test('KR manga is manhwa, JP manga is manga, anime stays anime', () {
      const kr = Media('Solo Leveling', '', id: 1, manga: true, country: 'KR');
      const jp = Media('One Piece', '', id: 2, manga: true, country: 'JP');
      const unknown = Media('X', '', id: 3, manga: true);
      const anime = Media('Y', '', id: 4, country: 'KR');
      expect(kr.medium, 'manhwa');
      expect(jp.medium, 'manga');
      expect(unknown.medium, 'manga');
      expect(anime.medium, 'anime');
    });

    test('library entry manhwa persists and round-trips', () {
      const e = ListEntry(
        id: 1,
        manga: true,
        manhwa: true,
        title: 'Solo Leveling',
        cover: '',
        status: 'reading',
      );
      expect(e.medium, 'manhwa');
      final back = ListEntry.fromJson(e.toJson());
      expect(back!.manhwa, isTrue);
      expect(back.medium, 'manhwa');
    });
  });

  group('accessibility semantics', () {
    testWidgets('pressable announces button + label + selected once', (
      t,
    ) async {
      final handle = t.ensureSemantics();
      await t.pumpWidget(
        _host(
          Center(
            child: AnivioPressable(
              semanticLabel: 'أشاهد الآن',
              selected: true,
              onTap: () {},
              child: const Text('أشاهد الآن'),
            ),
          ),
        ),
      );
      final node = t.getSemantics(find.bySemanticsLabel('أشاهد الآن'));
      expect(node.flagsCollection.isButton, isTrue);
      expect(node.flagsCollection.isSelected, Tristate.isTrue);
      handle.dispose();
    });

    testWidgets('expandHitTarget gives a 44px target around a small icon', (
      t,
    ) async {
      var taps = 0;
      await t.pumpWidget(
        _host(
          Center(
            child: AnivioPressable(
              semanticLabel: 'حذف',
              expandHitTarget: true,
              onTap: () => taps++,
              child: const SizedBox(width: 16, height: 16),
            ),
          ),
        ),
      );
      final size = t.getSize(find.byType(AnivioPressable));
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
      await t.tap(find.byType(AnivioPressable));
      expect(taps, 1);
    });

    testWidgets('switch announces toggled state with its label', (t) async {
      final handle = t.ensureSemantics();
      await t.pumpWidget(
        _host(
          Center(
            child: AnivioAppleSwitch(
              value: true,
              semanticLabel: 'إظهار الترجمة',
              onChanged: (_) {},
            ),
          ),
        ),
      );
      final node = t.getSemantics(find.bySemanticsLabel('إظهار الترجمة'));
      expect(node.flagsCollection.isToggled, Tristate.isTrue);
      handle.dispose();
    });

    testWidgets('tabs announce label + selected', (t) async {
      final handle = t.ensureSemantics();
      _phone(t);
      await t.pumpWidget(
        _host(
          Align(
            alignment: Alignment.bottomCenter,
            child: GlassTabBar(index: 2, onChanged: (_) {}),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 400));
      final community = t.getSemantics(find.bySemanticsLabel('المجتمع'));
      expect(community.flagsCollection.isButton, isTrue);
      expect(community.flagsCollection.isSelected, Tristate.isTrue);
      final home = t.getSemantics(find.bySemanticsLabel('الرئيسية'));
      expect(home.flagsCollection.isSelected, Tristate.isFalse);
      handle.dispose();
    });
  });

  group('community counts + moderation', () {
    test('parsePost reads count embeds without liker ids', () {
      final post = CommunityRepository.parsePost({
        'id': 'p1',
        'user_id': 'u1',
        'author_name': 'Sara',
        'body': 'مرحبا',
        'created_at': '2026-12-22T00:00:00Z',
        'post_likes': [
          {'count': 7},
        ],
        'replies': [
          {'count': 3},
        ],
      }, 'me');
      expect(post?.likes, 7);
      expect(post?.replies, 3);
      expect(post?.liked, isFalse);
    });

    testWidgets('report and block are wired; blocked author disappears', (
      t,
    ) async {
      _phone(t, height: 1400);
      SharedPreferences.setMockInitialValues({});
      await Prefs.load();
      final source = FakeCommunitySource()
        ..posts = [
          Post(
            'p1',
            'other',
            'Sara',
            'منشور مسيء',
            DateTime.now(),
            0,
            false,
            0,
          ),
          Post(
            'p2',
            'other2',
            'Omar',
            'منشور ثاني',
            DateTime.now(),
            0,
            false,
            0,
          ),
        ];
      await t.pumpWidget(_host(ReferenceCommunityScreen(source: source)));
      await t.pumpAndSettle();
      expect(find.text('منشور مسيء'), findsOneWidget);

      await t.tap(find.bySemanticsLabel('إبلاغ أو حظر').first);
      await t.pumpAndSettle();
      await t.tap(find.text('إبلاغ: محتوى مسيء'));
      await t.pumpAndSettle();
      expect(source.calls, contains('report:p1:محتوى مسيء'));
      expect(find.text('وصل بلاغك، شكراً'), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();

      await t.tap(find.bySemanticsLabel('إبلاغ أو حظر').first);
      await t.pumpAndSettle();
      expect(find.text('منشور Sara'), findsOneWidget);
      final blockRow = find.bySemanticsLabel('حظر Sara');
      await t.ensureVisible(blockRow);
      await t.pumpAndSettle();
      await t.tapAt(t.getCenter(blockRow));
      await t.pumpAndSettle();
      // Confirm first: nothing blocked yet.
      expect(find.text('حظر Sara؟'), findsOneWidget);
      expect(source.calls.where((c) => c.startsWith('block:')), isEmpty);
      await t.tap(find.bySemanticsLabel('حظر'));
      await t.pumpAndSettle();
      expect(source.calls, contains('block:other'));
      expect(find.text('منشور مسيء'), findsNothing);
      // Composer avatar asset does not decode in the test bundle.
      t.takeException();
    });

    testWidgets('deleting my post asks first', (t) async {
      _phone(t, height: 1400);
      SharedPreferences.setMockInitialValues({});
      await Prefs.load();
      final source = FakeCommunitySource()
        ..posts = [
          Post('p2', 'me', 'Me', 'منشوري', DateTime.now(), 0, false, 0),
        ];
      await t.pumpWidget(_host(ReferenceCommunityScreen(source: source)));
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('حذف منشوري'));
      await t.pumpAndSettle();
      expect(find.text('حذف المنشور؟'), findsOneWidget);
      expect(source.calls.where((c) => c.startsWith('delete:')), isEmpty);
      await t.tap(find.text('إلغاء'));
      await t.pumpAndSettle();
      expect(find.text('منشوري'), findsOneWidget);
    });
  });

  group('notifications pagination + post deep-link', () {
    testWidgets('older pages load on demand; counts stay honest', (t) async {
      _phone(t, height: 2200);
      SharedPreferences.setMockInitialValues({});
      await Prefs.load();
      final now = DateTime.now();
      final source = FakeCommunitySource()
        ..notificationsList = [
          for (var i = 0; i < 60; i++)
            AppNotification(
              'n$i',
              'reply',
              'Sara$i',
              'p$i',
              i.isEven,
              now.subtract(Duration(minutes: i)),
            ),
        ];
      await t.pumpWidget(
        _host(
          ReferenceNotificationsScreen(
            source: source,
            airedLoader: () async => const [],
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(source.calls, contains('notifications:0:50'));
      expect(find.textContaining('في المعروض'), findsWidgets);
      await t.scrollUntilVisible(
        find.text('إشعارات أقدم'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
      await t.tap(find.text('إشعارات أقدم'));
      await t.pumpAndSettle();
      expect(source.calls, contains('notifications:50:50'));
      expect(find.text('إشعارات أقدم'), findsNothing);
    });

    testWidgets('community notification opens its exact post', (t) async {
      _phone(t, height: 1600);
      SharedPreferences.setMockInitialValues({});
      await Prefs.load();
      String? openedPost;
      final source = FakeCommunitySource()
        ..notificationsList = [
          AppNotification('n1', 'reply', 'Sara', 'p42', false, DateTime.now()),
        ];
      await t.pumpWidget(
        _host(
          ReferenceNotificationsScreen(
            source: source,
            airedLoader: () async => const [],
            onOpenCommunityPost: (id) => openedPost = id,
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.textContaining('Sara').first);
      await t.pumpAndSettle();
      await t.tap(find.text('فتح المنشور'));
      await t.pumpAndSettle();
      expect(openedPost, 'p42');
    });
  });

  group('library filters complete', () {
    testWidgets('onhold and dropped have their own chips', (t) async {
      _phone(t, height: 1600);
      SharedPreferences.setMockInitialValues({});
      await Prefs.load();
      for (final e in [...myList.entries]) {
        await myList.remove(e.id);
      }
      await myList.set(
        const ListEntry(
          id: 11,
          manga: false,
          title: 'Paused Show',
          cover: '',
          status: 'onhold',
        ),
      );
      await myList.set(
        const ListEntry(
          id: 12,
          manga: false,
          title: 'Dropped Show',
          cover: '',
          status: 'dropped',
        ),
      );
      await t.pumpWidget(_host(const ReferenceLibraryScreen()));
      await t.pumpAndSettle();
      await t.tap(find.text('متوقف مؤقتاً'));
      await t.pumpAndSettle();
      expect(find.text('Paused Show'), findsOneWidget);
      expect(find.text('Dropped Show'), findsNothing);
      await t.tap(find.text('تركته'));
      await t.pumpAndSettle();
      expect(find.text('Dropped Show'), findsOneWidget);
      expect(find.text('Paused Show'), findsNothing);
    });
  });
}
