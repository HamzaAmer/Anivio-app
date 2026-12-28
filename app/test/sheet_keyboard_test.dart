// Sheets vs the keyboard (device report 2026-12-17): the community
// create-room sheet stayed anchored to the bottom edge, so the
// keyboard covered it and its fields jumped out of sight. There is
// no Scaffold in the app, so AnivioSheetLayer itself lifts the sheet
// by the keyboard inset, caps its height to the space above the
// keyboard, and scrolls the focused field back into view. These
// tests drive a fake keyboard inset on an iPhone-sized view.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/rooms_repository.dart';
import 'package:anivio/design/anivio_sheet.dart';
import 'package:anivio/screens/community_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'phase3_fakes.dart';

const _screenH = 874.0;
const _keyboardH = 336.0;
const _keyboardTop = _screenH - _keyboardH;

class _FakeRooms implements RoomsSource {
  final List<String> calls = [];

  Room _room(String title, String code) => Room(
    id: 'r-new',
    hostId: 'me',
    title: title,
    mediaId: 1,
    mediaTitle: 'Frieren',
    episode: 5,
    code: code,
    playing: false,
    positionSeconds: 0,
    playbackUpdatedAt: DateTime.now(),
    createdAt: DateTime.now(),
    memberCount: 1,
    joined: true,
  );

  @override
  bool get configured => true;
  @override
  bool get signedIn => true;
  @override
  String get me => 'me';
  @override
  Future<List<Room>> rooms() async => const [];
  @override
  Future<Room> createRoom({
    required String title,
    int? mediaId,
    required String mediaTitle,
    required int episode,
    bool isPublic = true,
    Duration duration = const Duration(days: 1),
  }) async {
    calls.add('create:$title:$mediaTitle:$episode');
    return _room(title, 'ABC123');
  }

  @override
  Future<Room> joinByCode(String code) async => _room('Joined', code);
  @override
  Future<void> join(Room room) async {}
  @override
  Future<void> leave(Room room) async {}
  @override
  Future<List<RoomMessage>> messages(
    String roomId, {
    required int episode,
  }) async => const [];
  @override
  Future<void> sendMessage(
    String roomId,
    String body, {
    required int episode,
  }) async {}
  @override
  Future<void> broadcast(
    String roomId, {
    required bool playing,
    required int positionSeconds,
    int? episode,
  }) async {}
  @override
  Future<Room?> room(String roomId) async => null;
}

Future<void> _pump(WidgetTester t, Widget child) async {
  t.view.physicalSize = const Size(402, _screenH);
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: child,
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 200));
}

/// Raises the fake keyboard the way iOS does: the inset grows over
/// several frames.
Future<void> _raiseKeyboard(WidgetTester t) async {
  for (final inset in [80.0, 180.0, 270.0, _keyboardH]) {
    t.view.viewInsets = FakeViewPadding(bottom: inset);
    await t.pump(const Duration(milliseconds: 70));
  }
  await t.pump(const Duration(milliseconds: 350));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await loadThmanyahSans();
    final loader = FontLoader('Inter');
    final file = File('assets/fonts/Inter-Variable.ttf');
    if (file.existsSync()) {
      loader.addFont(
        Future.value(ByteData.view(file.readAsBytesSync().buffer)),
      );
    }
    await loader.load();
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await Prefs.load();
  });

  testWidgets('create-room sheet rides above the keyboard, all fields '
      'and the button visible and tappable', (t) async {
    final rooms = _FakeRooms();
    await _pump(
      t,
      ReferenceCommunityScreen(
        source: FakeCommunitySource(),
        roomsSource: rooms,
      ),
    );
    await t.ensureVisible(find.text('افتح غرفة'));
    await t.tap(find.text('افتح غرفة'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('افتح غرفة مشاهدة'), findsOneWidget);

    // Focus the first sheet field (composer, code, then the sheet's
    // title/work/episode), then the keyboard rises over it.
    final fields = find.byType(TextField);
    await t.tap(fields.at(2));
    await t.pump();
    await _raiseKeyboard(t);

    // Every sheet field and the create button sit fully above the
    // keyboard's top edge — nothing covered, nothing floating.
    for (var i = 2; i <= 4; i++) {
      final rect = t.getRect(fields.at(i));
      expect(
        rect.bottom,
        lessThanOrEqualTo(_keyboardTop),
        reason: 'sheet field $i covered by keyboard',
      );
      expect(rect.top, greaterThanOrEqualTo(0));
    }
    final button = t.getRect(find.text('افتح الغرفة').last);
    expect(button.bottom, lessThanOrEqualTo(_keyboardTop));

    // The form still works end to end with the keyboard up.
    await t.enterText(fields.at(2), 'سهرة الجمعة');
    await t.enterText(fields.at(3), 'Frieren');
    await t.enterText(fields.at(4), '5');
    await t.tap(find.text('افتح الغرفة').last);
    await t.pump(const Duration(milliseconds: 500));
    expect(rooms.calls, contains('create:سهرة الجمعة:Frieren:5'));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('tall sheet: focused bottom field scrolls back above '
      'the keyboard instead of clipping below the fold', (t) async {
    await _pump(
      t,
      Stack(
        children: [
          AnivioSheetLayer(
            onDismiss: () {},
            child: Container(
              constraints: const BoxConstraints(maxHeight: 640),
              color: const Color(0xFF141418),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: 560),
                    const TextField(key: ValueKey('deep-field')),
                    const SizedBox(height: 80),
                    const Text('آخر الورقة'),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
    await t.pump(const Duration(milliseconds: 400));
    final field = find.byKey(const ValueKey('deep-field'));
    // Visible before the keyboard, near the sheet's bottom.
    expect(t.getRect(field).bottom, lessThanOrEqualTo(_screenH));
    await t.tap(field);
    await t.pump();

    await _raiseKeyboard(t);

    final rect = t.getRect(field);
    expect(
      rect.bottom,
      lessThanOrEqualTo(_keyboardTop),
      reason: 'focused field clipped below the sheet fold',
    );
    expect(rect.top, greaterThanOrEqualTo(0));
  });

  testWidgets('sheet height is capped above the keyboard, no overflow', (
    t,
  ) async {
    await _pump(
      t,
      Stack(
        children: [
          AnivioSheetLayer(
            onDismiss: () {},
            child: Container(
              height: 800,
              color: const Color(0xFF141418),
              child: const Column(
                children: [
                  Text('رأس الورقة'),
                  Expanded(child: SizedBox()),
                  Text('ذيل الورقة'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    await t.pump(const Duration(milliseconds: 400));
    await _raiseKeyboard(t);
    // Whole sheet fits between the top of the screen and the
    // keyboard; the fixed 800 height is clamped, not overflowing.
    expect(t.getRect(find.text('رأس الورقة')).top, greaterThanOrEqualTo(0));
    expect(
      t.getRect(find.text('ذيل الورقة')).bottom,
      lessThanOrEqualTo(_keyboardTop),
    );
    expect(t.takeException(), isNull);
  });
}
