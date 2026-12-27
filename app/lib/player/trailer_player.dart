import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import '../data/app_state.dart';
import '../data/subtitle_addons/subtitle_addons.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';
import 'player_backend.dart';
import 'player_chrome_widgets.dart';
import 'stream_source.dart';

const _trailerUa =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
    'Mobile/15E148 Safari/604.1';

/// One way to resolve a trailer to a direct stream. Strategies are
/// tried in order; a strategy that fails or whose stream will not
/// open falls through to the next instead of ending the attempt.
typedef TrailerStrategy = Future<PlayableStream> Function();

/// Ordered resolution strategies for a trailer. YouTube: the iOS
/// InnerTube client, then the Android (sdkless) client, the same
/// pair at 360p, then public Invidious instances (their local
/// proxy serves the complete file — the InnerTube adaptive URLs
/// are SABR-probe URLs that stop answering bounded ranges roughly
/// a minute in, verified live 2026-12-23, so a long trailer that
/// starts on InnerTube and dies mid-way resumes on Invidious),
/// then public Piped instances as a last resort. Dailymotion: its
/// player metadata HLS. Every strategy is individually
/// time-bounded by the caller, so the whole chain fails honestly
/// in seconds, not after the old ~45s of racing clients retrying
/// five times each.
List<TrailerStrategy> trailerStrategies({
  required String id,
  required String? site,
  http.Client? client,
}) {
  if (site == 'dailymotion') {
    return [() => _resolveDailymotion(id, client: client)];
  }
  return [
    () => _resolveYoutube(id, _iosClient, client: client),
    () => _resolveYoutube(id, _androidClient, client: client),
    // Same clients at 360p (payload cached, so this is free): a
    // 720p adaptive pair that will not start on a slow link still
    // has a lighter pair to fall through to before Invidious.
    () => _resolveYoutube(id, _iosClient, client: client, maxHeight: 360),
    () => _resolveYoutube(id, _androidClient, client: client, maxHeight: 360),
    () => _resolveInvidious(id, client: client),
    () => _resolvePiped(id, client: client),
  ];
}

/// Resolves an official trailer to a direct media stream for
/// Anivio's own media_kit player. This deliberately never returns a
/// watch/embed page: opening YouTube or Dailymotion UI is exactly
/// what the trailer must not do.
Future<PlayableStream> resolveTrailerStream({
  required String id,
  required String? site,
}) async {
  Object? lastError;
  for (final strategy in trailerStrategies(id: id, site: site)) {
    try {
      return await strategy().timeout(const Duration(seconds: 12));
    } catch (e) {
      lastError = e;
    }
  }
  throw lastError ?? StateError('no playable trailer stream');
}

Future<T> _firstSuccess<T>(List<Future<T>> futures) {
  final completer = Completer<T>();
  var remaining = futures.length;
  Object? lastError;
  for (final f in futures) {
    f.then(
      (v) {
        if (!completer.isCompleted) completer.complete(v);
      },
      onError: (Object e) {
        lastError = e;
        if (--remaining == 0 && !completer.isCompleted) {
          completer.completeError(lastError ?? StateError('all failed'));
        }
      },
    );
  }
  return completer.future;
}

/// InnerTube client identities that still answer without a PO token
/// or signature deciphering. Verified live 2026-12-20 against real
/// trailers (Frieren, Jujutsu Kaisen, Solo Leveling, Chainsaw Man):
/// both return `playabilityStatus: OK` in ~1s — but with adaptive
/// (split video/audio) formats only: no muxed format and no HLS
/// manifest. The old code asked youtube_explode_dart for HLS/muxed
/// from ios/androidVr/safari/tv clients; androidVr/tv answer
/// LOGIN_REQUIRED (bot check), safari needs a JS signature solver
/// the app does not ship, and the library then HEAD-validated the
/// first googlevideo URL — which answers 403/hangs — retrying the
/// whole extraction five times per client. That chain is why every
/// trailer loaded for a very long time and then failed.
///
/// Root cause of "trailers never work" after that, verified live
/// 2026-12-23 (Frieren/AoT/Demon Slayer/One Punch Man/Death Note
/// trailer IDs, ffprobe = the same Lavf stack mpv uses): the
/// adaptive URLs are SABR-probe URLs. googlevideo answers a
/// bounded `Range: bytes=start-end` inside the file with 206 but
/// the open-ended `Range: bytes=0-` mpv/ffmpeg sends first — and
/// a missing Range, and an end past EOF — with 403. Every bounded
/// probe (including [validateTrailerStream]) passed while mpv's
/// own first request was refused, on every strategy. Bounded
/// ranges also stop being served roughly a minute into the file
/// (position-based allowance, fresh URLs included), so these
/// streams additionally need the mid-playback resume onto the
/// Invidious strategy for longer trailers. Playback therefore
/// goes through the loopback bounded-range proxy
/// ([PlayableStream.boundedRange]), never direct to googlevideo.
class _InnerTubeClient {
  const _InnerTubeClient(this.userAgent, this.context);
  final String userAgent;
  final Map<String, Object?> context;
}

const _iosClient = _InnerTubeClient(
  'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 '
  'like Mac OS X;)',
  {
    'clientName': 'IOS',
    'clientVersion': '20.10.4',
    'deviceMake': 'Apple',
    'deviceModel': 'iPhone16,2',
    'userAgent':
        'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS '
        '18_3_2 like Mac OS X;)',
    'hl': 'en',
    'platform': 'MOBILE',
    'osName': 'IOS',
    'osVersion': '18.1.0.22B83',
    'gl': 'US',
  },
);

const _androidClient = _InnerTubeClient(
  'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip',
  {
    'clientName': 'ANDROID',
    'clientVersion': '20.10.38',
    'userAgent':
        'com.google.android.youtube/20.10.38 (Linux; U; Android 11) '
        'gzip',
    'hl': 'en',
    'osName': 'Android',
    'osVersion': '11',
  },
);

/// Decoded InnerTube payloads, cached briefly so the 360p fallback
/// strategies reuse the 720p attempt's response instead of asking
/// YouTube again. Stream URLs inside stay valid for hours; the
/// cache entry itself is dropped after 15 minutes and on error.
final _youtubePayloadCache = <String, (DateTime, Future<Object?>)>{};

/// YouTube's bot check («Sign in to confirm you're not a bot»,
/// LOGIN_REQUIRED) rejects bare InnerTube player requests from many
/// networks — verified live 2026-12-22 on three videos: bare
/// requests were refused, the same request carrying the
/// visitorData token from the refusal's own responseContext
/// returned OK with plain adaptive URLs. That refusal is why
/// trailers never started even though earlier probes from a lucky
/// network passed. Cache the token and send it from the start;
/// on a fresh refusal, take the new token and retry once.
String? _visitorData;

bool _isBotBlocked(Object? payload) {
  if (payload is! Map) return false;
  final status = payload['playabilityStatus'];
  return status is Map && status['status'] == 'LOGIN_REQUIRED';
}

String? _visitorDataOf(Object? payload) {
  if (payload is! Map) return null;
  final context = payload['responseContext'];
  if (context is! Map) return null;
  final token = context['visitorData'];
  return token is String && token.isNotEmpty ? token : null;
}

Future<Object?> _youtubePayload(
  String id,
  _InnerTubeClient identity, {
  http.Client? client,
}) {
  Future<Object?> fetch() async {
    final post = client?.post ?? http.post;
    Future<Object?> attempt(String? visitorData) async {
      final context = <String, Object?>{
        ...identity.context,
        'visitorData': ?visitorData,
      };
      final response = await post(
        Uri.parse(
          'https://www.youtube.com/youtubei/v1/player?prettyPrint=false',
        ),
        headers: {
          'Content-Type': 'application/json',
          'User-Agent': identity.userAgent,
        },
        body: jsonEncode({
          'context': {'client': context},
          'videoId': id,
          'contentCheckOk': true,
          'racyCheckOk': true,
        }),
      ).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) {
        throw StateError('trailer player ${response.statusCode}');
      }
      return jsonDecode(response.body);
    }

    var payload = await attempt(_visitorData);
    if (_isBotBlocked(payload)) {
      final fresh = _visitorDataOf(payload);
      if (fresh != null && fresh != _visitorData) {
        _visitorData = fresh;
        payload = await attempt(fresh);
      }
    }
    _visitorData ??= _visitorDataOf(payload);
    return payload;
  }

  if (client != null) return fetch();
  final key = '$id/${identity.context['clientName']}';
  final hit = _youtubePayloadCache[key];
  if (hit != null &&
      DateTime.now().difference(hit.$1) < const Duration(minutes: 15)) {
    return hit.$2;
  }
  final future = fetch();
  _youtubePayloadCache[key] = (DateTime.now(), future);
  future.then<void>(
    (_) {},
    onError: (Object _) {
      if (_youtubePayloadCache[key]?.$2 == future) {
        _youtubePayloadCache.remove(key);
      }
    },
  );
  return future;
}

Future<PlayableStream> _resolveYoutube(
  String id,
  _InnerTubeClient identity, {
  http.Client? client,
  int maxHeight = 720,
}) async {
  final stream = youtubeTrailerStream(
    await _youtubePayload(id, identity, client: client),
    userAgent: identity.userAgent,
    maxHeight: maxHeight,
  );
  if (stream == null) throw StateError('no playable trailer stream');
  return stream;
}

/// Throws only when the CDN definitively refuses the stream
/// (403/404/410 on a ranged first-bytes request for the video or
/// its external audio). Anything inconclusive — timeout, DNS, a
/// CDN that dislikes range requests — lets mpv try anyway. This
/// turns the common dead-URL case (IP-bound googlevideo URL refused
/// from this network) into a fast fall-through to the next
/// strategy instead of a long mpv stall.
Future<void> validateTrailerStream(PlayableStream stream) async {
  if (stream.isM3u8) return;
  Future<void> probe(String url) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(url))
        ..headers.addAll(stream.headers)
        ..headers['Range'] = 'bytes=0-65535';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 5));
      final status = response.statusCode;
      // Drain nothing: cancelling after the headers is enough.
      await response.stream.listen((_) {}).cancel();
      if (status == 403 || status == 404 || status == 410) {
        throw StateError('trailer stream refused: $status');
      }
    } on StateError {
      rethrow;
    } catch (_) {
      // Inconclusive: mpv gets its chance.
    } finally {
      client.close();
    }
  }

  await Future.wait([
    probe(stream.url),
    if (stream.externalAudioUrl != null) probe(stream.externalAudioUrl!),
  ]);
}

/// Direct stream from an InnerTube `/player` payload, or null when
/// the video is not playable for this client (bot check, region,
/// age gate — the caller tries the next strategy and ultimately
/// fails honestly; no watch page is ever substituted).
///
/// Preference: HLS manifest when offered, else the adaptive pair
/// — best AVC MP4 video at most 720p plus the highest-bitrate MP4
/// audio as [PlayableStream.externalAudioUrl], which the backend
/// attaches as an external audio track — else a muxed format.
/// Adaptive beats muxed here: the only muxed format any client
/// still offers is ANDROID_VR's itag 18, which googlevideo
/// refuses even for bounded ranges (403, verified 2026-12-23).
/// AVC is preferred over AV1/VP9 for phone decoder compatibility.
/// Formats carrying only a `signatureCipher` (no plain `url`) are
/// skipped: deciphering them needs a JS solver the app does not
/// ship. File streams are marked [PlayableStream.boundedRange]
/// (see the root-cause note on [_InnerTubeClient]) and carry an
/// Arabic caption track when the payload offers one.
PlayableStream? youtubeTrailerStream(
  Object? payload, {
  String userAgent = _trailerUa,
  int maxHeight = 720,
}) {
  if (payload is! Map) return null;
  final status = payload['playabilityStatus'];
  if (status is Map && status['status'] != 'OK') return null;
  final streaming = payload['streamingData'];
  if (streaming is! Map) return null;
  final headers = {'User-Agent': userAgent};

  final subtitles = arabicCaptionTracks(payload, userAgent: userAgent);
  final hls = streaming['hlsManifestUrl'];
  if (hls is String && hls.isNotEmpty) {
    return PlayableStream(
      url: hls,
      audio: AudioKind.sub,
      quality: 'auto',
      isM3u8: true,
      headers: headers,
      subtitles: subtitles,
    );
  }

  List<Map> formatsOf(String key) => [
    for (final f in (streaming[key] as List? ?? const []))
      if (f is Map && f['url'] is String && (f['url'] as String).isNotEmpty) f,
  ];
  int heightOf(Map f) => (f['height'] as num?)?.toInt() ?? 0;
  int bitrateOf(Map f) => (f['bitrate'] as num?)?.toInt() ?? 0;
  String mimeOf(Map f) => (f['mimeType'] as String? ?? '').toLowerCase();
  String qualityOf(Map f) {
    final label = f['qualityLabel'];
    if (label is String && label.isNotEmpty) return label;
    final h = heightOf(f);
    return h > 0 ? '${h}p' : 'auto';
  }

  int? lengthOf(Map f) {
    final raw = f['contentLength'];
    final value = raw is num ? raw.toInt() : int.tryParse('$raw');
    return (value != null && value > 0) ? value : null;
  }

  // Adaptive pair first: split video + audio, played together by
  // mpv through the bounded-range proxy.
  final adaptive = formatsOf('adaptiveFormats');
  final videos =
      adaptive
          .where(
            (f) => mimeOf(f).startsWith('video/') && heightOf(f) <= maxHeight,
          )
          .toList()
        ..sort((a, b) {
          int score(Map f) =>
              (mimeOf(f).contains('avc1') ? 4 : 0) +
              (mimeOf(f).startsWith('video/mp4') ? 2 : 0);
          final byScore = score(b).compareTo(score(a));
          if (byScore != 0) return byScore;
          final byHeight = heightOf(b).compareTo(heightOf(a));
          return byHeight != 0
              ? byHeight
              : bitrateOf(b).compareTo(bitrateOf(a));
        });
  final audios = adaptive.where((f) => mimeOf(f).startsWith('audio/')).toList()
    ..sort((a, b) {
      final byMime = (mimeOf(b).startsWith('audio/mp4') ? 1 : 0).compareTo(
        mimeOf(a).startsWith('audio/mp4') ? 1 : 0,
      );
      return byMime != 0 ? byMime : bitrateOf(b).compareTo(bitrateOf(a));
    });
  if (videos.isNotEmpty && audios.isNotEmpty) {
    final video = videos.first;
    final audio = audios.first;
    return PlayableStream(
      url: video['url'] as String,
      audio: AudioKind.sub,
      quality: qualityOf(video),
      headers: headers,
      subtitles: subtitles,
      externalAudioUrl: audio['url'] as String,
      boundedRange: true,
      contentLength: lengthOf(video),
      externalAudioContentLength: lengthOf(audio),
    );
  }

  // Muxed (audio+video in one file) only when no adaptive pair
  // exists — see the preference note above.
  final muxed =
      formatsOf(
        'formats',
      ).where((f) => heightOf(f) <= maxHeight).toList()..sort((a, b) {
        final byMime = (mimeOf(b).startsWith('video/mp4') ? 1 : 0).compareTo(
          mimeOf(a).startsWith('video/mp4') ? 1 : 0,
        );
        if (byMime != 0) return byMime;
        final byHeight = heightOf(b).compareTo(heightOf(a));
        return byHeight != 0 ? byHeight : bitrateOf(b).compareTo(bitrateOf(a));
      });
  if (muxed.isEmpty) return null;
  final f = muxed.first;
  return PlayableStream(
    url: f['url'] as String,
    audio: AudioKind.sub,
    quality: qualityOf(f),
    headers: headers,
    subtitles: subtitles,
    boundedRange: true,
    contentLength: lengthOf(f),
  );
}

/// Arabic caption tracks from an InnerTube payload, manual before
/// auto-generated. Empty when the trailer has no Arabic captions
/// (the common case) — the trailer then plays without, per
/// Hamza's trailer-only exception, and addon subtitles stay
/// available through CC. The track loads YouTube's timedtext as
/// json3 and converts it to SRT for mpv.
List<SubtitleTrack> arabicCaptionTracks(
  Object? payload, {
  String userAgent = _trailerUa,
  http.Client? client,
}) {
  if (payload is! Map) return const [];
  final captions = payload['captions'];
  if (captions is! Map) return const [];
  final renderer = captions['playerCaptionsTracklistRenderer'];
  if (renderer is! Map) return const [];
  final tracks = renderer['captionTracks'];
  if (tracks is! List) return const [];
  List<Map> byLang(String prefix) =>
      <Map>[
        for (final t in tracks)
          if (t is Map &&
              (t['languageCode'] as String? ?? '').toLowerCase().startsWith(
                prefix,
              ) &&
              t['baseUrl'] is String &&
              (t['baseUrl'] as String).isNotEmpty)
            t,
      ]..sort(
        (a, b) => ((a['kind'] == 'asr') ? 1 : 0).compareTo(
          (b['kind'] == 'asr') ? 1 : 0,
        ),
      );
  // Arabic first; otherwise the trailer's own caption in ANY
  // language rides along ONLY as auto-translate input (its timing
  // is the trailer's own, unlike addon episode files). Most
  // Japanese PVs carry Japanese ASR captions only — no English,
  // no Arabic (Black Clover S2 teaser, verified 2026-12-27) — so
  // English-only input meant no subtitles at all there.
  final anyLang = <Map>[
    for (final t in tracks)
      if (t is Map &&
          t['baseUrl'] is String &&
          (t['baseUrl'] as String).isNotEmpty)
        t,
  ]..sort(
    (a, b) => ((a['kind'] == 'asr') ? 1 : 0).compareTo(
      (b['kind'] == 'asr') ? 1 : 0,
    ),
  );
  Map? source;
  for (final prefix in ['en', 'ja']) {
    final hit = byLang(prefix);
    if (hit.isNotEmpty) {
      source = hit.first;
      break;
    }
  }
  source ??= anyLang
      .where(
        (t) => !(t['languageCode'] as String? ?? '')
            .toLowerCase()
            .startsWith('ar'),
      )
      .firstOrNull;
  final picked = <(Map, String)>[
    for (final t in byLang('ar').take(1)) (t, 'ar'),
    if (source != null && byLang('ar').isEmpty)
      (
        source,
        (source['languageCode'] as String? ?? 'en')
            .toLowerCase()
            .split('-')
            .first,
      ),
  ];
  return [
    for (final (t, lang) in picked)
      SubtitleTrack(
        lang: lang,
        label: lang == 'ar' ? 'العربية' : 'English',
        loadSrt: () async {
          Future<String> fetch(String suffix) async {
            final uri = Uri.parse('${t['baseUrl']}&fmt=json3$suffix');
            final response =
                await (client?.get(uri, headers: {'User-Agent': userAgent}) ??
                        http.get(uri, headers: {'User-Agent': userAgent}))
                    .timeout(const Duration(seconds: 10));
            if (response.statusCode != 200) {
              throw StateError('caption ${response.statusCode}');
            }
            return timedtextJson3ToSrt(response.body);
          }

          if (lang != 'ar') {
            // YouTube auto-translates its own captions server-side
            // (tlang=ar, verified on the Black Clover S2 teaser:
            // Japanese ASR in, Arabic dialogue out, same timing).
            // Arabic result is used as-is; anything else falls
            // through to the raw cues for backend translation.
            try {
              final translated = await fetch('&tlang=ar');
              if (containsArabic(translated)) return translated;
            } catch (_) {}
          }
          return fetch('');
        },
      ),
  ];
}

/// YouTube timedtext json3 (`events[].segs[].utf8`) as SRT.
String timedtextJson3ToSrt(String body) {
  final decoded = jsonDecode(body);
  if (decoded is! Map) return '';
  final events = decoded['events'];
  if (events is! List) return '';
  String stamp(int ms) {
    final d = Duration(milliseconds: ms);
    final h = d.inHours.toString().padLeft(2, '0');
    final m = (d.inMinutes % 60).toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    final milli = (ms % 1000).toString().padLeft(3, '0');
    return '$h:$m:$s,$milli';
  }

  final out = StringBuffer();
  var index = 0;
  for (final event in events) {
    if (event is! Map) continue;
    final segs = event['segs'];
    if (segs is! List) continue;
    final text = [
      for (final seg in segs)
        if (seg is Map && seg['utf8'] is String) seg['utf8'] as String,
    ].join().trim();
    if (text.isEmpty) continue;
    final start = (event['tStartMs'] as num?)?.toInt() ?? 0;
    final duration = (event['dDurationMs'] as num?)?.toInt() ?? 2000;
    index++;
    out
      ..writeln(index)
      ..writeln('${stamp(start)} --> ${stamp(start + duration)}')
      ..writeln(text)
      ..writeln();
  }
  return out.toString();
}

/// WebVTT (Invidious caption format) as SRT: drop the header and
/// cue settings, comma decimal separator in timestamps.
String vttToSrt(String body) {
  final out = StringBuffer();
  var index = 0;
  var inCue = false;
  for (final rawLine in body.split('\n')) {
    final line = rawLine.trimRight();
    if (line.startsWith('WEBVTT') || line.startsWith('NOTE')) continue;
    final timing = RegExp(
      r'^(\d{2}:\d{2}:\d{2})\.(\d{3})\s+-->\s+(\d{2}:\d{2}:\d{2})\.(\d{3})',
    ).firstMatch(line);
    if (timing != null) {
      index++;
      inCue = true;
      out
        ..writeln(index)
        ..writeln(
          '${timing.group(1)},${timing.group(2)} --> '
          '${timing.group(3)},${timing.group(4)}',
        );
      continue;
    }
    if (line.isEmpty) {
      if (inCue) out.writeln();
      inCue = false;
      continue;
    }
    if (inCue) {
      out.writeln(line.replaceAll(RegExp(r'<[^>]+>'), ''));
    }
  }
  return out.toString();
}

/// Invidious strategy: public instances resolve the trailer
/// server-side and their `latest_version?local=true` endpoint
/// proxies the complete file (verified live 2026-12-23: the one
/// API instance api.invidious.io listed served all 7,460,128
/// bytes of the Frieren 720p trailer in bounded chunks, where
/// direct googlevideo stopped ~53% in). That completeness is
/// what the InnerTube strategies cannot offer, and the instance's
/// address also sidesteps a device network YouTube bot-checks or
/// region-blocks. Throughput is modest (~58 KB/s measured), so
/// 480p is preferred over 720p here. Playback still happens in
/// Anivio's player through the bounded-range proxy; no
/// Invidious/YouTube interface is ever shown.
Future<PlayableStream> _resolveInvidious(
  String id, {
  http.Client? client,
}) async {
  final bases = <String>{'https://yt.chocolatemoo53.com'};
  // Best-effort discovery of further API instances; the verified
  // instance above is always tried, discovery only adds options.
  try {
    final uri = Uri.parse('https://api.invidious.io/instances.json');
    final response =
        await (client?.get(uri, headers: const {'User-Agent': _trailerUa}) ??
                http.get(uri, headers: const {'User-Agent': _trailerUa}))
            .timeout(const Duration(seconds: 6));
    if (response.statusCode == 200) {
      final decoded = jsonDecode(response.body);
      if (decoded is List) {
        for (final entry in decoded) {
          if (entry is List && entry.length > 1 && entry[1] is Map) {
            final info = entry[1] as Map;
            final instanceUri = info['uri'];
            if (info['api'] == true &&
                info['type'] == 'https' &&
                instanceUri is String) {
              bases.add(instanceUri);
            }
          }
          if (bases.length >= 4) break;
        }
      }
    }
  } catch (_) {
    // Discovery is optional; the known instance still tries.
  }
  return _firstSuccess([
    for (final base in bases)
      () async {
        final uri = Uri.parse(
          '$base/api/v1/videos/$id'
          '?fields=adaptiveFormats,captions',
        );
        final response =
            await (client?.get(
                      uri,
                      headers: const {'User-Agent': _trailerUa},
                    ) ??
                    http.get(uri, headers: const {'User-Agent': _trailerUa}))
                .timeout(const Duration(seconds: 10));
        if (response.statusCode != 200) {
          throw StateError('invidious ${response.statusCode}');
        }
        final stream = invidiousTrailerStream(
          jsonDecode(response.body),
          base: base,
          id: id,
          client: client,
        );
        if (stream == null) throw StateError('no invidious stream');
        return stream;
      }(),
  ]).timeout(const Duration(seconds: 12));
}

/// Direct stream from an Invidious `/api/v1/videos/:id` payload:
/// the best AVC MP4 video at most 480p (720p only when nothing
/// lower exists — instance proxy throughput) paired with the
/// best MP4 audio, both through the instance's local proxy
/// (`latest_version?local=true`), never the IP-bound googlevideo
/// URLs the payload also carries. Arabic captions ride along
/// when the instance lists them.
PlayableStream? invidiousTrailerStream(
  Object? payload, {
  required String base,
  required String id,
  http.Client? client,
}) {
  if (payload is! Map) return null;
  final formats = payload['adaptiveFormats'];
  if (formats is! List) return null;
  String typeOf(Map f) => (f['type'] as String? ?? '').toLowerCase();
  int heightOf(Map f) {
    final quality = f['qualityLabel'] as String? ?? '';
    return int.tryParse(
          RegExp(r'(\d+)p').firstMatch(quality)?.group(1) ?? '',
        ) ??
        0;
  }

  int? lengthOf(Map f) {
    final raw = f['clen'];
    final value = raw is num ? raw.toInt() : int.tryParse('$raw');
    return (value != null && value > 0) ? value : null;
  }

  final videos =
      <Map>[
        for (final f in formats)
          if (f is Map &&
              typeOf(f).startsWith('video/mp4') &&
              typeOf(f).contains('avc1') &&
              f['itag'] != null &&
              heightOf(f) > 0 &&
              heightOf(f) <= 720)
            f,
      ]..sort((a, b) {
        // Prefer the highest tier at most 480p; 720p only as the
        // fallback when no lower AVC tier exists.
        int rank(Map f) => heightOf(f) <= 480 ? heightOf(f) : 480 - heightOf(f);
        return rank(b).compareTo(rank(a));
      });
  final audios =
      <Map>[
        for (final f in formats)
          if (f is Map &&
              typeOf(f).startsWith('audio/mp4') &&
              f['itag'] != null)
            f,
      ]..sort((a, b) {
        int bitrateOf(Map f) {
          final raw = f['bitrate'];
          return raw is num ? raw.toInt() : int.tryParse('$raw') ?? 0;
        }

        return bitrateOf(b).compareTo(bitrateOf(a));
      });
  if (videos.isEmpty || audios.isEmpty) return null;
  final video = videos.first;
  final audio = audios.first;
  String localUrl(Map f) =>
      '$base/latest_version?id=$id&itag=${f['itag']}&local=true';

  final subtitles = <SubtitleTrack>[];
  final captions = payload['captions'];
  if (captions is List) {
    for (final caption in captions) {
      if (caption is! Map) continue;
      final code = (caption['language_code'] as String? ?? '').toLowerCase();
      final url = caption['url'];
      final lang = code.isEmpty ? null : code.split('-').first;
      if (lang == null || url is! String || url.isEmpty) continue;
      if (subtitles.any((t) => t.lang == lang)) continue;
      final captionUri = Uri.parse(base).resolve(url);
      subtitles.add(
        SubtitleTrack(
          lang: lang,
          label: lang == 'ar' ? 'العربية' : 'English',
          loadSrt: () async {
            final response =
                await (client?.get(
                          captionUri,
                          headers: const {'User-Agent': _trailerUa},
                        ) ??
                        http.get(
                          captionUri,
                          headers: const {'User-Agent': _trailerUa},
                        ))
                    .timeout(const Duration(seconds: 10));
            if (response.statusCode != 200) {
              throw StateError('caption ${response.statusCode}');
            }
            return vttToSrt(response.body);
          },
        ),
      );
      if (subtitles.length >= 3) break;
    }
  }

  return PlayableStream(
    url: localUrl(video),
    audio: AudioKind.sub,
    quality: video['qualityLabel'] as String? ?? '${heightOf(video)}p',
    headers: const {'User-Agent': _trailerUa},
    subtitles: subtitles,
    externalAudioUrl: localUrl(audio),
    boundedRange: true,
    contentLength: lengthOf(video),
    externalAudioContentLength: lengthOf(audio),
  );
}

/// Last resort when YouTube refuses both direct clients from this
/// device's address: public Piped instances resolve the same direct
/// stream server-side. Playback still happens in Anivio's player;
/// no Piped/YouTube interface is ever shown. (Verified 2026-12-23:
/// every instance below was down or bot-blocked — hence last
/// resort, bounded; Invidious above is the working fallback.)
Future<PlayableStream> _resolvePiped(String id, {http.Client? client}) async {
  const bases = [
    'https://pipedapi.ducks.party',
    'https://api.piped.private.coffee',
    'https://pipedapi.kavin.rocks',
    'https://api.piped.privacy.com.de',
  ];
  return _firstSuccess([
    for (final base in bases)
      () async {
        final uri = Uri.parse('$base/streams/$id');
        final response =
            await (client?.get(
                      uri,
                      headers: const {'User-Agent': _trailerUa},
                    ) ??
                    http.get(uri, headers: const {'User-Agent': _trailerUa}))
                .timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) {
          throw StateError('piped ${response.statusCode}');
        }
        final stream = pipedTrailerStream(jsonDecode(response.body));
        if (stream == null) throw StateError('no piped stream');
        return stream;
      }(),
  ]).timeout(const Duration(seconds: 10));
}

/// Direct stream from a Piped `/streams/:id` payload: HLS when
/// present, else the best muxed (audio+video) stream at most 720p,
/// else a video-only stream paired with the best audio stream.
PlayableStream? pipedTrailerStream(Object? payload) {
  if (payload is! Map) return null;
  final hls = payload['hls'];
  if (hls is String && hls.isNotEmpty) {
    return PlayableStream(
      url: hls,
      audio: AudioKind.sub,
      quality: 'auto',
      isM3u8: true,
      headers: const {'User-Agent': _trailerUa},
    );
  }
  int heightOf(String quality) =>
      int.tryParse(RegExp(r'(\d+)p').firstMatch(quality)?.group(1) ?? '') ?? 0;
  final streams = payload['videoStreams'];
  if (streams is List) {
    final muxed = <(int, String, String)>[];
    final videoOnly = <(int, String, String)>[];
    for (final entry in streams) {
      if (entry is! Map) continue;
      final url = entry['url'];
      final quality = entry['quality'];
      if (url is! String || url.isEmpty || quality is! String) continue;
      final height = heightOf(quality);
      if (height > 720) continue;
      (entry['videoOnly'] == true ? videoOnly : muxed).add((
        height,
        quality,
        url,
      ));
    }
    muxed.sort((a, b) => b.$1.compareTo(a.$1));
    if (muxed.isNotEmpty && muxed.first.$1 > 0) {
      return PlayableStream(
        url: muxed.first.$3,
        audio: AudioKind.sub,
        quality: muxed.first.$2,
        headers: const {'User-Agent': _trailerUa},
        boundedRange: true,
      );
    }
    // No usable muxed stream: pair video-only with separate audio.
    String? audioUrl;
    var audioBitrate = -1;
    final audioStreams = payload['audioStreams'];
    if (audioStreams is List) {
      for (final entry in audioStreams) {
        if (entry is! Map) continue;
        final url = entry['url'];
        if (url is! String || url.isEmpty) continue;
        final bitrate = (entry['bitrate'] as num?)?.toInt() ?? 0;
        if (bitrate > audioBitrate) {
          audioBitrate = bitrate;
          audioUrl = url;
        }
      }
    }
    videoOnly.sort((a, b) => b.$1.compareTo(a.$1));
    if (videoOnly.isNotEmpty && audioUrl != null) {
      return PlayableStream(
        url: videoOnly.first.$3,
        audio: AudioKind.sub,
        quality: videoOnly.first.$2,
        headers: const {'User-Agent': _trailerUa},
        externalAudioUrl: audioUrl,
        boundedRange: true,
      );
    }
    if (muxed.isNotEmpty) {
      // Unlabelled muxed stream (e.g. an LBRY mirror): playable,
      // quality honestly unknown.
      return PlayableStream(
        url: muxed.first.$3,
        audio: AudioKind.sub,
        quality: 'auto',
        headers: const {'User-Agent': _trailerUa},
        boundedRange: true,
      );
    }
  }
  return null;
}

Future<PlayableStream> _resolveDailymotion(
  String id, {
  http.Client? client,
}) async {
  final embed = 'https://www.dailymotion.com/embed/video/$id';
  final uri = Uri.parse(
    'https://www.dailymotion.com/player/metadata/video/$id',
  );
  final headers = {'User-Agent': _trailerUa, 'Referer': embed};
  final response =
      await (client?.get(uri, headers: headers) ??
              http.get(uri, headers: headers))
          .timeout(const Duration(seconds: 10));
  if (response.statusCode != 200) {
    throw StateError('trailer metadata ${response.statusCode}');
  }
  final url = dailymotionHlsUrl(jsonDecode(response.body));
  if (url == null) throw StateError('no playable trailer stream');
  return PlayableStream(
    url: url,
    audio: AudioKind.sub,
    quality: 'auto',
    isM3u8: true,
    headers: headers,
  );
}

/// The `qualities.auto` HLS master from Dailymotion player metadata.
String? dailymotionHlsUrl(Object? metadata) {
  if (metadata is! Map) return null;
  final qualities = metadata['qualities'];
  if (qualities is! Map) return null;
  final auto = qualities['auto'];
  if (auto is! List) return null;
  for (final entry in auto) {
    if (entry is Map) {
      final url = entry['url'];
      if (url is String && url.contains('.m3u8')) return url;
    }
  }
  return null;
}

/// Full-screen trailer playback in Anivio's own player (media_kit +
/// the approved player chrome). No WebView, no external app, no
/// YouTube/Dailymotion interface.
///
/// Subtitles are an optional enhancement here, by Hamza's explicit
/// trailer-only exception («ولو مفيش ترجمة للتريلر اعرضه عادي»):
/// the CC button (same shape as the episode player's) searches the
/// user's subtitle addons for the work, Arabic files render over
/// the trailer, English files only via auto-translate when enabled,
/// and no subtitle ever blocks or stops the trailer itself.
class TrailerPlayerScreen extends StatefulWidget {
  const TrailerPlayerScreen({
    super.key,
    required this.title,
    required this.trailerId,
    required this.trailerSite,
    this.anilistId,
    this.subtitleEngine,
    this.subtitleIdsLoader,
    this.backend,
    this.resolver,
    this.strategies,
    this.validator,
  });

  final String title;
  final String trailerId;
  final String? trailerSite;

  /// AniList id of the work, for the addon subtitle search.
  final int? anilistId;

  /// The shared subtitle-addon engine (same one the episode player
  /// uses). Null in tests that do not exercise CC search.
  final SubtitleAddonEngine? subtitleEngine;

  /// External-id mapping for the addon search (backend
  /// `/subtitles/ids/{anilistId}`), injected by the details screen
  /// so this file stays free of app-state wiring.
  final Future<Map<String, dynamic>> Function(int anilistId)? subtitleIdsLoader;

  /// Test seams.
  final PlayerBackend? backend;
  final Future<PlayableStream> Function()? resolver;
  final List<TrailerStrategy>? strategies;
  final Future<void> Function(PlayableStream stream)? validator;

  @override
  State<TrailerPlayerScreen> createState() => _TrailerPlayerScreenState();
}

class _TrailerPlayerScreenState extends State<TrailerPlayerScreen> {
  late final PlayerBackend _backend = widget.backend ?? MediaKitBackend();
  bool _loading = true;
  bool _failed = false;
  bool _controls = true;
  bool _started = false;
  bool _closing = false;
  Timer? _hideTimer;
  Timer? _watchdog;

  /// Strategy cursor + generation. Every load/retry/error-advance
  /// bumps the generation; an attempt that finishes after its
  /// generation was superseded must not touch state or the backend
  /// again. (The old chain had no guard: the error listener, the
  /// watchdog and the catch block could each advance, skipping
  /// strategies and opening two streams on one backend at once.)
  int _cursor = 0;
  int _generation = 0;
  bool _attemptInFlight = false;
  int _watchdogRetries = 0;

  /// Position to resume at on the next strategy after a
  /// mid-playback failure (the InnerTube SABR allowance running
  /// out roughly a minute in is the expected case): the next
  /// strategy opens, plays, then seeks here instead of restarting
  /// the trailer from zero.
  Duration _resumeAt = Duration.zero;

  /// An Arabic caption track came with the stream itself
  /// (YouTube/Invidious) and is applied over the trailer; the CC
  /// sheet can turn it off. Addon entries remain separate.
  bool _ccAutoAr = false;

  // CC / addon subtitle state. The trailer plays regardless; this
  // only ever adds or removes a subtitle track over it.
  bool _ccSheetOpen = false;
  bool _ccSearching = false;
  bool _ccSearched = false;
  bool _ccNoAddons = false;
  bool _ccAutoTranslate = false;
  List<SubtitleEntry> _ccEntries = const [];
  SubtitleQuery? _ccQuery;
  String? _ccSelectedUrl;
  String? _ccLoadingUrl;
  String? _ccMessage;

  List<TrailerStrategy> get _strategies =>
      widget.strategies ??
      (widget.resolver != null
          ? [widget.resolver!]
          : trailerStrategies(id: widget.trailerId, site: widget.trailerSite));

  /// Stream validation runs for the real strategies (and when a
  /// test injects a validator); injected fake strategies skip it.
  Future<void> Function(PlayableStream)? get _validator =>
      widget.validator ??
      (widget.strategies == null && widget.resolver == null
          ? validateTrailerStream
          : null);

  @override
  void initState() {
    super.initState();
    // Physical rotation works in the trailer (portrait + both
    // landscapes); the expand button locks the target orientation.
    // Leaving restores portrait-only for the rest of the app.
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _backend.addListener(_rebuild);
    _load();
  }

  Object? _structural;

  void _rebuild() {
    if (!mounted) return;
    if (_backend.playing && _backend.ready ||
        _backend.position > Duration.zero) {
      _started = true;
      _watchdog?.cancel();
    }
    if (_backend.completed) _controls = true;
    if (_backend.error != null && !_failed) {
      if (_started) {
        // Real playback, then an error. With strategies left,
        // resume on the next one at the same position (InnerTube
        // streams stop answering ranges roughly a minute in;
        // Invidious serves the complete file). Only when the
        // chain is exhausted is this the honest failure state.
        if (!_backend.completed && _cursor < _strategies.length) {
          _resumeAt = _backend.position;
          _started = false;
          _advance();
          return;
        }
        _watchdog?.cancel();
        _hideTimer?.cancel();
        setState(() {
          _loading = false;
          _failed = true;
          _controls = true;
        });
        return;
      }
      if (_attemptInFlight) {
        // Error before playback ever started — including while
        // still loading, which the old code ignored until the
        // watchdog fired. Supersede the in-flight attempt and
        // fall through to the next strategy now.
        _advance();
        return;
      }
    }
    // Backend position ticks arrive ~5x/s; rebuilding the whole
    // trailer screen for each one burned frames for a time label
    // that changes once a second. Rebuild on structural change, or
    // on the displayed second while controls are up.
    final structural = (
      _backend.playing,
      _backend.ready,
      _backend.buffering,
      _backend.completed,
      _backend.error,
      _controls,
      _loading,
      _failed,
      _controls ? _backend.position.inSeconds : -1,
      _backend.duration.inSeconds,
    );
    if (structural == _structural) return;
    _structural = structural;
    setState(() {});
  }

  Future<void> _load() async {
    _cursor = 0;
    _started = false;
    _watchdogRetries = 0;
    _resumeAt = Duration.zero;
    _ccAutoAr = false;
    final gen = ++_generation;
    if (mounted) {
      setState(() {
        _loading = true;
        _failed = false;
        _controls = true;
      });
    }
    await _runStrategies(gen);
  }

  /// Abandon the current attempt (error/stall before playback) and
  /// continue the chain from the next strategy.
  void _advance() {
    final gen = ++_generation;
    _runStrategies(gen);
  }

  Future<void> _runStrategies(int gen) async {
    final strategies = _strategies;
    while (_cursor < strategies.length) {
      if (!mounted || gen != _generation) return;
      final strategy = strategies[_cursor++];
      _attemptInFlight = true;
      if (mounted) {
        setState(() {
          _loading = true;
          _failed = false;
        });
      }
      try {
        final stream = await strategy().timeout(const Duration(seconds: 10));
        if (!mounted || gen != _generation) return;
        await _validator?.call(stream);
        if (!mounted || gen != _generation) return;
        await _backend.open(stream).timeout(const Duration(seconds: 12));
        if (!mounted || gen != _generation) return;
        if (_backend.error != null) throw StateError('stream open failed');
        // The bug behind "loading forever" (fixed in v0.1.2, kept):
        // open() loads paused (play: false); press play explicitly.
        await _backend.play().timeout(const Duration(seconds: 5));
        if (!mounted || gen != _generation) return;
        if (_backend.error != null) throw StateError('stream play failed');
        if (_resumeAt > const Duration(seconds: 2)) {
          // Mid-playback fall-through: continue where the
          // previous strategy died, not from the beginning.
          final resumeAt = _resumeAt;
          _resumeAt = Duration.zero;
          try {
            await _backend.seekTo(resumeAt).timeout(const Duration(seconds: 5));
          } catch (_) {
            // A failed seek still leaves a playing trailer.
          }
          if (!mounted || gen != _generation) return;
        }
        // Arabic captions that came with the stream apply
        // automatically; failure never blocks the trailer.
        _streamAudioUrl = stream.externalAudioUrl;
        final arabic = stream.subtitles
            .where((t) => t.lang == 'ar')
            .firstOrNull;
        final english = stream.subtitles
            .where((t) => t.lang != 'ar')
            .firstOrNull;
        if (_ccSelectedUrl == null && arabic != null) {
          try {
            await _backend
                .setSubtitle(arabic)
                .timeout(const Duration(seconds: 10));
            if (mounted && gen == _generation) _ccAutoAr = true;
          } catch (_) {}
          if (!mounted || gen != _generation) return;
        } else if (_ccSelectedUrl == null && english == null) {
          // No captions in any language: speech-to-text the
          // trailer's own audio into timed Arabic (cached server
          // side per trailer).
          unawaited(_applySttCaptions(gen));
        } else if (_ccSelectedUrl == null &&
            english != null &&
            widget.subtitleEngine != null) {
          // No Arabic captions: the trailer's own English captions
          // auto-translated (when the user enabled it) — timing is
          // the trailer's, so dialogue actually appears. English
          // text itself is never shown.
          _ccCaptionSource = english;
          unawaited(_applyTranslatedCaptions(english, gen));
        }
        _attemptInFlight = false;
        setState(() => _loading = false);
        _armHide();
        _armWatchdog();
        return;
      } catch (_) {
        _attemptInFlight = false;
        if (!mounted || gen != _generation) return;
        // Fast honest chain: next strategy now, failure UI only
        // when every strategy is exhausted.
        continue;
      }
    }
    if (!mounted || gen != _generation) return;
    _attemptInFlight = false;
    _watchdog?.cancel();
    _hideTimer?.cancel();
    setState(() {
      _loading = false;
      _failed = true;
      _controls = true;
    });
    // Stop any half-open stream so its buffering state cannot
    // paint over the failure UI.
    unawaited(_backend.pause().catchError((Object _) {}));
  }

  /// A stream that neither plays nor errors within 15s is a stall:
  /// one extra play() nudge if it loaded but never started, then
  /// the next strategy (or the failure UI) instead of spinning.
  /// 15s, not 10: first bounded chunks from googlevideo took
  /// 1–9s each in live probes, and advancing early discards the
  /// buffering that was about to start playback.
  void _armWatchdog() {
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 15), () {
      if (!mounted || _started || _failed || _backend.completed) return;
      if ((_backend.playing && _backend.ready) ||
          _backend.position > Duration.zero) {
        _started = true;
        return;
      }
      if (_backend.ready && _watchdogRetries == 0) {
        _watchdogRetries++;
        unawaited(_backend.play().catchError((Object _) {}));
        _watchdog = Timer(const Duration(seconds: 5), () {
          if (!mounted || _started || _failed || _backend.completed) {
            return;
          }
          if ((_backend.playing && _backend.ready) ||
              _backend.position > Duration.zero) {
            _started = true;
            return;
          }
          _advance();
        });
        return;
      }
      _advance();
    });
  }

  void _armHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _backend.playing && !_ccSheetOpen && !_failed) {
        setState(() => _controls = false);
      }
    });
  }

  void _toggleControls() {
    if (_ccSheetOpen || _failed) return;
    setState(() => _controls = !_controls);
    if (_controls) _armHide();
  }

  Future<void> _toggleLandscape() async {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    await SystemChrome.setPreferredOrientations(
      landscape
          ? const [DeviceOrientation.portraitUp]
          : const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ],
    );
    if (mounted) {
      setState(() => _controls = true);
      _armHide();
    }
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    // Restore the app's portrait lock and system UI before popping,
    // so the details screen never flashes landscape/immersive.
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    if (mounted) Navigator.of(context).pop();
  }

  String _fmt(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _applySttCaptions(int gen) async {
    try {
      if (widget.trailerSite == 'dailymotion') return;
      final srt = await backendClient
          .transcribeArabicSrt(
            youtubeId: widget.trailerId,
            audioUrl: _streamAudioUrl,
            anilistId: widget.anilistId,
          )
          .timeout(const Duration(seconds: 190));
      if (srt == null || !mounted || gen != _generation) return;
      if (_ccSelectedUrl != null || _ccAutoAr) return;
      await _backend
          .setSubtitle(
            SubtitleTrack(lang: 'ar', label: 'العربية', loadSrt: () async => srt),
          )
          .timeout(const Duration(seconds: 10));
      if (mounted && gen == _generation) {
        setState(() {
          _ccAutoAr = true;
          _ccAutoTranslated = true;
        });
      }
    } catch (_) {
      // Honest silence: trailer plays without subtitles.
    }
  }

  Future<void> _applyTranslatedCaptions(SubtitleTrack english, int gen) async {
    try {
      final engine = widget.subtitleEngine;
      if (engine == null) return;
      // Trailers: auto-translate is always on, regardless of the
      // addon setting — Arabic is the only language ever shown,
      // and a trailer without it is exactly Hamza's complaint.
      final srt = await english.loadSrt().timeout(const Duration(seconds: 15));
      final arabicSrt = await engine
          .translateSrtToArabic(
            srt,
            anilistId: widget.anilistId,
            sourceLang: english.lang,
          )
          .timeout(const Duration(seconds: 45));
      if (arabicSrt == null) {
        await _applySttCaptions(gen);
        return;
      }
      if (!mounted || gen != _generation) return;
      if (_ccSelectedUrl != null || _ccAutoAr) return;
      await _backend
          .setSubtitle(
            SubtitleTrack(
              lang: 'ar',
              label: 'العربية',
              loadSrt: () async => arabicSrt,
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (mounted && gen == _generation) {
        setState(() {
          _ccAutoAr = true;
          _ccAutoTranslated = true;
        });
      }
    } catch (_) {
      await _applySttCaptions(gen);
    }
  }

  bool _ccAutoTranslated = false;
  SubtitleTrack? _ccCaptionSource;
  String? _streamAudioUrl;

  // ---------------------------------------------------------- CC sheet

  /// One CC row per language (first candidate); the rest are
  /// silent fallbacks tried on select. Five identical rows was
  /// Hamza's sheet.
  List<SubtitleEntry> get _ccDisplayEntries {
    final seen = <String>{};
    return [
      for (final e in _ccEntries)
        if (seen.add(e.lang)) e,
    ];
  }

  Future<void> _openCcSheet() async {
    setState(() {
      _ccSheetOpen = true;
      _controls = true;
      _ccMessage = null;
    });
    _hideTimer?.cancel();
    if (!_ccAutoAr && _ccSelectedUrl == null && _ccCaptionSource != null) {
      unawaited(_applyTranslatedCaptions(_ccCaptionSource!, _generation));
    }
    if (!_ccSearched && !_ccSearching) await _searchAddonSubtitles();
  }

  /// Searches the user's enabled subtitle addons for the work (not
  /// an episode — see [SubtitleQuery.trailer]). Arabic entries are
  /// listed; English entries only when auto-translate is enabled,
  /// and only ever as auto-translate input. Any failure leaves the
  /// trailer playing untouched with the honest no-subtitle state.
  Future<void> _searchAddonSubtitles() async {
    setState(() => _ccSearching = true);
    try {
      final engine = widget.subtitleEngine;
      if (engine == null) {
        _ccNoAddons = true;
        return;
      }
      final installed = await engine.installed();
      if (!installed.any((a) => a.enabled)) {
        _ccNoAddons = true;
        return;
      }
      String? imdbId;
      int? kitsuId;
      int? malId;
      // Only a positive AniList id may key the mapping/addons.
      final anilistId = (widget.anilistId != null && widget.anilistId! > 0)
          ? widget.anilistId
          : null;
      final loader = widget.subtitleIdsLoader;
      if (anilistId != null && loader != null) {
        try {
          final ids = await loader(anilistId)
              .timeout(const Duration(seconds: 15));
          imdbId = ids['imdb_id'] as String?;
          kitsuId = (ids['kitsu_id'] as num?)?.toInt();
          malId = (ids['mal_id'] as num?)?.toInt();
        } catch (_) {
          // Mapping unavailable: addons accepting an AniList id can
          // still answer; the rest are skipped honestly.
        }
      }
      _ccAutoTranslate = await engine.store.autoTranslateEnabled();
      final queries = [
        SubtitleQuery.trailer(
          imdbId: imdbId,
          kitsuId: kitsuId,
          malId: malId,
          anilistId: anilistId,
        ),
        SubtitleQuery.trailer(
          type: 'series',
          imdbId: imdbId,
          kitsuId: kitsuId,
          malId: malId,
          anilistId: anilistId,
        ),
      ];
      final entries = <SubtitleEntry>[];
      final seen = <String>{};
      for (final query in queries) {
        if (query.candidateIds.isEmpty) continue;
        final result = await engine
            .findSubtitles(query)
            .timeout(
              const Duration(seconds: 25),
              onTimeout: () => const SubtitleSearchResult(
                arabic: [],
                englishFallback: [],
                addonsAsked: 0,
              ),
            );
        _ccQuery ??= query;
        for (final entry in [
          ...result.arabic,
          if (_ccAutoTranslate) ...result.englishFallback,
        ]) {
          if (seen.add(entry.url)) entries.add(entry);
        }
        if (entries.isNotEmpty) break;
      }
      _ccEntries = entries;
    } catch (_) {
      _ccEntries = const [];
    } finally {
      if (mounted) {
        setState(() {
          _ccSearching = false;
          // Only a found list (or no addons at all) counts as
          // searched: an empty/failed search retries on reopen
          // instead of being cached as "no subtitles" forever.
          _ccSearched = _ccEntries.isNotEmpty || _ccNoAddons;
        });
      }
    }
  }

  /// Whether [srt] can be this trailer's subtitles: dialogue cues
  /// inside the trailer's own span and no long tail beyond it.
  /// Addon work-level results are usually EPISODE files (23min of
  /// cues): attaching one showed a frozen title card then nothing
  /// (Hamza's Apothecary trailer). Those are rejected honestly.
  bool _fitsTrailer(String srt) {
    final cues = parseSubtitleFile(srt);
    if (cues.isEmpty) return false;
    final duration = _backend.duration;
    final limit = duration > Duration.zero
        ? duration + const Duration(seconds: 45)
        : const Duration(minutes: 6);
    if (cues.last.end > limit) return false;
    final inside = cues.where((c) => c.start < limit).length;
    return inside >= 1;
  }

  Future<void> _selectCcEntry(SubtitleEntry entry) async {
    final engine = widget.subtitleEngine;
    final query = _ccQuery;
    if (engine == null || query == null) return;
    setState(() {
      _ccLoadingUrl = entry.url;
      _ccMessage = null;
    });
    // The sheet shows one row per language; behind it, every
    // same-language candidate is tried until one actually fits
    // the trailer. Unfit/failed candidates leave the list.
    final candidates = [
      entry,
      for (final e in _ccEntries)
        if (e.url != entry.url && e.lang == entry.lang) e,
    ];
    var sawUnfit = false;
    for (final candidate in candidates) {
      final track = engine.trackForEntry(
        candidate,
        query,
        autoTranslate: _ccAutoTranslate,
      );
      if (track == null) continue;
      try {
        final srt = await track.loadSrt().timeout(const Duration(seconds: 30));
        if (!_fitsTrailer(srt)) {
          sawUnfit = true;
          _ccEntries = [
            for (final e in _ccEntries)
              if (e.url != candidate.url) e,
          ];
          continue;
        }
        await _backend
            .setSubtitle(
              SubtitleTrack(
                lang: 'ar',
                label: 'العربية',
                loadSrt: () async => srt,
              ),
            )
            .timeout(const Duration(seconds: 10));
        if (!mounted) return;
        setState(() {
          _ccSelectedUrl = candidate.url;
          _ccLoadingUrl = null;
          _ccSheetOpen = false;
        });
        _armHide();
        return;
      } catch (_) {
        _ccEntries = [
          for (final e in _ccEntries)
            if (e.url != candidate.url) e,
        ];
        continue;
      }
    }
    if (!mounted) return;
    setState(() {
      _ccLoadingUrl = null;
      _ccMessage = sawUnfit
          ? 'الترجمات اللي لقيناها للحلقات، ما تناسبش توقيت التريلر. '
                'التريلر يكمل عادي بدونها.'
          : 'تعذّر تحميل هذه الترجمة. التريلر يكمل عادي.';
    });
  }

  Future<void> _clearCc() async {
    try {
      await _backend.setSubtitle(null);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _ccSelectedUrl = null;
      _ccAutoAr = false;
      _ccSheetOpen = false;
    });
    _armHide();
  }

  /// The episode player's CC badge, same shape exactly: bordered
  /// rounded rect, 1.8 border, white when subtitles are on, grey
  /// when off.
  Widget _ccButton() {
    final on = _ccSelectedUrl != null || _ccAutoAr;
    return GestureDetector(
      key: const ValueKey('trailerSubtitleToggle'),
      onTap: _openCcSheet,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        height: 42,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: on ? const Color(0xFFFFFFFF) : const Color(0xFF9B97A1),
                  width: 1.8,
                ),
              ),
              child: Text(
                'CC',
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  height: 1.25,
                  color: on ? const Color(0xFFFFFFFF) : const Color(0xFF9B97A1),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _ccSheet() {
    Widget row({
      required String label,
      String? sub,
      bool selected = false,
      bool loading = false,
      VoidCallback? onTap,
    }) {
      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 54),
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? const Color(0x24E11D48) : null,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              AnivioIcon('captions', size: 20, color: AnivioColour.accent2),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: AnivioColour.ink,
                      ),
                    ),
                    if (sub != null)
                      Text(
                        sub,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 12.5,
                          color: AnivioColour.muted,
                        ),
                      ),
                  ],
                ),
              ),
              if (loading)
                const SakuraLoading.inline(size: 18)
              else if (selected)
                AnivioIcon('check', size: 18, color: AnivioColour.accent2),
            ],
          ),
        ),
      );
    }

    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final inset = landscape
        ? ((MediaQuery.of(context).size.width - 580) / 2).clamp(0.0, 400.0)
        : 0.0;
    final safeBottom = MediaQuery.of(context).padding.bottom;
    return Positioned(
      left: inset,
      right: inset,
      bottom: landscape ? 10 : 0,
      child: AnivioSheetGlass(
        borderRadius: landscape
            ? BorderRadius.circular(28)
            : const BorderRadius.vertical(top: Radius.circular(28)),
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.78,
          ),
          decoration: BoxDecoration(
            color: anivioSheetFill(Color(0xF018181E)),
            borderRadius: landscape
                ? BorderRadius.circular(28)
                : const BorderRadius.vertical(top: Radius.circular(28)),
            border: Border.all(color: const Color(0x1AFFFFFF)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(0, 12, 0, 14),
                child: SizedBox(
                  width: 44,
                  height: 5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color(0xFF3C3C45),
                      borderRadius: BorderRadius.all(Radius.circular(99)),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'ترجمة التريلر',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: AnivioColour.ink,
                        ),
                      ),
                    ),
                    GestureDetector(
                      onTap: () {
                        setState(() => _ccSheetOpen = false);
                        _armHide();
                      },
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: const Color(0xFF23232B),
                          shape: BoxShape.circle,
                          border: Border.all(color: const Color(0x1FFFFFFF)),
                        ),
                        child: Center(
                          child: AnivioIcon(
                            'x',
                            size: 16,
                            color: AnivioColour.muted,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 30 + safeBottom),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_ccAutoAr) ...[
                        row(
                          label: 'العربية',
                          sub: _ccAutoTranslated
                              ? 'ترجمة التريلر نفسه، مترجمة تلقائياً'
                              : 'ترجمة التريلر نفسه',
                          selected: true,
                        ),
                        row(
                          label: 'بدون ترجمة',
                          sub: 'التريلر يكمل عادي',
                          onTap: _clearCc,
                        ),
                      ],
                      if (_ccSearching)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 18),
                          child: Text(
                            'جارٍ البحث في إضافات الترجمة…',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s14,
                              color: AnivioColour.muted,
                            ),
                          ),
                        )
                      else if (_ccEntries.isEmpty && !_ccAutoAr) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Text(
                            'لا ترجمة متاحة للتريلر',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s14,
                              fontWeight: FontWeight.w800,
                              color: AnivioColour.ink,
                            ),
                          ),
                        ),
                        Text(
                          _ccNoAddons
                              ? 'ثبّت إضافة ترجمة من الإعدادات ← المشغّل ← '
                                    'إضافات الترجمة، وستظهر هنا إن توفرت. '
                                    'التريلر يشتغل عادي بدونها.'
                              : 'إضافات الترجمة ما لقت ملفاً لهذا العمل. '
                                    'التريلر يشتغل عادي بدونها.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 12.5,
                            height: 1.7,
                            color: AnivioColour.muted,
                          ),
                        ),
                        if (!_ccNoAddons)
                          row(
                            label: 'حاول البحث مجددًا',
                            sub: 'إعادة سؤال إضافات الترجمة',
                            onTap: _ccSearching
                                ? null
                                : () => _searchAddonSubtitles(),
                          ),
                      ] else ...[
                        if (_ccSelectedUrl != null)
                          row(
                            label: 'بدون ترجمة',
                            sub: 'التريلر يكمل عادي',
                            onTap: _clearCc,
                          ),
                        for (final entry in _ccDisplayEntries)
                          row(
                            label: entry.isArabic
                                ? 'العربية'
                                : 'الإنجليزية — تُترجم تلقائياً للعربية',
                            sub: 'ترجمة بواسطة الإضافات',
                            selected: _ccSelectedUrl == entry.url,
                            loading: _ccLoadingUrl == entry.url,
                            onTap: _ccLoadingUrl == null
                                ? () => _selectCcEntry(entry)
                                : null,
                          ),
                      ],
                      if (_ccMessage != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(
                            _ccMessage!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 12.5,
                              color: AnivioColour.muted,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _watchdog?.cancel();
    _backend.removeListener(_rebuild);
    _backend.dispose();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    // Same convention as the episode player: immersive in
    // landscape, edge-to-edge in portrait. The video itself is
    // full-bleed; only the controls sit inside the safe area, so
    // the notch/home indicator never letterbox the picture or
    // cover a button.
    SystemChrome.setEnabledSystemUIMode(
      landscape ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    return PopScope(
      canPop: _closing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: ColoredBox(
        color: const Color(0xFF050505),
        child: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _toggleControls,
              child: _backend.videoSurface(),
            ),
            // Loading and failure are mutually exclusive: a failed
            // stream often stays "buffering, not ready" in the
            // backend, and the sakura must never paint over the
            // error text (Hamza's screenshot, 2026-12-21).
            if (!_failed &&
                (_loading || (_backend.buffering && !_backend.ready)))
              const Center(child: SakuraLoading(label: 'جارٍ تجهيز التريلر…')),
            if (_failed && !_loading)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'تعذّر تشغيل التريلر داخل التطبيق. تحقق من الاتصال وحاول مرة أخرى.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s14,
                          height: 1.8,
                          color: AnivioColour.ink,
                        ),
                      ),
                      const SizedBox(height: 16),
                      GestureDetector(
                        onTap: _load,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 22,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: AnivioColour.accent,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'إعادة المحاولة',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: AnivioType.s14,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (_controls)
              SafeArea(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PositionedDirectional(
                      top: 12,
                      start: 14,
                      end: 14,
                      child: Row(
                        children: [
                          chromeCircle(
                            onTap: _close,
                            child: Transform.flip(
                              flipX: rtl,
                              child: chromeIcon(
                                'assets/hero/chevron-left-o.svg',
                                size: 18,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(
                                    color: kPlayerInk,
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  'التريلر الرسمي',
                                  style: TextStyle(
                                    fontFamily: AnivioType.arabicFace,
                                    color: kPlayerDim,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          chromeCircle(
                            onTap: _toggleLandscape,
                            child: chromeIcon(
                              'assets/hero/arrows-pointing-out-o.svg',
                              size: 17,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!_loading && !_failed)
                      Center(
                        child: PlayerPrimaryRow(
                          playing: _backend.playing,
                          onPlayPause: () async {
                            if (_backend.completed) {
                              await _backend.seekTo(Duration.zero);
                              await _backend.play();
                            } else if (_backend.playing) {
                              await _backend.pause();
                            } else {
                              await _backend.play();
                            }
                            _armHide();
                          },
                          onSeekBack: () => _backend.seekTo(
                            _backend.position - const Duration(seconds: 10),
                          ),
                          onSeekForward: () => _backend.seekTo(
                            _backend.position + const Duration(seconds: 10),
                          ),
                        ),
                      ),
                    if (!_loading && !_failed)
                      PositionedDirectional(
                        start: 14,
                        end: 14,
                        bottom: 12,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlayerScrubBar(
                              position: _backend.position,
                              duration: _backend.duration,
                              buffered: _backend.buffered,
                              onSeek: _backend.seekTo,
                            ),
                            Row(
                              children: [
                                Directionality(
                                  textDirection: TextDirection.ltr,
                                  child: Text(
                                    '${_fmt(_backend.position)} / ${_fmt(_backend.duration)}',
                                    style: const TextStyle(
                                      color: kPlayerDim,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const Spacer(),
                                _ccButton(),
                              ],
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            if (_ccSheetOpen) ...[
              Positioned.fill(
                child: GestureDetector(
                  onTap: () {
                    setState(() => _ccSheetOpen = false);
                    _armHide();
                  },
                  child: const ColoredBox(color: Color(0x8C000000)),
                ),
              ),
              AnivioSheetChromeGate(
                onDismiss: () {
                  setState(() => _ccSheetOpen = false);
                  _armHide();
                },
                child: _ccSheet(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
