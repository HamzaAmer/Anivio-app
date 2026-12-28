// Avatar by URL (incl. Pinterest pin links) and from the gallery:
// resolve -> preview -> circular crop -> save, honest Arabic errors.
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:anivio/data/avatar_image_source.dart';
import 'package:anivio/data/history_store.dart';
import 'package:anivio/screens/avatar_reference.dart';

import 'fake_auth.dart';

/// 64x64 solid PNG.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAIAAAAlC+aJAAAAZElEQVR4nO3PQQ3AIADAQEAISvAfZE0Ej8uSnoJ23n3Gny0d8KoBrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0BrQGtAa0B7QPq5gGiBg7MuAAAAABJRU5ErkJggg==',
);

/// 64x192 solid PNG (tall, like a Pinterest pin).
final Uint8List _tallPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAEAAAADACAYAAAC02WUGAAABiElEQVR4nO3QMREAIBDAsJeDHGTjCmRkoEP2XufsdX82OkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAK0BOkBrgA7QGqADtAboAO0B/C3WRvTXazUAAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('resolveAvatarUrl', () {
    test('direct https image resolves to its bytes', () async {
      final client = MockClient(
        (req) async => http.Response.bytes(
          _png,
          200,
          headers: {'content-type': 'image/png'},
        ),
      );
      final r = await resolveAvatarUrl(
        'https://example.com/a.png',
        client: client,
      );
      expect(r.directUrl, 'https://example.com/a.png');
      expect(r.bytes, _png);
    });

    test('Pinterest pin link resolves og:image, saves direct URL', () async {
      final client = MockClient((req) async {
        if (req.url.host.contains('pinterest')) {
          return http.Response(
            '<html><head><meta property="og:image" '
            'content="https://i.pinimg.com/originals/ab/cd.jpg?x=1&amp;y=2">'
            '</head></html>',
            200,
            headers: {'content-type': 'text/html'},
          );
        }
        return http.Response.bytes(
          _png,
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      });
      final r = await resolveAvatarUrl(
        'https://www.pinterest.com/pin/123456/',
        client: client,
      );
      expect(r.directUrl, 'https://i.pinimg.com/originals/ab/cd.jpg?x=1&y=2');
    });

    test('page without an image is an honest Arabic error', () async {
      final client = MockClient(
        (req) async => http.Response(
          '<html><head><title>pin</title></head></html>',
          200,
          headers: {'content-type': 'text/html'},
        ),
      );
      await expectLater(
        resolveAvatarUrl('https://pin.it/abc', client: client),
        throwsA(
          isA<AvatarResolveException>().having(
            (e) => e.message,
            'message',
            contains('Pinterest'),
          ),
        ),
      );
    });

    test('non-https and 404 are honest errors', () async {
      await expectLater(
        resolveAvatarUrl('http://example.com/a.png'),
        throwsA(isA<AvatarResolveException>()),
      );
      final client = MockClient((req) async => http.Response('no', 404));
      await expectLater(
        resolveAvatarUrl('https://example.com/gone.png', client: client),
        throwsA(
          isA<AvatarResolveException>().having(
            (e) => e.message,
            'message',
            contains('404'),
          ),
        ),
      );
    });
  });

  testWidgets('gallery pick -> crop -> save uploads and syncs', (t) async {
    SharedPreferences.setMockInitialValues({});
    await historyStore.load();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '/tmp',
        );
    String? synced;
    Uint8List? uploaded;
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceAvatarScreen(
          auth: FakeAuthGateway()..signedIn = true,
          onPickGallery: () async => _png,
          onUploadAvatar: (png) async {
            uploaded = png;
            return 'https://cdn.example.com/avatars/me.png?v=1';
          },
          onSyncAvatar: (v) async => synced = v,
        ),
      ),
    );
    await t.pump();
    await t.tap(find.text('اختر من المعرض'));
    await t.pump();
    expect(find.text('اعتماد القص'), findsOneWidget);
    // Let the auto-framing analysis land before approving the crop:
    // approving mid-framing must never capture the wrong region.
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 900)),
    );
    await t.pump();
    await t.ensureVisible(find.text('اعتماد القص'));
    await t.runAsync(() async {
      await t.tap(find.text('اعتماد القص'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await t.pump();
    expect(find.textContaining('القص جاهز'), findsOneWidget);
    await t.ensureVisible(find.text('حفظ الصورة'));
    await t.runAsync(() async {
      await t.tap(find.text('حفظ الصورة'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    expect(uploaded, isNotNull);
    expect(synced, 'https://cdn.example.com/avatars/me.png?v=1');
    expect(
      historyStore.avatarUrl,
      'https://cdn.example.com/avatars/me.png?v=1',
    );
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('smart framing: save directly, no forced approve or zoom', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await historyStore.load();
    historyStore.avatarUrl = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => '/tmp',
        );
    Uint8List? uploaded;
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceAvatarScreen(
          auth: FakeAuthGateway()..signedIn = true,
          onPickGallery: () async => _png,
          onUploadAvatar: (png) async {
            uploaded = png;
            return 'https://cdn.example.com/avatars/smart.png';
          },
          onSyncAvatar: (_) async {},
        ),
      ),
    );
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.text('اختر من المعرض'));
      await Future<void>.delayed(const Duration(milliseconds: 900));
    });
    await t.pump();
    expect(find.textContaining('تأطير تلقائي'), findsWidgets);
    expect(find.text('إعادة التأطير'), findsOneWidget);
    // Cover is the floor: never shrunk inside the circle with empty
    // corners (Hamza, 2026-12-28).
    final viewer = t.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    expect(viewer.minScale, 1);
    expect(viewer.boundaryMargin, EdgeInsets.zero);
    // No approve tap, no pinch: save captures the auto framing.
    await t.ensureVisible(find.text('حفظ الصورة'));
    await t.runAsync(() async {
      await t.tap(find.text('حفظ الصورة'));
      await Future<void>.delayed(const Duration(milliseconds: 800));
    });
    await t.pump();
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await t.pump();
    expect(uploaded, isNotNull);
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('tall image keeps aspect in crop circle, never stretched',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    await historyStore.load();
    await t.pumpWidget(
      MaterialApp(
        home: ReferenceAvatarScreen(
          auth: FakeAuthGateway()..signedIn = true,
          onPickGallery: () async => _tallPng,
          onUploadAvatar: (_) async => 'https://cdn.example.com/a.png',
          onSyncAvatar: (_) async {},
        ),
      ),
    );
    await t.pump();
    await t.runAsync(() async {
      await t.tap(find.text('اختر من المعرض'));
      await Future<void>.delayed(const Duration(milliseconds: 900));
    });
    await t.pump();
    // Wait for the framing analysis to land (dimensions known).
    for (var i = 0;
        i < 20 && find.textContaining('جارٍ تأطير').evaluate().isNotEmpty;
        i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await t.pump();
    }
    final viewer = t.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    // Child overflows the circle at cover size; clamping it into
    // the square stretched tall figures (Hamza, 2026-12-28).
    expect(viewer.constrained, isFalse);
    final image = find.descendant(
      of: find.byType(InteractiveViewer),
      matching: find.byType(Image),
    );
    expect(t.widget<Image>(image).fit, BoxFit.cover);
    final size = t.getSize(image);
    // 64x192 at cover: 280 wide, 840 tall — aspect preserved.
    expect(size.width, closeTo(280, 1));
    expect(size.height, closeTo(840, 2));
    await t.pump(const Duration(seconds: 2));
  });
}
