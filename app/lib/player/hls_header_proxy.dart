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
class HlsHeaderProxy {
  HlsHeaderProxy._(this._server, this._headers, this._token);

  final HttpServer _server;
  final Map<String, String> _headers;
  final String _token;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 20)
    ..idleTimeout = const Duration(seconds: 30);
  bool _closed = false;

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

  /// Loopback URL mpv should open for [upstreamUrl].
  String register(String upstreamUrl) {
    final encoded = base64UrlEncode(utf8.encode(upstreamUrl));
    return 'http://127.0.0.1:${_server.port}/hls'
        '?t=$_token&u=$encoded';
  }

  /// Loopback URL for one video variant plus its separate audio
  /// rendition, rebuilt from [masterUrl] as a one-variant master.
  String registerVariant(String masterUrl, String variantUrl) {
    final master = base64UrlEncode(utf8.encode(masterUrl));
    final variant = base64UrlEncode(utf8.encode(variantUrl));
    return 'http://127.0.0.1:${_server.port}/hls'
        '?t=$_token&u=$master&v=$variant';
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      if (_closed ||
          request.uri.path != '/hls' ||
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

  Future<void> _proxy(HttpRequest request, Uri upstream, {Uri? variant}) async {
    final method = request.method.toUpperCase() == 'HEAD' ? 'HEAD' : 'GET';
    final outgoing = await _client.openUrl(method, upstream);
    outgoing.followRedirects = true;
    outgoing.maxRedirects = 8;
    _headers.forEach(outgoing.headers.set);
    // Browser-shaped request: some CDNs reject Dart's default
    // header set even with the right Referer/User-Agent.
    outgoing.headers.set(HttpHeaders.acceptHeader, '*/*');
    outgoing.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US,en;q=0.9');
    final range = request.headers.value(HttpHeaders.rangeHeader);
    if (range != null && range.isNotEmpty) {
      outgoing.headers.set(HttpHeaders.rangeHeader, range);
    }
    final ifRange = request.headers.value(HttpHeaders.ifRangeHeader);
    if (ifRange != null && ifRange.isNotEmpty) {
      outgoing.headers.set(HttpHeaders.ifRangeHeader, ifRange);
    }

    final response = await outgoing.close();
    final finalUri = _finalUri(upstream, response);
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
      final body = await utf8.decodeStream(response);
      if (!body.trimLeft().startsWith('#EXTM3U')) {
        // A header-gated host answering HTML instead of a playlist:
        // surface it as a gateway failure, never as playable media.
        request.response.statusCode = HttpStatus.badGateway;
        request.response.headers.contentType = ContentType.text;
        request.response.write('upstream did not return an HLS playlist');
        await request.response.close();
        return;
      }
      final selected = variant == null
          ? body
          : buildVariantMaster(body, finalUri, variant.toString());
      final rewritten = rewritePlaylist(selected, finalUri, register);
      final bytes = utf8.encode(rewritten);
      request.response.headers.contentType = ContentType(
        'application',
        'vnd.apple.mpegurl',
        charset: 'utf-8',
      );
      request.response.contentLength = bytes.length;
      request.response.add(bytes);
      await request.response.close();
      return;
    }

    await response.pipe(request.response);
  }

  Uri _finalUri(Uri requested, HttpClientResponse response) {
    var current = requested;
    for (final redirect in response.redirects) {
      current = current.resolveUri(redirect.location);
    }
    return current;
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
      // Playlist length changes when URIs are rewritten.
      if (playlist && lower == HttpHeaders.contentLengthHeader) return;
      for (final value in values) {
        to.headers.add(name, value);
      }
    });
    if (!playlist && from.contentLength >= 0) {
      to.contentLength = from.contentLength;
    }
  }

  /// Rewrites every URI in an HLS playlist through [register]:
  /// variant/segment lines and URI="..." attributes (keys, init maps,
  /// alternate audio/subtitle renditions, I-frame playlists).
  static String rewritePlaylist(
    String body,
    Uri playlistUri,
    String Function(String upstreamUrl) register,
  ) {
    final uriAttribute = RegExp(r'URI="([^"]+)"');
    return body
        .split('\n')
        .map((line) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) return line;
          if (!trimmed.startsWith('#')) {
            return register(playlistUri.resolve(trimmed).toString());
          }
          return line.replaceAllMapped(uriAttribute, (match) {
            final value = match.group(1)!;
            return 'URI="${register(playlistUri.resolve(value).toString())}"';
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
