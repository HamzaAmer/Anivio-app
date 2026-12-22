// Batch3 capture harness: community report sheet, notifications,
// library filters. Local only.
//   flutter test tool/capture/batch3_capture_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/my_list.dart';
import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/community_repository.dart';
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/screens/library_reference.dart';
import 'package:anivio/screens/notifications_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import '../../test/phase3_fakes.dart';

const _out = '/home/hatch/workspace/anivio-batch3-screenshots';

Future<void> _loadFonts() async {
  await loadThmanyahSans();
  final loader = FontLoader('Inter');
  final file = File('assets/fonts/Inter-Variable.ttf');
  if (file.existsSync()) {
    loader.addFont(
      Future.value(ByteData.view(file.readAsBytesSync().buffer)),
    );
  }
  await loader.load();
}

Future<void> _shot(WidgetTester t, GlobalKey key, String name) async {
  await t.pump(const Duration(milliseconds: 500));
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await t.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$_out/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(402, 874);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadFonts);
  setUp(() async {
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
  });

  testWidgets('community report sheet', (t) async {
    _phone(t);
    final key = GlobalKey();
    final source = FakeCommunitySource()
      ..posts = [
        Post(
          'p1',
          'other',
          'سارة',
          'منشور تجريبي في المجتمع',
          DateTime.now(),
          3,
          false,
          1,
        ),
      ];
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceCommunityScreen(source: source),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('إبلاغ أو حظر').first);
    await t.pumpAndSettle();
    await _shot(t, key, 'community-report-sheet.png');
    t.takeException();
  });

  testWidgets('notifications with older-pages footer', (t) async {
    _phone(t);
    final key = GlobalKey();
    final now = DateTime.now();
    final source = FakeCommunitySource()
      ..notificationsList = [
        for (var i = 0; i < 55; i++)
          AppNotification(
            'n$i',
            'reply',
            'سارة$i',
            'p$i',
            i.isEven,
            now.subtract(Duration(minutes: i * 7)),
          ),
      ];
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceNotificationsScreen(
            source: source,
            airedLoader: () async => const [],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await _shot(t, key, 'notifications.png');
  });

  testWidgets('library complete filters', (t) async {
    _phone(t);
    final key = GlobalKey();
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
        manga: true,
        manhwa: true,
        title: 'Solo Leveling',
        cover: '',
        status: 'reading',
      ),
    );
    await t.pumpWidget(
      RepaintBoundary(
        key: key,
        child: const MaterialApp(
          debugShowCheckedModeBanner: false,
          home: ReferenceLibraryScreen(),
        ),
      ),
    );
    await t.pumpAndSettle();
    await _shot(t, key, 'library-filters.png');
  });
}
