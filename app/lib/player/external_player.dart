// External-player handoff (approved preview
// anivio-external-player-preview.html, Hamza 2026-12-30): when the
// user picks «خارجي» in التشغيل والجودة, an episode tap resolves the
// stream and its Arabic subtitles exactly as the internal player
// does, then hands the chosen real quality tier to the external
// player. The Arabic-only rule is unchanged: a stream opens
// externally only with Arabic subtitles (burned in, or a soft Arabic
// track the external player can actually receive), unless the user
// turned subtitles off themselves — the same exception the internal
// player already honours. Provider/source names never reach the
// external player or the UI; only the episode title does.
//
// A gated stream (headers / IP-bound) that carries a signed
// proxyUrl opens through the other backend copy (Altare), which
// fetches it with its source headers and streams it through —
// Hamza 2027-01-01: «خليها تمر من الخادم الاخر». Direct ungated
// always wins (no server bandwidth); the proxy is probed before
// handoff and a proven-dead proxy falls back honestly.
//
// Progress: external players do not report a stop position back, so
// nothing here fakes progress — the saved resume position is passed
// where the player accepts it (Android) and otherwise simply kept.
import 'dart:convert' show utf8;
import 'dart:io' show HttpClient;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart' show MethodChannel, PlatformException;
import 'package:url_launcher/url_launcher.dart' show canLaunchUrl, launchUrl;

import 'stream_source.dart' show PlayableStream;

/// The external players the settings screen offers. [auto] picks the
/// best installed one for the platform at handoff time.
enum ExternalPlayerChoice { auto, vlc, mx, infuse }

extension ExternalPlayerChoiceName on ExternalPlayerChoice {
  /// Persisted value (Prefs.externalPlayer).
  String get stored => name;

  /// Arabic display name for messages. Latin player names stay Latin,
  /// exactly as the approved preview writes them.
  String get label => switch (this) {
    ExternalPlayerChoice.auto => 'تلقائي',
    ExternalPlayerChoice.vlc => 'VLC',
    ExternalPlayerChoice.mx => 'MX Player',
    ExternalPlayerChoice.infuse => 'Infuse',
  };

  static ExternalPlayerChoice fromStored(String? value) =>
      ExternalPlayerChoice.values.firstWhere(
        (c) => c.name == value,
        orElse: () => ExternalPlayerChoice.auto,
      );
}

/// Players offered on a platform, in the preview's order. MX Player
/// is Android-only, Infuse is iOS-only; neither row ever shows on the
/// other platform.
List<ExternalPlayerChoice> externalPlayersFor({required bool isIOS}) => [
  ExternalPlayerChoice.auto,
  ExternalPlayerChoice.vlc,
  if (isIOS) ExternalPlayerChoice.infuse else ExternalPlayerChoice.mx,
];

/// A stored choice that does not exist on this platform (e.g. MX
/// picked on Android, then the settings restored on iPhone) falls
/// back to [ExternalPlayerChoice.auto] instead of a dead row.
ExternalPlayerChoice externalChoiceForPlatform(
  ExternalPlayerChoice choice, {
  required bool isIOS,
}) => externalPlayersFor(isIOS: isIOS).contains(choice)
    ? choice
    : ExternalPlayerChoice.auto;

/// What the handoff decided, before anything is launched.
enum ExternalHandoffKind {
  /// Open the external player with [ExternalHandoff.stream].
  open,

  /// Arabic subtitles exist but only as in-app content (addon file,
  /// speech-to-text, downloaded sidecar) that this platform's
  /// external players cannot receive. Never open raw: the user is
  /// offered the internal player instead.
  subtitleNotShareable,

  /// The stream itself is gated behind request headers / an
  /// IP-bound token / split audio that this platform's external
  /// players cannot receive (Infuse/VLC URL schemes carry no
  /// headers; a bare open is the 403 Hamza hit on One Piece ep.1,
  /// whose file needs Referer+Cookie), and it carries no signed
  /// proxy URL through the other server either. Never hand it
  /// over raw: offer the internal player instead. Android MX
  /// Player is the one direct exception — its intent accepts a
  /// headers extra.
  streamNotShareable,

  /// No Arabic subtitles anywhere for this episode — the same honest
  /// failure the internal player shows, never an English/raw open.
  noArabic,
}

class ExternalHandoff {
  const ExternalHandoff({
    required this.kind,
    this.stream,
    this.subtitleUrl,
    this.subtitleSrt,
    this.headers = const {},
    this.viaProxy = false,
  });

  /// The URL the external player actually opens: the signed
  /// proxy URL through the other server for a gated stream,
  /// otherwise the stream's own URL.
  String? get openUrl =>
      viaProxy ? stream?.proxyUrl : stream?.url;

  /// True when [openUrl] passes through the other backend copy
  /// (Altare) because the source itself is gated.
  final bool viaProxy;

  final ExternalHandoffKind kind;

  /// The variant to open (the chosen real quality tier).
  final PlayableStream? stream;

  /// Arabic subtitle file URL the external player can fetch itself.
  final String? subtitleUrl;

  /// Arabic subtitle content (SRT/VTT text) for platforms that can
  /// receive a local file (Android). Null when [subtitleUrl] is set
  /// or the subtitles are burned in.
  final String? subtitleSrt;

  /// Source request headers the stream needs. Only ever non-empty
  /// when the receiving player can actually send them (Android MX
  /// Player's headers intent extra); gated streams for every other
  /// player plan as [ExternalHandoffKind.streamNotShareable].
  final Map<String, String> headers;
}

/// Picks the variant and Arabic track for an external open.
///
/// [variants] is the resolved list, [preferred] the variant the
/// internal player would open (default-quality setting / data saver
/// already applied by the caller). The preferred tier wins; inside
/// that tier a copy whose Arabic track is shareable — and which needs
/// no request headers an external player cannot send — beats one
/// that is not. Only when no copy of the chosen tier can open
/// externally does another tier get its chance, best first as the
/// source ordered them.
///
/// [addonSrt] is Arabic subtitle content resolved from the user's
/// addons / speech-to-text, when the caller already fetched it; it
/// makes a raw variant openable on Android (local file) only.
/// [subsOn] mirrors the internal rule: subtitles the user turned
/// off themselves are the one no-subtitle exception.
ExternalHandoff planExternalHandoff({
  required List<PlayableStream> variants,
  required PlayableStream preferred,
  required bool isIOS,
  bool subsOn = true,
  String? addonSrt,
  ExternalPlayerChoice choice = ExternalPlayerChoice.auto,
}) {
  if (variants.isEmpty) {
    return const ExternalHandoff(kind: ExternalHandoffKind.noArabic);
  }
  final ordered = <PlayableStream>[
    preferred,
    for (final v in variants)
      if (v.url != preferred.url) v,
  ];

  String? arabicUrl(PlayableStream v) {
    for (final t in v.subtitles) {
      if (t.lang == 'ar' && (t.url?.isNotEmpty ?? false)) return t.url;
    }
    return null;
  }

  bool hasArabic(PlayableStream v) =>
      v.hardsub || v.subtitles.any((t) => t.lang == 'ar');

  /// Shareable Arabic on this platform: burned in, a fetchable URL,
  /// or (Android only) subtitle content we can hand over as a file.
  bool shareable(PlayableStream v) =>
      !subsOn ||
      v.hardsub ||
      arabicUrl(v) != null ||
      (!isIOS && addonSrt != null && addonSrt.isNotEmpty);

  // A stream an external player cannot actually fetch: IP-bound to
  // the backend, bounded-range-only, split video/audio, or gated
  // behind headers the chosen player cannot send. MX Player (and
  // auto on Android, which then must land on MX) accepts headers;
  // Infuse/VLC schemes do not — handing those the bare URL is a
  // guaranteed 403 in the other app.
  final mxCapable =
      !isIOS &&
      (choice == ExternalPlayerChoice.mx ||
          choice == ExternalPlayerChoice.auto);
  bool gated(PlayableStream v) =>
      v.ipBound ||
      v.boundedRange ||
      v.externalAudioUrl != null ||
      (v.headers.isNotEmpty && !mxCapable);

  /// A gated copy the other server can carry: signed proxy URL
  /// present, and nothing the proxy cannot fix (split audio /
  /// bounded-range trailer files stay internal-only).
  bool proxyable(PlayableStream v) =>
      (v.proxyUrl?.isNotEmpty ?? false) &&
      !v.boundedRange &&
      v.externalAudioUrl == null &&
      (v.headers.isNotEmpty || v.ipBound);

  ExternalHandoff openWith(PlayableStream v, {bool viaProxy = false}) =>
      ExternalHandoff(
        kind: ExternalHandoffKind.open,
        stream: v,
        viaProxy: viaProxy,
        headers: !viaProxy && mxCapable ? v.headers : const {},
        subtitleUrl: subsOn && !v.hardsub ? arabicUrl(v) : null,
        subtitleSrt: subsOn && !v.hardsub && arabicUrl(v) == null && !isIOS
            ? addonSrt
            : null,
      );

  // Order inside one tier, cheapest honest open first:
  // 1. direct header-free (no server bandwidth),
  // 2. explicit MX Player with its headers extra (also direct),
  // 3. through the other server's signed proxy (any player),
  // 4. auto-on-Android MX headers (must land on MX; the proxy
  //    above already covers VLC/chooser, so this is last).
  // A gated copy with none of these is never opened bare — that
  // was the 403.
  ExternalHandoff? pick(Iterable<PlayableStream> pool) {
    for (final v in pool) {
      if (shareable(v) && !gated(v) && v.headers.isEmpty) return openWith(v);
    }
    if (choice == ExternalPlayerChoice.mx && mxCapable) {
      for (final v in pool) {
        if (shareable(v) && !gated(v)) return openWith(v);
      }
    }
    for (final v in pool) {
      if (shareable(v) && proxyable(v)) return openWith(v, viaProxy: true);
    }
    for (final v in pool) {
      if (shareable(v) && !gated(v)) return openWith(v);
    }
    return null;
  }

  // The chosen tier first; only when no copy of it can open
  // externally with Arabic does another real tier get its chance.
  final tier = ordered.where((v) => v.qualityKey == preferred.qualityKey);
  final chosen = pick(tier) ?? pick(ordered);
  if (chosen != null) return chosen;
  // Nothing openable. Arabic on a gated stream → the stream cannot
  // leave the app; Arabic only as in-app content → the subtitle
  // cannot; no Arabic at all → the honest unavailable failure.
  final arabicExists =
      ordered.any(hasArabic) || (addonSrt != null && addonSrt.isNotEmpty);
  if (!arabicExists) {
    return const ExternalHandoff(kind: ExternalHandoffKind.noArabic);
  }
  final gatedArabic = ordered.any((v) => shareable(v) && gated(v));
  return ExternalHandoff(
    kind: gatedArabic
        ? ExternalHandoffKind.streamNotShareable
        : ExternalHandoffKind.subtitleNotShareable,
  );
}

/// iOS URL-scheme handoff for one player. VLC and Infuse both take
/// x-callback URLs with the stream and subtitle URLs percent-encoded;
/// the subtitle parameter is included only when there is a soft
/// Arabic track to send (hardsub needs none).
Uri iosExternalUrl(
  ExternalPlayerChoice choice, {
  required String streamUrl,
  String? subtitleUrl,
}) {
  final stream = Uri.encodeComponent(streamUrl);
  final sub = subtitleUrl == null
      ? ''
      : '&sub=${Uri.encodeComponent(subtitleUrl)}';
  return switch (choice) {
    ExternalPlayerChoice.infuse => Uri.parse(
      'infuse://x-callback-url/play?url=$stream$sub',
    ),
    // VLC (and auto's fallback): vlc-x-callback is VideoLAN's
    // documented stream handoff; plain vlc:// cannot carry subs.
    _ => Uri.parse('vlc-x-callback://x-callback-url/stream?url=$stream$sub'),
  };
}

/// Store page for installing a player that is not on the device.
Uri externalPlayerStoreUrl(ExternalPlayerChoice choice, {required bool isIOS}) {
  if (isIOS) {
    // App Store ids: VLC for Mobile, Infuse.
    final id = choice == ExternalPlayerChoice.infuse
        ? '1136220934'
        : '650377962';
    return Uri.parse('https://apps.apple.com/app/id$id');
  }
  final pkg = choice == ExternalPlayerChoice.mx
      ? 'com.mxtech.videoplayer.ad'
      : 'org.videolan.vlc';
  return Uri.parse('https://play.google.com/store/apps/details?id=$pkg');
}

/// Android intent specification for one player, built purely so the
/// construction is testable without a device. The Kotlin side turns
/// this into a real Intent; [package] null means the system chooser
/// (auto with neither known player installed).
class AndroidExternalIntent {
  const AndroidExternalIntent({
    required this.package,
    required this.url,
    required this.mimeType,
    required this.title,
    this.subtitleUrl,
    this.subtitleSrt,
    this.positionMs,
    this.headers = const {},
  });

  final String? package;
  final String url;
  final String mimeType;
  final String title;
  final String? subtitleUrl;
  final String? subtitleSrt;
  final int? positionMs;

  /// Source headers for MX Player's flat name/value `headers`
  /// intent extra. Empty for header-free streams.
  final Map<String, String> headers;

  Map<String, Object?> toChannelArgs() => {
    'package': package,
    'url': url,
    'mimeType': mimeType,
    'title': title,
    'subtitleUrl': subtitleUrl,
    'subtitleSrt': subtitleSrt,
    'positionMs': positionMs,
    'headers': [
      for (final e in headers.entries) ...[e.key, e.value],
    ],
  };
}

const mxPlayerPackages = [
  'com.mxtech.videoplayer.ad',
  'com.mxtech.videoplayer.pro',
];
const vlcAndroidPackage = 'org.videolan.vlc';

String externalMimeType(String url, {required bool isM3u8}) {
  if (isM3u8) return 'application/x-mpegURL';
  final path = (Uri.tryParse(url)?.path ?? url).toLowerCase();
  if (path.endsWith('.mkv')) return 'video/x-matroska';
  if (path.endsWith('.webm')) return 'video/webm';
  if (path.endsWith('.m3u8')) return 'application/x-mpegURL';
  return 'video/mp4';
}

/// The Android intent for [choice]. [installedPackages] is what the
/// device reported (MX free/pro, VLC); auto prefers MX (lightest on
/// old phones, the reason this feature exists), then VLC, then the
/// system chooser. A specifically chosen player that is not
/// installed returns null — the caller shows the honest
/// not-installed message instead of a dead tap.
AndroidExternalIntent? androidExternalIntent(
  ExternalPlayerChoice choice, {
  required String streamUrl,
  String? mimeUrl,
  required bool isM3u8,
  required String title,
  String? subtitleUrl,
  String? subtitleSrt,
  int? positionMs,
  Map<String, String> headers = const {},
  required Set<String> installedPackages,
}) {
  String? pkg;
  switch (choice) {
    case ExternalPlayerChoice.mx:
      pkg = mxPlayerPackages.firstWhere(
        installedPackages.contains,
        orElse: () => '',
      );
      if (pkg.isEmpty) return null;
    case ExternalPlayerChoice.vlc:
      // VLC's intent carries no headers: a gated stream would 403.
      if (headers.isNotEmpty) return null;
      if (!installedPackages.contains(vlcAndroidPackage)) return null;
      pkg = vlcAndroidPackage;
    case ExternalPlayerChoice.auto:
      pkg = mxPlayerPackages.firstWhere(
        installedPackages.contains,
        orElse: () => '',
      );
      if (pkg.isEmpty && installedPackages.contains(vlcAndroidPackage)) {
        pkg = vlcAndroidPackage;
      }
      // A gated stream may only land on MX (the headers extra);
      // the chooser/VLC would open it bare and 403.
      if (pkg.isEmpty && headers.isNotEmpty) return null;
      if (pkg.isEmpty) pkg = null; // system chooser
    case ExternalPlayerChoice.infuse:
      return null; // iOS only; never offered on Android.
  }
  return AndroidExternalIntent(
    package: pkg,
    url: streamUrl,
    mimeType: externalMimeType(mimeUrl ?? streamUrl, isM3u8: isM3u8),
    title: title,
    subtitleUrl: subtitleUrl,
    subtitleSrt: subtitleSrt,
    positionMs: positionMs,
    headers: headers,
  );
}

/// What a bare, header-free fetch of the stream proved — exactly
/// what an external player would get opening the URL itself.
enum ExternalProbe { playable, gated, unknown }

/// Pure verdict for one probe response. An explicit refusal or an
/// HTML challenge page means gated; a media answer means playable.
ExternalProbe externalProbeVerdict(int status, String? contentType) {
  final type = (contentType ?? '').toLowerCase();
  if (status >= 400) return ExternalProbe.gated;
  if (type.contains('text/html')) return ExternalProbe.gated;
  if (status == 200 || status == 206) return ExternalProbe.playable;
  return ExternalProbe.unknown;
}

/// Fetches [stream] the way the external player would: no source
/// headers, no cookies. Some CDNs gate streams whose payload carries
/// no headers at all (the internal player survives those through
/// its loopback proxy adding Referer/User-Agent), so planning on
/// `headers.isEmpty` alone still handed over 403s. HLS probes the
/// playlist and its first segment/variant; a file probes one small
/// range. Network failure/timeout is [ExternalProbe.unknown] — the
/// handoff proceeds rather than blocking on a slow connection; only
/// an explicit refusal stops it. With [strict] (a proxy [openUrl]
/// through the other server) a network failure is gated instead:
/// the proxy must prove it can carry the episode before handoff.
Future<ExternalProbe> probeExternalStream(
  PlayableStream stream, {
  String? openUrl,
  bool strict = false,
}) async {
  final url = openUrl ?? stream.url;
  if (!url.startsWith('http') ||
      (openUrl == null && stream.headers.isNotEmpty)) {
    return ExternalProbe.playable;
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    Future<({int status, String? type, List<int> body})> fetch(
      String url, {
      bool range = false,
      bool readBody = false,
    }) async {
      final req = await client
          .getUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 8));
      if (range) req.headers.set('Range', 'bytes=0-1023');
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = <int>[];
      if (readBody && res.statusCode < 400) {
        await for (final chunk in res.timeout(const Duration(seconds: 8))) {
          body.addAll(chunk);
          if (body.length > 512 * 1024) break;
        }
      } else {
        await res.drain<void>().timeout(const Duration(seconds: 8));
      }
      return (
        status: res.statusCode,
        type: res.headers.contentType?.mimeType,
        body: body,
      );
    }

    if (!stream.isM3u8) {
      final r = await fetch(url, range: true);
      return externalProbeVerdict(r.status, r.type);
    }
    // A proxied playlist is already the right playlist (children
    // rewritten through the proxy); the master shortcut only
    // applies to a direct open.
    var playlistUrl = openUrl ?? stream.masterUrl ?? stream.url;
    for (var depth = 0; depth < 3; depth++) {
      final r = await fetch(playlistUrl, readBody: true);
      final verdict = externalProbeVerdict(r.status, r.type);
      if (verdict != ExternalProbe.playable) return verdict;
      final text = utf8.decode(r.body, allowMalformed: true);
      if (!text.trimLeft().startsWith('#EXTM3U')) return ExternalProbe.gated;
      final next = text
          .split('\n')
          .map((l) => l.trim())
          .firstWhere(
            (l) => l.isNotEmpty && !l.startsWith('#'),
            orElse: () => '',
          );
      if (next.isEmpty) return ExternalProbe.unknown;
      final resolved = Uri.parse(playlistUrl).resolve(next).toString();
      if (resolved.toLowerCase().contains('.m3u8')) {
        playlistUrl = resolved;
        continue;
      }
      final seg = await fetch(resolved, range: true);
      return externalProbeVerdict(seg.status, seg.type);
    }
    return ExternalProbe.unknown;
  } catch (_) {
    // Strict (proxy) probe: a connection failure means the other
    // server cannot carry this episode right now (down, or not
    // updated yet) — prove it here and fall back honestly
    // instead of opening a dead URL in the other app.
    return strict ? ExternalProbe.gated : ExternalProbe.unknown;
  } finally {
    client.close(force: true);
  }
}

/// Result of trying to open the external player.
enum ExternalOpenResult { opened, notInstalled, failed }

/// Launches the handoff on the real device. Injectable in tests via
/// the player screen's seam; the default talks to url_launcher (iOS
/// schemes) and the anivio/external_player channel (Android intents,
/// MainActivity.kt).
class ExternalPlayerLauncher {
  const ExternalPlayerLauncher();

  static const _channel = MethodChannel('anivio/external_player');

  bool get isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  Future<ExternalOpenResult> open(
    ExternalPlayerChoice choice, {
    required ExternalHandoff handoff,
    required String title,
    int? positionMs,
  }) async {
    final stream = handoff.stream;
    if (stream == null) return ExternalOpenResult.failed;
    try {
      if (isIOS) return await _openIos(choice, handoff);
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _openAndroid(choice, handoff, title, positionMs);
      }
      return ExternalOpenResult.failed;
    } catch (_) {
      return ExternalOpenResult.failed;
    }
  }

  Future<ExternalOpenResult> _openIos(
    ExternalPlayerChoice choice,
    ExternalHandoff handoff,
  ) async {
    final stream = handoff.stream!;
    // Auto: Infuse first (strongest subtitle support), then VLC.
    final order = choice == ExternalPlayerChoice.auto
        ? const [ExternalPlayerChoice.infuse, ExternalPlayerChoice.vlc]
        : [choice];
    for (final player in order) {
      final url = iosExternalUrl(
        player,
        streamUrl: handoff.openUrl ?? stream.url,
        subtitleUrl: handoff.subtitleUrl,
      );
      if (await canLaunchUrl(url)) {
        final opened = await launchUrl(url);
        return opened ? ExternalOpenResult.opened : ExternalOpenResult.failed;
      }
    }
    return ExternalOpenResult.notInstalled;
  }

  Future<ExternalOpenResult> _openAndroid(
    ExternalPlayerChoice choice,
    ExternalHandoff handoff,
    String title,
    int? positionMs,
  ) async {
    final stream = handoff.stream!;
    Set<String> installed = const {};
    try {
      final raw = await _channel.invokeListMethod<String>('installed', {
        'packages': [...mxPlayerPackages, vlcAndroidPackage],
      });
      installed = {...?raw};
    } on PlatformException {
      // Package query failed: a chosen player still gets its intent
      // attempt below via the chooser path only for auto; a specific
      // choice reports not-installed honestly rather than guessing.
      installed = const {};
    }
    final intent = androidExternalIntent(
      choice,
      streamUrl: handoff.openUrl ?? stream.url,
      // Mime from the real container: a proxy URL has no file
      // extension to sniff (MKV must not be labelled MP4).
      mimeUrl: stream.url,
      isM3u8: stream.isM3u8,
      title: title,
      subtitleUrl: handoff.subtitleUrl,
      subtitleSrt: handoff.subtitleSrt,
      positionMs: positionMs,
      headers: handoff.headers,
      installedPackages: installed,
    );
    if (intent == null) return ExternalOpenResult.notInstalled;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'open',
        intent.toChannelArgs(),
      );
      return opened == true
          ? ExternalOpenResult.opened
          : ExternalOpenResult.failed;
    } on PlatformException catch (e) {
      return e.code == 'not_installed'
          ? ExternalOpenResult.notInstalled
          : ExternalOpenResult.failed;
    }
  }

  /// Opens the store page for [choice] (the not-installed prompt's
  /// install button).
  Future<void> openStore(ExternalPlayerChoice choice) async {
    final url = externalPlayerStoreUrl(choice, isIOS: isIOS);
    try {
      await launchUrl(url);
    } catch (_) {}
  }
}
