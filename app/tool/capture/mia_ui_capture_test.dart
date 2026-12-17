// Capture harness: Mia empty + chat states vs Anivio_Mia_Preview.html.
//   flutter test tool/capture/mia_ui_capture_test.dart
// Writes ../mia-empty.png and ../mia-chat.png (402x874 @2x).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/auth_gateway.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/data/mia_repository.dart';
import 'package:anivio/data/my_list.dart';
import 'package:anivio/screens/mia_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import '../../test/phase4_fakes.dart';

class _FakeAuth implements AuthGateway {
  @override
  bool get configured => true;
  @override
  bool get signedIn => true;
  @override
  String? get email => null;
  @override
  String? get cachedDisplayName => 'حمزة';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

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

Future<void> _seed() async {
  // ignore: invalid_use_of_visible_for_testing_member
  SharedPreferences.setMockInitialValues({});
  await myList.set(
    const ListEntry(
      id: 21,
      manga: false,
      title: 'One Piece',
      cover: '',
      status: 'watching',
    ),
  );
  await myList.set(
    const ListEntry(
      id: 16498,
      manga: false,
      title: 'Attack on Titan',
      cover: '',
      status: 'planned',
    ),
  );
  await historyStore.markWatchedBulk(21, {50});
}

Future<void> _capture(
  WidgetTester tester,
  String out, {
  Future<void> Function(WidgetTester tester)? after,
}) async {
  tester.view.physicalSize = const Size(402, 874);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  final repo = FakeMiaRepo(signedIn: true)
    ..structuredReply = const MiaReply(
      conversationId: 'c1',
      text:
          'شانكس قرصان أحمر الشعر وقائد طاقمه، وهو اللي ألهم لوفى يولى قرصان. حتى الحلقة 50 نعرفوا إنه زار قرية لوفى قبل عشر سنوات وعطاه قبعة القش.',
      cards: [
        MiaCard(
          workId: '21',
          medium: 'anime',
          titleEn: 'One Piece',
          subtitleAr: 'أنمي • مغامرات',
        ),
      ],
      actions: [
        MiaAction(kind: 'open_work', labelAr: 'افتح العمل', workId: '21'),
        MiaAction(
          kind: 'add_to_library',
          labelAr: 'أضف للمكتبة',
          workId: '21',
          requiresConfirmation: true,
        ),
      ],
      spoiler: MiaSpoiler(
        state: 'protected',
        medium: 'anime',
        cap: 50,
        effectiveCap: 50,
      ),
    );
  final key = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: key,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ReferenceMiaScreen(
          onBack: () {},
          repo: repo,
          auth: _FakeAuth(),
          onOpenDetails: (_) {},
        ),
      ),
    ),
  );
  await tester.pump();
  if (after != null) {
    await after(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 300)),
  );
  await tester.pump(const Duration(milliseconds: 400));
  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    File(out).writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  setUpAll(() async {
    await _loadFonts();
    await _seed();
  });

  testWidgets('capture mia empty state', (t) async {
    await _capture(t, '../mia-empty.png');
  });

  testWidgets('capture mia chat state', (t) async {
    await _capture(
      t,
      '../mia-chat.png',
      after: (t) async {
        await t.enterText(
          find.byType(TextField).first,
          'من هو شانكس في One Piece؟',
        );
        await t.testTextInput.receiveAction(TextInputAction.send);
        await t.pump();
      },
    );
  });
}
