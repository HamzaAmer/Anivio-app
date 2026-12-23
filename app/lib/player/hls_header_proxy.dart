import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Loopback HLS proxy for header-gated playlists.
///
/// Some raw-video CDNs require the same Referer/User-Agent on the
/// playlist *and every segment*, including segments served from a
/// different host. media_kit/mpv reliably sends [Media.httpHeaders]
/// for the first playlist request, but on iOS those headers do not
/// consistently reach cross-host HLS segment requests; the playlist
/// then loads (duration appears) while every segment returns 403 and
/// playback dies as a generic connection error.
///
/// This proxy keeps the traffic on the device: it fetches playlists
/// and segments itself with the source headers, rewrites every
/// playlist URI (variants, segments, keys, maps, alternate media) to
/// loopback, and streams segment bytes back to mpv. No video passes
/// through the backend.
///
/// Loopback URLs keep real HLS/media extensions (`list.m3u8`,
/// `seg.ts`, ...). The old extensionless `/hls?t=..&u=..` shape was
/// a regression against the old direct-open player: ffmpeg's HLS
/// demuxer checks segment URL extensions, and an extensionless
/// loopback URL (whose only dots are in `127.0.0.1`) can be
/// rejected/retried segment after segment — playback then crawls
/// like a live stream, the reported duration grows with position,
/// and buffering repeats despite a fast connection, even though
/// the upstream playlist is a complete VOD playlist
/// (`#EXT-X-PLAYLIST-TYPE:VOD` + `#EXT-X-ENDLIST`).
class HlsHeaderProxy {
  HlsHeaderProxy._(this._server, this._headers, this._token);

  final HttpServer _server;
  final Map<String, String> _headers;
  final String _token;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 30)
    // Bytes pass through untouched: a decompressed body with the
    // upstream Content-Length copied over it would truncate/stall
    // segment delivery. Upstream is asked for identity encoding.
    ..autoUncompress = false;
  bool _closed = false;
  Uri? _credentialOrigin;

  /// Rewritten VOD playlists by upstream URL (+ variant). A playlist
  /// with `#EXT-X-ENDLIST` never changes, so mpv playlist reloads
  /// and seeks are answered locally instead of refetching upstream.
  final Map<String, List<int>> _playlistCache = {};

  /// In-flight playlist fetches by cache key. A slow playlist host
  /// (measured 20s for one raw master playlist, 2026-12-20) must
  /// be fetched once: prime() starts it, the caller's prime bound
  /// expires, and mpv's own playlist request then joins the same
  /// fetch instead of starting a second 20s wait from zero.
  final Map<String, Future<List<int>?>> _playlistInFlight = {};

  /// Total duration of the VOD media playlist, summed from its
  /// `#EXTINF` entries once a playlist with `#EXT-X-ENDLIST` has
  /// been seen. Zero until then. The player uses it as the known
  /// duration floor so the seek bar is correct from the first
  /// frame even while mpv still reports a growing/unknown duration.
  Duration vodDuration = Duration.zero;

  /// Called when [vodDuration] is first learned or grows.
  void Function(Duration duration)? onVodDuration;

  static Future<HlsHeaderProxy> start(Map<String, String> headers) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final token = _randomToken();
    final proxy = HlsHeaderProxy._(
      server,
      Map<String, String>.unmodifiable(headers),
      token,
    );
    server.listen(proxy._handle, onError: (_) {});
    return proxy;
  }

  static String _randomToken() {
    final random = Random.secure();
    return base64UrlEncode(List<int>.generate(18, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  /// Media extensions ffmpeg's HLS demuxer accepts for segments.
  /// A disguised upstream extension (`.jpg`, `.webp`, token-only
  /// URLs with no extension at all) is rewritten to `.ts`, the
  /// container these segments actually carry.
  static const _segmentExtensions = {
    'ts',
    'm4s',
    'mp4',
    'm4v',
    'mov',
    'm4a',
    'aac',
    'mp3',
    'vtt',
    'webvtt',
    'key',
    'bin',
  };

  static String _extensionOf(String url) {
    final path = Uri.tryParse(url)?.path ?? url;
    final dot = path.lastIndexOf('.');
    if (dot < 0 || dot == path.length - 1) return '';
    final ext = path.substring(dot + 1).toLowerCase();
    return RegExp(r'^[a-z0-9]+$').hasMatch(ext) ? ext : '';
  }

  /// Loopback path for [upstreamUrl]: playlists end in `.m3u8`,
  /// segments keep a real media extension (`.ts` when the upstream
  /// name is disguised or extensionless).
  static String loopbackName(String upstreamUrl, {bool? isPlaylist}) {
    final ext = _extensionOf(upstreamUrl);
    if (isPlaylist == true || ext == 'm3u8') return 'list.m3u8';
    if (_segmentExtensions.contains(ext)) return 'seg.$ext';
    return 'seg.ts';
  }

  /// Loopback URL mpv should open for [upstreamUrl].
  String register(String upstreamUrl, {bool? isPlaylist}) {
    _credentialOrigin ??= Uri.parse(upstreamUrl);
    final encoded = base64UrlEncode(utf8.encode(upstreamUrl));
    return 'http://127.0.0.1:${_server.port}/hls/'
        '${loopbackName(upstreamUrl, isPlaylist: isPlaylist)}'
        '?t=$_token&u=$encoded';
  }

  /// Known byte lengths of registered ranged files, by upstream
  /// URL. Seeded from the resolver when it knows the length and
  /// learned from the first upstream `Content-Range` otherwise.
  final Map<String, int> _fileLengths = {};

  /// Loopback URL for a single media file whose CDN only answers
  /// bounded range requests (googlevideo trailer URLs: the
  /// open-ended `Range: bytes=0-` mpv sends first is a 403, a
  /// bounded `bytes=start-end` inside the file is a 206 — verified
  /// live 2026-12-23; that 403 is why trailers never started even
  /// though bounded-range probes kept passing). Every mpv request
  /// is rewritten into a bounded chunk of at most
  /// [rangedChunkBytes], clamped to the file length when known;
  /// mpv re-requests the next chunk as it consumes, exactly as it
  /// does for any 206 partial response.
  String registerFile(
    String upstreamUrl, {
    int? contentLength,
    String? extension,
  }) {
    _credentialOrigin ??= Uri.parse(upstreamUrl);
    if (contentLength != null && contentLength > 0) {
      _fileLengths[upstreamUrl] = contentLength;
    }
    final ext = extension ?? _extensionOf(upstreamUrl);
    final name = _segmentExtensions.contains(ext) ? 'file.$ext' : 'file.mp4';
    final encoded = base64UrlEncode(utf8.encode(upstreamUrl));
    return 'http://127.0.0.1:${_server.port}/file/$name'
        '?t=$_token&u=$encoded';
  }

  /// Upstream chunk size for ranged files. 512 KiB: large enough
  /// that request overhead stays trivial at trailer bitrates,
  /// small enough to stay inside googlevideo's bounded-range
  /// allowance (1 MiB chunks were refused part-way into a file
  /// where 256–512 KiB chunks at the same offset were served).
  static const rangedChunkBytes = 512 * 1024;

  /// The bounded `(start, end)` to ask upstream for, given mpv's
  /// [rangeHeader] (missing, open-ended, oversized, or suffix),
  /// the known file [total] (null when unknown yet), and the chunk
  /// cap. Pure and static so tests pin the rewriting exactly.
  static (int, int) boundedRangeFor(
    String? rangeHeader,
    int? total, {
    int chunkBytes = rangedChunkBytes,
  }) {
    var start = 0;
    int? end;
    final match = rangeHeader == null
        ? null
        : RegExp(r'bytes=(\d*)-(\d*)').firstMatch(rangeHeader);
    if (match != null) {
      final first = match.group(1)!;
      final last = match.group(2)!;
      if (first.isEmpty && last.isNotEmpty && total != null) {
        // Suffix range: the last N bytes (mpv probing the moov).
        final suffix = int.parse(last);
        start = total > suffix ? total - suffix : 0;
        end = total - 1;
      } else {
        if (first.isNotEmpty) start = int.parse(first);
        if (last.isNotEmpty) end = int.parse(last);
      }
    }
    if (total != null && start >= total) start = total - 1;
    if (start < 0) start = 0;
    var boundedEnd = start + chunkBytes - 1;
    if (end != null && end < boundedEnd) boundedEnd = end;
    if (total != null && boundedEnd > total - 1) boundedEnd = total - 1;
    if (boundedEnd < start) boundedEnd = start;
    return (start, boundedEnd);
  }

  /// Loopback URL for one video variant plus its separate audio
  /// rendition, rebuilt from [masterUrl] as a one-variant master.
  String registerVariant(String masterUrl, String variantUrl) {
    _credentialOrigin ??= Uri.parse(masterUrl);
    // Warm the rebuilt one-variant master behind the caller's
    // prime(): mpv's first request is this master, and fetching it
    // only then stacked a second playlist RTT before the variant
    // playlist prime() had already warmed.
    unawaited(
      _fetchPlaylistBytes(
        Uri.parse(masterUrl),
        Uri.parse(variantUrl),
      ).catchError((_) => null),
    );
    final master = base64UrlEncode(utf8.encode(masterUrl));
    final variant = base64UrlEncode(utf8.encode(variantUrl));
    return 'http://127.0.0.1:${_server.port}/hls/master.m3u8'
        '?t=$_token&u=$master&v=$variant';
  }

  /// Fetches the media playlist at [upstreamUrl] now (best effort):
  /// learns [vodDuration] before mpv opens and warms the playlist
  /// cache so mpv's own playlist request is answered locally.
  /// Failures are swallowed — mpv retries through the proxy and
  /// surfaces the real error exactly as before.
  Future<void> prime(String upstreamUrl) async {
    try {
      final upstream = Uri.parse(upstreamUrl);
      final bytes = await _fetchPlaylistBytes(upstream, null);
      if (bytes != null) _cachePlaylist(upstream, null, bytes);
    } catch (_) {}
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    // Stream segment bytes as they arrive. dart:io's default
    // buffered output holds data back until its buffer fills or
    // the response closes, which made segment delivery bursty
    // enough to underrun mpv's cache on a fast connection.
    request.response.bufferOutput = false;
    try {
      if (_closed ||
          !(request.uri.path == '/hls' ||
              request.uri.path.startsWith('/hls/') ||
              request.uri.path.startsWith('/file/')) ||
          request.uri.queryParameters['t'] != _token) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final encoded = request.uri.queryParameters['u'];
      if (encoded == null || encoded.isEmpty) {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
      final upstream = Uri.parse(
        utf8.decode(base64Url.decode(base64Url.normalize(encoded))),
      );
      if (upstream.scheme != 'http' && upstream.scheme != 'https') {
        request.response.statusCode = HttpStatus.badRequest;
        await request.response.close();
        return;
      }
      if (request.uri.path.startsWith('/file/')) {
        await _proxyFile(request, upstream);
        return;
      }
      final variantEncoded = request.uri.queryParameters['v'];
      final variant = variantEncoded == null
          ? null
          : Uri.parse(
              utf8.decode(
                base64Url.decode(base64Url.normalize(variantEncoded)),
              ),
            );
      await _proxy(request, upstream, variant: variant);
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
      } catch (_) {}
    }
  }

  String _cacheKey(Uri upstream, Uri? variant) => '$upstream|${variant ?? ''}';

  void _cachePlaylist(Uri upstream, Uri? variant, List<int> bytes) {
    if (_playlistCache.length >= 16) _playlistCache.clear();
    _playlistCache[_cacheKey(upstream, variant)] = bytes;
  }

  /// Rewrites a fetched playlist, learns the VOD duration from it,
  /// and caches the rewritten bytes when the playlist is final
  /// (`#EXT-X-ENDLIST`) or a rebuilt one-variant master.
  List<int> _processPlaylist(
    String body,
    Uri finalUri,
    Uri upstream,
    Uri? variant,
  ) {
    final learned = parseVodDuration(body);
    if (learned != null && learned > vodDuration) {
      vodDuration = learned;
      onVodDuration?.call(learned);
    }
    final selected = variant == null
        ? body
        : buildVariantMaster(body, finalUri, variant.toString());
    final bytes = utf8.encode(rewritePlaylist(selected, finalUri, register));
    if (variant != null || body.contains('#EXT-X-ENDLIST')) {
      _cachePlaylist(upstream, variant, bytes);
    }
    return bytes;
  }

  Future<List<int>?> _fetchPlaylistBytes(Uri upstream, Uri? variant) {
    final key = _cacheKey(upstream, variant);
    final cached = _playlistCache[key];
    if (cached != null) return Future.value(cached);
    final inFlight = _playlistInFlight[key];
    if (inFlight != null) return inFlight;
    final future = () async {
      try {
        final fetched = await _fetchUpstream('GET', upstream);
        final response = fetched.response;
        if (response.statusCode >= 400) {
          await response.drain<void>();
          return null;
        }
        final body = await _readPlaylist(response);
        if (!body.trimLeft().startsWith('#EXTM3U')) return null;
        return _processPlaylist(body, fetched.uri, upstream, variant);
      } finally {
        _playlistInFlight.remove(key);
      }
    }();
    _playlistInFlight[key] = future;
    return future;
  }

  Future<void> _servePlaylistBytes(HttpRequest request, List<int> bytes) async {
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType = ContentType(
      'application',
      'vnd.apple.mpegurl',
      charset: 'utf-8',
    );
    // Never let a copied upstream `max-age=31536000`/ETag make the
    // demuxer treat this loopback playlist as a cacheable live
    // edge; the proxy itself caches final VOD playlists.
    request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    request.response.contentLength = bytes.length;
    request.response.add(bytes);
    await request.response.close();
  }

  Future<void> _proxy(HttpRequest request, Uri upstream, {Uri? variant}) async {
    final method = request.method.toUpperCase() == 'HEAD' ? 'HEAD' : 'GET';
    if (method == 'GET' && request.uri.path.toLowerCase().endsWith('.m3u8')) {
      final cached = _playlistCache[_cacheKey(upstream, variant)];
      if (cached != null) {
        await _servePlaylistBytes(request, cached);
        return;
      }
      // Join (or start) the one coalesced playlist fetch: prime()
      // may already have it in flight, and a second fetch of a
      // slow playlist host would restart its whole latency.
      final bytes = await _fetchPlaylistBytes(upstream, variant);
      if (bytes == null) {
        request.response.statusCode = HttpStatus.badGateway;
        request.response.headers.contentType = ContentType.text;
        request.response.write('upstream did not return an HLS playlist');
        await request.response.close();
        return;
      }
      await _servePlaylistBytes(request, bytes);
      return;
    }
    final fetched = await _fetchUpstream(
      method,
      upstream,
      range: request.headers.value(HttpHeaders.rangeHeader),
      ifRange: request.headers.value(HttpHeaders.ifRangeHeader),
    );
    final response = fetched.response;
    final finalUri = fetched.uri;
    final contentType = response.headers.contentType?.mimeType ?? '';
    final looksLikePlaylist =
        contentType.contains('mpegurl') ||
        finalUri.path.toLowerCase().endsWith('.m3u8');

    request.response.statusCode = response.statusCode;
    _copyResponseHeaders(
      response,
      request.response,
      playlist: looksLikePlaylist,
    );

    if (method == 'HEAD' || response.statusCode >= 400) {
      await response.drain<void>();
      await request.response.close();
      return;
    }

    if (looksLikePlaylist) {
      final body = await _readPlaylist(response);
      if (!body.trimLeft().startsWith('#EXTM3U')) {
        // A header-gated host answering HTML instead of a playlist:
        // surface it as a gateway failure, never as playable media.
        request.response.statusCode = HttpStatus.badGateway;
        request.response.headers.contentType = ContentType.text;
        request.response.write('upstream did not return an HLS playlist');
        await request.response.close();
        return;
      }
      final bytes = _processPlaylist(body, finalUri, upstream, variant);
      await _servePlaylistBytes(request, bytes);
      return;
    }

    await response.pipe(request.response);
  }

  /// Serves one bounded chunk of a ranged file. The upstream
  /// request always carries an explicit `bytes=start-end` inside
  /// the file (see [registerFile]); the answer to mpv is a plain
  /// 206 with the real total, so seeking and duration work. An
  /// upstream refusal retries once with a quarter-size chunk
  /// (googlevideo's allowance shrinks part-way into SABR-served
  /// files); a second refusal is a 502, which mpv surfaces as an
  /// error so the caller can fall through to the next strategy
  /// instead of buffering forever.
  Future<void> _proxyFile(HttpRequest request, Uri upstream) async {
    final key = upstream.toString();
    final total = _fileLengths[key] ?? _clenOf(upstream);
    if (total != null) _fileLengths[key] = total;
    final method = request.method.toUpperCase() == 'HEAD' ? 'HEAD' : 'GET';
    var chunkBytes = rangedChunkBytes;
    for (var attempt = 0; attempt < 2; attempt++) {
      final (start, end) = boundedRangeFor(
        request.headers.value(HttpHeaders.rangeHeader),
        _fileLengths[key],
        chunkBytes: chunkBytes,
      );
      final fetched = await _fetchUpstream(
        method,
        upstream,
        range: 'bytes=$start-$end',
      );
      final response = fetched.response;
      final learned = _totalOf(response);
      if (learned != null) _fileLengths[key] = learned;
      if (response.statusCode == HttpStatus.forbidden && attempt == 0) {
        await response.drain<void>();
        chunkBytes ~/= 4;
        continue;
      }
      if (response.statusCode >= 400) {
        await response.drain<void>();
        request.response.statusCode = HttpStatus.badGateway;
        await request.response.close();
        return;
      }
      final knownTotal = _fileLengths[key];
      if (response.statusCode == HttpStatus.partialContent) {
        // Present the chunk as the partial response it is, with
        // the real total when known so mpv knows the file size.
        // (An upstream 200 means the range was ignored and the
        // whole file is coming; that is served as-is below.)
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        if (knownTotal != null) {
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-${_rangeEndOf(response) ?? end}/$knownTotal',
          );
        }
      } else {
        request.response.statusCode = response.statusCode;
      }
      final contentType = response.headers.contentType;
      if (contentType != null) {
        request.response.headers.contentType = contentType;
      }
      if (response.contentLength >= 0) {
        request.response.contentLength = response.contentLength;
      }
      if (method == 'HEAD') {
        await response.drain<void>();
        await request.response.close();
        return;
      }
      await response.pipe(request.response);
      return;
    }
  }

  /// `clen` query parameter googlevideo URLs carry: the exact
  /// file length, when the resolver did not pass one.
  static int? _clenOf(Uri uri) {
    final clen = int.tryParse(uri.queryParameters['clen'] ?? '');
    return (clen != null && clen > 0) ? clen : null;
  }

  static int? _totalOf(HttpClientResponse response) {
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = range == null
        ? null
        : RegExp(r'bytes \d+-\d+/(\d+)').firstMatch(range);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  static int? _rangeEndOf(HttpClientResponse response) {
    final range = response.headers.value(HttpHeaders.contentRangeHeader);
    final match = range == null
        ? null
        : RegExp(r'bytes \d+-(\d+)/').firstMatch(range);
    return match == null ? null : int.tryParse(match.group(1)!);
  }

  Future<({HttpClientResponse response, Uri uri})> _fetchUpstream(
    String method,
    Uri uri, {
    String? range,
    String? ifRange,
  }) async {
    var current = uri;
    for (var redirects = 0; redirects <= 8; redirects++) {
      final outgoing = await _client.openUrl(method, current);
      outgoing.followRedirects = false;
      final sameOrigin = _credentialOrigin?.origin == current.origin;
      _headers.forEach((name, value) {
        final sensitive = {
          'cookie',
          'authorization',
          'proxy-authorization',
        }.contains(name.toLowerCase());
        if (!sensitive || (sameOrigin && current.scheme == 'https')) {
          outgoing.headers.set(name, value);
        }
      });
      outgoing.headers.set(HttpHeaders.acceptHeader, '*/*');
      outgoing.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');
      outgoing.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (range != null) outgoing.headers.set(HttpHeaders.rangeHeader, range);
      if (ifRange != null) {
        outgoing.headers.set(HttpHeaders.ifRangeHeader, ifRange);
      }
      final response = await outgoing.close().timeout(
        const Duration(seconds: 30),
      );
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (!response.isRedirect || location == null) {
        return (response: response, uri: current);
      }
      final next = current.resolve(location);
      await response.drain<void>().timeout(const Duration(seconds: 10));
      if (next.scheme != 'http' && next.scheme != 'https') {
        throw const FormatException('unsupported HLS redirect');
      }
      current = next;
    }
    throw const FormatException('too many HLS redirects');
  }

  Future<String> _readPlaylist(HttpClientResponse response) async {
    final bytes = <int>[];
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      if (bytes.length + chunk.length > 2 * 1024 * 1024) {
        throw const FormatException('HLS playlist exceeds size limit');
      }
      bytes.addAll(chunk);
    }
    return utf8.decode(bytes);
  }

  void _copyResponseHeaders(
    HttpClientResponse from,
    HttpResponse to, {
    required bool playlist,
  }) {
    const copied = {
      HttpHeaders.contentTypeHeader,
      HttpHeaders.contentRangeHeader,
      HttpHeaders.acceptRangesHeader,
      HttpHeaders.etagHeader,
      HttpHeaders.lastModifiedHeader,
      HttpHeaders.cacheControlHeader,
    };
    from.headers.forEach((name, values) {
      final lower = name.toLowerCase();
      if (!copied.contains(lower)) return;
      // Playlist length changes when URIs are rewritten, and its
      // upstream cache validators must not reach the demuxer (see
      // _servePlaylistBytes).
      if (playlist &&
          (lower == HttpHeaders.contentLengthHeader ||
              lower == HttpHeaders.etagHeader ||
              lower == HttpHeaders.lastModifiedHeader ||
              lower == HttpHeaders.cacheControlHeader)) {
        return;
      }
      for (final value in values) {
        to.headers.add(name, value);
      }
    });
    if (!playlist && from.contentLength >= 0) {
      to.contentLength = from.contentLength;
    }
  }

  /// Total duration of a finished VOD media playlist: the sum of
  /// its `#EXTINF` segment durations. Null for master playlists,
  /// live/event playlists without `#EXT-X-ENDLIST`, and anything
  /// without segments — a duration is never invented.
  static Duration? parseVodDuration(String body) {
    if (!body.contains('#EXT-X-ENDLIST')) return null;
    var seconds = 0.0;
    var segments = 0;
    for (final match in RegExp(r'#EXTINF:([\d.]+)').allMatches(body)) {
      final value = double.tryParse(match.group(1)!);
      if (value == null) continue;
      seconds += value;
      segments++;
    }
    if (segments == 0 || seconds <= 0) return null;
    return Duration(milliseconds: (seconds * 1000).round());
  }

  /// Rewrites every URI in an HLS playlist through [register]:
  /// variant/segment lines and URI="..." attributes (keys, init maps,
  /// alternate audio/subtitle renditions, I-frame playlists). The
  /// register callback is told whether the URI is a playlist so the
  /// loopback URL can carry a real `.m3u8`/segment extension even
  /// when the upstream URL is token-only or disguised.
  static String rewritePlaylist(
    String body,
    Uri playlistUri,
    String Function(String upstreamUrl, {bool? isPlaylist}) register,
  ) {
    final uriAttribute = RegExp(r'URI="([^"]+)"');
    // What the next bare URI line is: a variant playlist after
    // #EXT-X-STREAM-INF, a media segment after #EXTINF.
    bool? nextIsPlaylist;
    return body
        .split('\n')
        .map((line) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) return line;
          if (!trimmed.startsWith('#')) {
            final isPlaylist = nextIsPlaylist;
            nextIsPlaylist = null;
            return register(
              playlistUri.resolve(trimmed).toString(),
              isPlaylist: isPlaylist,
            );
          }
          if (trimmed.startsWith('#EXT-X-STREAM-INF')) {
            nextIsPlaylist = true;
          } else if (trimmed.startsWith('#EXTINF')) {
            nextIsPlaylist = false;
          }
          // Alternate renditions and I-frame playlists are
          // playlists; keys and init maps are segment-like files.
          final attrIsPlaylist =
              trimmed.startsWith('#EXT-X-MEDIA:') ||
                  trimmed.startsWith('#EXT-X-I-FRAME-STREAM-INF')
              ? true
              : (trimmed.startsWith('#EXT-X-KEY:') ||
                        trimmed.startsWith('#EXT-X-MAP:')
                    ? false
                    : null);
          return line.replaceAllMapped(uriAttribute, (match) {
            final value = match.group(1)!;
            return 'URI="${register(playlistUri.resolve(value).toString(), isPlaylist: attrIsPlaylist)}"';
          });
        })
        .join('\n');
  }

  /// One-variant master: the chosen video variant plus its audio
  /// rendition (original/Japanese first, else the master default).
  /// Other audio languages are dropped so playback never starts on a
  /// dub. Returns [body] unchanged when the variant is not found.
  static String buildVariantMaster(
    String body,
    Uri masterUri,
    String variantUrl,
  ) {
    final lines = body.split('\n');
    String? streamInf;
    String? audioGroup;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!line.startsWith('#EXT-X-STREAM-INF')) continue;
      final uri = lines
          .skip(i + 1)
          .map((l) => l.trim())
          .firstWhere(
            (l) => l.isNotEmpty && !l.startsWith('#'),
            orElse: () => '',
          );
      if (uri.isEmpty || masterUri.resolve(uri).toString() != variantUrl) {
        continue;
      }
      streamInf = line;
      audioGroup = RegExp(r'AUDIO="([^"]+)"').firstMatch(line)?.group(1);
      break;
    }
    if (streamInf == null) return body;
    final media = lines
        .map((l) => l.trim())
        .where(
          (l) =>
              l.startsWith('#EXT-X-MEDIA:') &&
              l.contains('TYPE=AUDIO') &&
              (audioGroup == null || l.contains('GROUP-ID="$audioGroup"')) &&
              l.contains('URI='),
        )
        .toList();
    String? chosen;
    for (final candidate in media) {
      if (candidate.contains('LANGUAGE="ja"')) {
        chosen = candidate;
        break;
      }
    }
    chosen ??= media.firstWhere(
      (l) => l.contains('DEFAULT=YES'),
      orElse: () => media.isEmpty ? '' : media.first,
    );
    final out = <String>['#EXTM3U', '#EXT-X-VERSION:3'];
    if (chosen.isNotEmpty) {
      out.add(
        chosen
            .replaceAll('DEFAULT=NO', 'DEFAULT=YES')
            .replaceAll('AUTOSELECT=NO', 'AUTOSELECT=YES'),
      );
    }
    out.add(streamInf);
    out.add(variantUrl);
    return out.join('\n');
  }
}
