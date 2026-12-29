// Sheets vs the keyboard (device report 2026-12-17): a sheet
// anchored to the bottom edge stayed under the keyboard and its
// fields jumped out of sight. There is no Scaffold in the app, so
// AnivioSheetLayer itself lifts the sheet by the keyboard inset,
// caps its height to the space above the keyboard, and scrolls the
// focused field back into view. Rooms are created only from inside
// the player now (Hamza), so the integration test drives the
// player's watch-together panel: it shrinks to the space above the
// keyboard and reveals its code field. These tests drive a fake
// keyboard inset on an iPhone-sized view.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/prefs.dart';
import 'package:anivio/data/repositories/rooms_repository.dart';
import 'package:anivio/design/anivio_sheet.dart';
import 'package:anivio/screens/nav_args.dart';
import 'package:anivio/screens/player_reference.dart';
import 'package:anivio/theme/thmanyah_fonts.dart';

import 'phase3_fakes.dart';
import 'phase4_fakes.dart';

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

Future<void> _pump(
  WidgetTester t,
  Widget child, {
  Size size = const Size(402, _screenH),
}) async {
  t.view.physicalSize = size;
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
Future<void> _raiseKeyboard(
  WidgetTester t, {
  double height = _keyboardH,
}) async {
  for (final inset in [height * 0.25, height * 0.55, height * 0.8, height]) {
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

  testWidgets('player watch-together panel rides above the keyboard, '
      'code field visible and room creation works', (t) async {
    final rooms = _FakeRooms();
    // Landscape: the watch-together entry lives in the full chrome.
    await _pump(
      t,
      ReferencePlayerScreen(
        args: const PlayerArgs(mediaId: 1, title: 'Frieren', episode: 5),
        onBack: () {},
        source: FakeStreamSource()
          ..episodeNumbers = const [1, 2, 3, 4, 5]
          ..variants = [fakeVariant('720p')],
        backend: FakePlayerBackend(),
        comments: FakeCommentsSource()..signedIn = false,
        roomsSource: rooms,
      ),
      size: const Size(874, 402),
    );
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.byKey(const ValueKey('watchButton')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    await t.tap(find.byKey(const ValueKey('watchTogether')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('شاهدوا مع بعض'), findsOneWidget);
    expect(find.text('افتح غرفة لهذه الحلقة'), findsOneWidget);

    // Focus the room-code field at the panel's bottom, then the
    // keyboard rises over it (landscape keyboard ~180 tall).
    const keyboardTop = 402.0 - 180.0;
    final field = find.byType(TextField).last;
    await t.ensureVisible(field);
    await t.pump();
    await t.tap(field);
    await t.pump();
    await _raiseKeyboard(t, height: 180);

    // The panel shrank to the space above the keyboard and the
    // focused field was scrolled back into view — not covered.
    final rect = t.getRect(field);
    expect(
      rect.bottom,
      lessThanOrEqualTo(keyboardTop),
      reason: 'room-code field covered by keyboard',
    );
    expect(rect.top, greaterThanOrEqualTo(0));

    // Creation still works end to end with the keyboard up: the
    // room is for the episode being watched, no form to fill.
    await t.ensureVisible(find.text('افتح غرفة لهذه الحلقة'));
    await t.pump();
    final button = t.getRect(find.text('افتح غرفة لهذه الحلقة'));
    expect(button.bottom, lessThanOrEqualTo(keyboardTop));
    await t.tap(find.text('افتح غرفة لهذه الحلقة'));
    await t.pump(const Duration(milliseconds: 500));
    expect(rooms.calls, contains('create:مشاهدة Frieren:Frieren:5'));
    expect(find.textContaining('انفتحت الغرفة'), findsOneWidget);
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
