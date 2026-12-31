// External player (approved preview 2026-12-30): settings
// persistence, iOS scheme / Android intent construction, and the
// Arabic-subtitle handoff decision incl. the not-shareable and
// no-Arabic fallbacks. Device launch itself is verified on Hamza's
// iPhone; everything decidable without a device is pinned here.
import 'package:anivio/data/prefs.dart';
import 'package:anivio/player/external_player.dart';
import 'package:anivio/player/stream_source.dart';
import 'package:anivio/screens/playback_quality_reference.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/widgets.dart' show Size, ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:shared_preferences/shared_preferences.dart';

PlayableStream stream({
  String url = 'https://cdn.example/ep1-720.mp4',
  String quality = '720p',
  bool hardsub = false,
  bool rawVideo = false,
  bool isM3u8 = false,
  Map<String, String> headers = const {},
  bool ipBound = false,
  String? proxyUrl,
  List<SubtitleTrack> subtitles = const [],
}) => PlayableStream(
  url: url,
  audio: AudioKind.sub,
  quality: quality,
  hardsub: hardsub,
  rawVideo: rawVideo,
  isM3u8: isM3u8,
  headers: headers,
  ipBound: ipBound,
  proxyUrl: proxyUrl,
  subtitles: subtitles,
);

SubtitleTrack arabic({String? url}) => SubtitleTrack(
  lang: 'ar',
  label: 'العربية',
  loadSrt: () async => '1\n00:00:01,000 --> 00:00:02,000\nمرحبا\n',
  url: url,
);

void main() {
  group('settings persistence', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.load();
    });

    test('internal is the default, auto the default player', () {
      expect(Prefs.playerMode, 'internal');
      expect(Prefs.externalPlayerChosen, isFalse);
      expect(Prefs.externalPlayer, 'auto');
    });

    test('choice persists across reload', () async {
      Prefs.setPlayerMode('external');
      Prefs.setExternalPlayer('infuse');
      // Let the async writes land, then reload from the store.
      await Future<void>.delayed(Duration.zero);
      Prefs.playerMode = 'internal';
      Prefs.externalPlayer = 'auto';
      await Prefs.load();
      expect(Prefs.playerMode, 'external');
      expect(Prefs.externalPlayerChosen, isTrue);
      expect(Prefs.externalPlayer, 'infuse');
    });

    test('invalid stored values fall back to internal/auto', () async {
      SharedPreferences.setMockInitialValues({
        'pref_player_mode': 'sideways',
        'pref_external_player': 'mpv',
      });
      await Prefs.load();
      expect(Prefs.playerMode, 'internal');
      expect(Prefs.externalPlayer, 'auto');
    });
  });

  group('platform rows', () {
    test('MX is Android-only, Infuse iOS-only', () {
      expect(externalPlayersFor(isIOS: true), [
        ExternalPlayerChoice.auto,
        ExternalPlayerChoice.vlc,
        ExternalPlayerChoice.infuse,
      ]);
      expect(externalPlayersFor(isIOS: false), [
        ExternalPlayerChoice.auto,
        ExternalPlayerChoice.vlc,
        ExternalPlayerChoice.mx,
      ]);
    });

    test('a choice from the other platform degrades to auto', () {
      expect(
        externalChoiceForPlatform(ExternalPlayerChoice.mx, isIOS: true),
        ExternalPlayerChoice.auto,
      );
      expect(
        externalChoiceForPlatform(ExternalPlayerChoice.infuse, isIOS: false),
        ExternalPlayerChoice.auto,
      );
      expect(
        externalChoiceForPlatform(ExternalPlayerChoice.vlc, isIOS: true),
        ExternalPlayerChoice.vlc,
      );
    });
  });

  group('iOS scheme urls', () {
    test('VLC x-callback carries stream and Arabic subtitle urls', () {
      final url = iosExternalUrl(
        ExternalPlayerChoice.vlc,
        streamUrl: 'https://cdn.example/ep 1.mp4?token=a&b=c',
        subtitleUrl: 'https://cdn.example/ar.vtt?x=1&y=2',
      );
      expect(url.scheme, 'vlc-x-callback');
      expect(
        url.queryParameters['url'],
        'https://cdn.example/ep 1.mp4?token=a&b=c',
      );
      expect(url.queryParameters['sub'], 'https://cdn.example/ar.vtt?x=1&y=2');
    });

    test('Infuse play url, no sub parameter for hardsub', () {
      final url = iosExternalUrl(
        ExternalPlayerChoice.infuse,
        streamUrl: 'https://cdn.example/ep1.m3u8',
      );
      expect(url.scheme, 'infuse');
      expect(url.queryParameters['url'], 'https://cdn.example/ep1.m3u8');
      expect(url.queryParameters.containsKey('sub'), isFalse);
    });

    test('store urls point at the right player', () {
      expect(
        externalPlayerStoreUrl(
          ExternalPlayerChoice.infuse,
          isIOS: true,
        ).toString(),
        contains('1136220934'),
      );
      expect(
        externalPlayerStoreUrl(
          ExternalPlayerChoice.mx,
          isIOS: false,
        ).toString(),
        contains('com.mxtech.videoplayer.ad'),
      );
    });
  });

  group('android intent spec', () {
    AndroidExternalIntent? build(
      ExternalPlayerChoice choice,
      Set<String> installed,
    ) => androidExternalIntent(
      choice,
      streamUrl: 'https://cdn.example/ep1.mkv',
      isM3u8: false,
      title: 'Title — الحلقة 1',
      subtitleUrl: 'https://cdn.example/ar.srt',
      positionMs: 42000,
      installedPackages: installed,
    );

    test('MX chosen and installed (free, then pro)', () {
      expect(
        build(ExternalPlayerChoice.mx, {'com.mxtech.videoplayer.ad'})?.package,
        'com.mxtech.videoplayer.ad',
      );
      expect(
        build(ExternalPlayerChoice.mx, {'com.mxtech.videoplayer.pro'})?.package,
        'com.mxtech.videoplayer.pro',
      );
    });

    test('chosen player missing returns null (not-installed prompt)', () {
      expect(build(ExternalPlayerChoice.mx, {'org.videolan.vlc'}), isNull);
      expect(build(ExternalPlayerChoice.vlc, {}), isNull);
      expect(build(ExternalPlayerChoice.infuse, {'org.videolan.vlc'}), isNull);
    });

    test('auto prefers MX, then VLC, then the system chooser', () {
      expect(
        build(ExternalPlayerChoice.auto, {
          'org.videolan.vlc',
          'com.mxtech.videoplayer.ad',
        })?.package,
        'com.mxtech.videoplayer.ad',
      );
      expect(
        build(ExternalPlayerChoice.auto, {'org.videolan.vlc'})?.package,
        'org.videolan.vlc',
      );
      final chooser = build(ExternalPlayerChoice.auto, {});
      expect(chooser, isNotNull);
      expect(chooser!.package, isNull);
    });

    test('mime type follows the real container', () {
      expect(
        externalMimeType('https://x/ep.m3u8', isM3u8: false),
        'application/x-mpegURL',
      );
      expect(
        externalMimeType('https://x/ep.mp4', isM3u8: true),
        'application/x-mpegURL',
      );
      expect(
        externalMimeType('https://x/ep.mkv?token=1', isM3u8: false),
        'video/x-matroska',
      );
      expect(externalMimeType('https://x/ep.mp4', isM3u8: false), 'video/mp4');
    });

    test('channel args carry subtitle and position', () {
      final args = build(ExternalPlayerChoice.vlc, {
        'org.videolan.vlc',
      })!.toChannelArgs();
      expect(args['subtitleUrl'], 'https://cdn.example/ar.srt');
      expect(args['positionMs'], 42000);
      expect(args['title'], 'Title — الحلقة 1');
    });
  });

  group('handoff planning (Arabic-only rule)', () {
    test('hardsub opens with no subtitle parameter', () {
      final v = stream(hardsub: true);
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: true,
      );
      expect(plan.kind, ExternalHandoffKind.open);
      expect(plan.subtitleUrl, isNull);
      expect(plan.subtitleSrt, isNull);
    });

    test('soft Arabic track URL is handed over', () {
      final v = stream(subtitles: [arabic(url: 'https://cdn.example/ar.vtt')]);
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: true,
      );
      expect(plan.kind, ExternalHandoffKind.open);
      expect(plan.subtitleUrl, 'https://cdn.example/ar.vtt');
    });

    test('chosen quality tier wins over another shareable tier', () {
      final chosen = stream(
        url: 'https://cdn.example/ep1-1080.mp4',
        quality: '1080p',
        subtitles: [arabic(url: 'https://cdn.example/ar.vtt')],
      );
      final other = stream(hardsub: true);
      final plan = planExternalHandoff(
        variants: [other, chosen],
        preferred: chosen,
        isIOS: false,
      );
      expect(plan.stream?.quality, '1080p');
    });

    test('inside the tier, a header-free shareable copy wins', () {
      final withHeaders = stream(
        url: 'https://cdn.example/a.mp4',
        headers: const {'Referer': 'https://example.com/'},
        subtitles: [arabic(url: 'https://cdn.example/ar.vtt')],
      );
      final clean = stream(
        url: 'https://cdn.example/b.mp4',
        subtitles: [arabic(url: 'https://cdn.example/ar.vtt')],
      );
      final plan = planExternalHandoff(
        variants: [withHeaders, clean],
        preferred: withHeaders,
        isIOS: true,
      );
      expect(plan.stream?.url, 'https://cdn.example/b.mp4');
    });

    test('Arabic content only: Android file, iOS not shareable', () {
      final v = stream(rawVideo: true);
      const srt = '1\n00:00:01,000 --> 00:00:02,000\nمرحبا\n';
      final android = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: false,
        addonSrt: srt,
      );
      expect(android.kind, ExternalHandoffKind.open);
      expect(android.subtitleSrt, srt);
      final ios = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: true,
        addonSrt: srt,
      );
      expect(ios.kind, ExternalHandoffKind.subtitleNotShareable);
    });

    test('Arabic track without URL is not shareable on iOS', () {
      final v = stream(subtitles: [arabic()]);
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: true,
      );
      expect(plan.kind, ExternalHandoffKind.subtitleNotShareable);
    });

    test('no Arabic anywhere is the honest failure, never raw', () {
      final v = stream(rawVideo: true);
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: false,
      );
      expect(plan.kind, ExternalHandoffKind.noArabic);
    });

    test('header-gated hardsub never opens bare on iOS (the 403)', () {
      // One Piece ep.1 shape: burned Arabic, file needs
      // Referer+Cookie; Infuse/VLC schemes cannot send them.
      final v = stream(
        hardsub: true,
        headers: const {'Referer': 'https://example.com/', 'Cookie': 's=1'},
      );
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: true,
        choice: ExternalPlayerChoice.infuse,
      );
      expect(plan.kind, ExternalHandoffKind.streamNotShareable);
      expect(plan.stream, isNull);
    });

    test('header-gated stream opens on Android MX with its headers', () {
      final v = stream(
        hardsub: true,
        headers: const {'Referer': 'https://example.com/', 'Cookie': 's=1'},
      );
      for (final choice in [
        ExternalPlayerChoice.mx,
        ExternalPlayerChoice.auto,
      ]) {
        final plan = planExternalHandoff(
          variants: [v],
          preferred: v,
          isIOS: false,
          choice: choice,
        );
        expect(plan.kind, ExternalHandoffKind.open);
        expect(plan.headers['Cookie'], 's=1');
      }
      final vlc = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: false,
        choice: ExternalPlayerChoice.vlc,
      );
      expect(vlc.kind, ExternalHandoffKind.streamNotShareable);
    });

    test('ip-bound variant is never handed over', () {
      final v = stream(hardsub: true, ipBound: true);
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: false,
        choice: ExternalPlayerChoice.mx,
      );
      expect(plan.kind, ExternalHandoffKind.streamNotShareable);
    });

    test('gated stream with proxy opens through the other server', () {
      // One Piece ep.1 shape + signed Altare proxy_url: Infuse
      // opens the proxy, never the bare gated file, no headers.
      final v = stream(
        hardsub: true,
        headers: const {'Referer': 'https://example.com/', 'Cookie': 's=1'},
        proxyUrl: 'https://peer.example/proxy/stream?t=signed',
      );
      for (final choice in [
        ExternalPlayerChoice.infuse,
        ExternalPlayerChoice.vlc,
        ExternalPlayerChoice.auto,
      ]) {
        final plan = planExternalHandoff(
          variants: [v],
          preferred: v,
          isIOS: true,
          choice: choice,
        );
        expect(plan.kind, ExternalHandoffKind.open);
        expect(plan.viaProxy, isTrue);
        expect(plan.openUrl, 'https://peer.example/proxy/stream?t=signed');
        expect(plan.headers, isEmpty);
      }
    });

    test('direct ungated copy beats the proxy in the same tier', () {
      final gated = stream(
        url: 'https://cdn.example/gated.mp4',
        hardsub: true,
        headers: const {'Cookie': 's=1'},
        proxyUrl: 'https://peer.example/proxy/stream?t=signed',
      );
      final free = stream(
        url: 'https://cdn.example/free.mp4',
        hardsub: true,
      );
      final plan = planExternalHandoff(
        variants: [gated, free],
        preferred: gated,
        isIOS: true,
      );
      expect(plan.kind, ExternalHandoffKind.open);
      expect(plan.viaProxy, isFalse);
      expect(plan.openUrl, 'https://cdn.example/free.mp4');
    });

    test('explicit MX keeps direct headers; auto prefers the proxy', () {
      final v = stream(
        hardsub: true,
        headers: const {'Cookie': 's=1'},
        proxyUrl: 'https://peer.example/proxy/stream?t=signed',
      );
      final mx = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: false,
        choice: ExternalPlayerChoice.mx,
      );
      expect(mx.viaProxy, isFalse);
      expect(mx.headers['Cookie'], 's=1');
      // Auto may land on VLC/chooser, which cannot send headers:
      // the proxy is the honest open there.
      final auto = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: false,
        choice: ExternalPlayerChoice.auto,
      );
      expect(auto.viaProxy, isTrue);
      expect(auto.headers, isEmpty);
    });

    test('ip-bound with proxy opens through the other server', () {
      final v = stream(
        hardsub: true,
        ipBound: true,
        proxyUrl: 'https://peer.example/proxy/stream?t=signed',
      );
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: true,
      );
      expect(plan.kind, ExternalHandoffKind.open);
      expect(plan.viaProxy, isTrue);
    });

    test('proxy does not rescue split-audio or subtitle-less raw', () {
      final split = PlayableStream(
        url: 'https://cdn.example/v.mp4',
        audio: AudioKind.sub,
        quality: '720p',
        hardsub: true,
        headers: const {'Cookie': 's=1'},
        externalAudioUrl: 'https://cdn.example/a.m4a',
        proxyUrl: 'https://peer.example/proxy/stream?t=signed',
      );
      expect(
        planExternalHandoff(
          variants: [split],
          preferred: split,
          isIOS: true,
        ).kind,
        ExternalHandoffKind.streamNotShareable,
      );
      final raw = stream(
        rawVideo: true,
        headers: const {'Cookie': 's=1'},
        proxyUrl: 'https://peer.example/proxy/stream?t=signed',
      );
      expect(
        planExternalHandoff(variants: [raw], preferred: raw, isIOS: true)
            .kind,
        ExternalHandoffKind.noArabic,
      );
    });

    test('probe verdict: refusal/html gated, media playable', () {
      expect(externalProbeVerdict(403, 'text/html'), ExternalProbe.gated);
      expect(externalProbeVerdict(200, 'text/html'), ExternalProbe.gated);
      expect(externalProbeVerdict(206, 'video/mp4'), ExternalProbe.playable);
      expect(
        externalProbeVerdict(200, 'application/vnd.apple.mpegurl'),
        ExternalProbe.playable,
      );
    });

    test('subtitles off by the user mirrors the internal exception', () {
      final v = stream(rawVideo: true);
      final plan = planExternalHandoff(
        variants: [v],
        preferred: v,
        isIOS: true,
        subsOn: false,
      );
      expect(plan.kind, ExternalHandoffKind.open);
      expect(plan.subtitleUrl, isNull);
    });
  });

  group('settings section (approved preview)', () {
    Future<void> pumpScreen(
      WidgetTester t, {
      required TargetPlatform platform,
    }) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view.physicalSize = const Size(402, 1600);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(home: ReferencePlaybackQualityScreen(onBack: () {})),
      );
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
    }

    testWidgets('iOS external shows Infuse, never MX; tap persists', (t) async {
      SharedPreferences.setMockInitialValues({
        'pref_player_mode': 'external',
        'pref_external_player': 'auto',
      });
      await Prefs.load();
      await pumpScreen(t, platform: TargetPlatform.iOS);
      expect(find.text('المشغّل'), findsOneWidget);
      expect(find.text('خارجي'), findsWidgets);
      expect(find.text('Infuse'), findsOneWidget);
      expect(find.text('MX Player'), findsNothing);
      expect(find.text('الأفضل'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('externalPlayer-vlc')));
      await t.pump();
      expect(Prefs.externalPlayer, 'vlc');
    });

    testWidgets('Android external shows MX, never Infuse', (t) async {
      SharedPreferences.setMockInitialValues({'pref_player_mode': 'external'});
      await Prefs.load();
      await pumpScreen(t, platform: TargetPlatform.android);
      expect(find.text('MX Player'), findsOneWidget);
      expect(find.text('Infuse'), findsNothing);
    });

    testWidgets('internal default hides the player rows', (t) async {
      SharedPreferences.setMockInitialValues({});
      await Prefs.load();
      await pumpScreen(t, platform: TargetPlatform.iOS);
      expect(find.text('داخلي'), findsWidgets);
      expect(find.text('Infuse'), findsNothing);
      expect(
        find.text('المشغّل الأساسي داخل التطبيق، بالترجمة والتقدّم والتخطي.'),
        findsOneWidget,
      );
    });
  });
}
