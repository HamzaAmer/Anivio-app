import '../data/typed_models.dart';

enum AudioKind { sub, dub }

class SubtitleTrack {
  const SubtitleTrack({
    required this.lang,
    required this.label,
    required this.loadSrt,
    this.url,
  });
  final String lang, label;
  final Future<String> Function() loadSrt;

  /// Fetchable subtitle file URL when the track came from the
  /// backend answer. The internal player loads content via [loadSrt]
  /// (headers/timeouts stay ours); an external player can only
  /// receive a URL it fetches itself, so the handoff needs this.
  /// Null for addon / speech-to-text / local tracks, whose Arabic
  /// exists only as in-app content.
  final String? url;
}

class PlayableStream {
  const PlayableStream({
    required this.url,
    required this.audio,
    this.subtitles = const [],
    this.credit = '',
    this.headers = const {},
    this.quality = '',
    this.isM3u8 = false,
    this.hardsub = false,
    this.rawVideo = false,
    this.provider = '',
    this.masterUrl,
    this.externalAudioUrl,
    this.ipBound = false,
    this.boundedRange = false,
    this.contentLength,
    this.externalAudioContentLength,
    this.proxyUrl,
  });
  final String url; // HLS (.m3u8) or MP4
  final AudioKind audio;
  final List<SubtitleTrack> subtitles;
  final String credit;

  /// Request headers the stream URL needs (e.g. Referer/Origin the CDN demands).
  final Map<String, String> headers;

  /// Quality tier exactly as the source serves it ('720p', '480p', ...).
  /// '' or 'default' means the source does not label a resolution: the
  /// tier is unknown, never invented. One entry per tier actually served.
  final String quality;

  /// True for an HLS (.m3u8) playlist.
  final bool isM3u8;

  /// The Arabic subtitles are burned into the video itself. Hardsub streams
  /// skip any soft-subtitle lookup: [subtitles] stays empty for them.
  final bool hardsub;

  /// No burned subtitles in the video (explicit backend evidence):
  /// eligible for addon Arabic / auto-translated Arabic subtitles.
  /// Unknown streams are never raw.
  final bool rawVideo;

  /// Backend provider id that served this stream ('' when unknown), e.g.
  /// 'arabic_backend' or 'animesdk_gogo'. Internal only: the player picks
  /// the serving stream silently and never shows the provider in the UI.
  final String provider;

  /// Master playlist when [url] is a video-only variant whose audio
  /// is a separate rendition; opening [url] alone would be silent.
  final String? masterUrl;

  /// Separate audio file for a video-only [url] (adaptive trailer
  /// streams: YouTube's iOS/Android clients no longer offer a muxed
  /// or HLS variant, only split video/audio). The backend attaches
  /// it as an external audio track; null for ordinary streams whose
  /// audio is already inside [url].
  final String? externalAudioUrl;

  /// The backend resolved this URL from its own address and the CDN
  /// token is bound to that address (`ip_bound` in the episode
  /// answer): from the phone it will usually refuse. Such a variant
  /// is a last resort only — every playable (non-IP-bound) variant
  /// sorts and defaults ahead of it, whatever its tier, and it is
  /// tried only after those fail. Internal only, never shown.
  final bool ipBound;

  /// The file CDN refuses the open-ended `Range: bytes=0-` request
  /// mpv/ffmpeg sends first (verified live 2026-12-23 on
  /// googlevideo trailer URLs: open-ended or missing Range = 403,
  /// bounded `bytes=start-end` inside the file = 206). Such streams
  /// must open through the loopback ranged proxy, which rewrites
  /// every request into bounded chunks; opening [url] directly in
  /// mpv can never start. Trailer streams only.
  final bool boundedRange;

  /// Exact byte length of [url] / [externalAudioUrl] when the
  /// resolver knows it (InnerTube `contentLength`, Invidious
  /// `clen`). The ranged proxy clamps chunk ends to it — an end
  /// past EOF is also a 403 on googlevideo.
  final int? contentLength;
  final int? externalAudioContentLength;

  /// Signed proxy URL on the other backend copy (Altare) for a
  /// gated source: the peer fetches [url] with its source
  /// [headers] and streams it through, so an external player
  /// that cannot send headers (Infuse/VLC schemes) can open it
  /// instead of 403ing on the bare URL (Hamza 2027-01-01:
  /// «خليها تمر من الخادم الاخر»). Null for ungated sources —
  /// direct is cheaper — and when the backend could not mint
  /// one. Internal playback never uses it.
  final String? proxyUrl;

  /// True for a single adaptive HLS playlist: one URL, no fixed resolution.
  /// Such a stream is labelled "auto (adaptive)" and never split into
  /// fake per-resolution tiers.
  bool get isAdaptive =>
      isM3u8 && (quality.isEmpty || quality == 'default' || quality == 'auto');

  /// Container of the file behind [url] (query string ignored). Used to
  /// pick a playable default: MP4 plays everywhere, while MKV does not
  /// play on iOS AVFoundation-based playback — so an MKV must never be
  /// the automatic first choice when an MP4 or HLS variant exists.
  /// The MKV variant is still listed for manual quality selection.
  String get _extension {
    final path = Uri.tryParse(url)?.path ?? url;
    final dot = path.lastIndexOf('.');
    if (dot < 0) return '';
    return path.substring(dot).toLowerCase();
  }

  /// True when the stream is an MKV file.
  bool get isMkv => _extension == '.mkv';

  /// True when the stream is an MP4 file.
  bool get isMp4 => _extension == '.mp4';

  /// Arabic subtitles are on this variant: burned in, or a soft Arabic
  /// track. The app is Arabic-only, so a variant without Arabic is never
  /// offered, even as a fallback.
  bool get isArabic => hardsub || subtitles.any((t) => t.lang == 'ar');

  /// Raw video that may play only with Arabic addon subtitles attached.
  bool get isAddonEligible => rawVideo && !hardsub;

  /// Selection key: 'auto' for an adaptive or unlabelled stream, otherwise
  /// the real tier the source serves ('1080p', '720p', '480p').
  String get qualityKey =>
      (quality.isEmpty || quality == 'default') ? 'auto' : quality;
}

/// INTERFACE BOUNDARY for video. The player screen only talks to this.
/// The own backend (animemanga-backend) implements it in
/// backend_stream_source.dart. Real streams only — no demo source.
/// No Arabic-subtitled source exists for this title/episode. Distinct
/// from a transport failure: the honest answer is "not available with
/// Arabic subtitles", never an English fallback and never a retry loop.
class NoArabicSourceException implements Exception {
  const NoArabicSourceException([this.message = 'no arabic-subtitled source']);
  final String message;
  @override
  String toString() => message;
}

abstract class StreamSource {
  Future<List<Episode>> episodes(String animeId);
  Future<List<PlayableStream>> streams(Episode episode);
}
