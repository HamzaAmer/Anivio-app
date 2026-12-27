import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'subtitle_addon_models.dart';

/// HTTP client for subtitle addons (Stremio protocol, subtitles only).
///
/// Security rules enforced here, for every request:
/// - https only (install link, resource endpoints, subtitle files).
/// - Manifest/resource URLs are constructed by us from the installed
///   addon's own manifest URL; a subtitle file URL is fetched only
///   when an installed addon declared it in its subtitles response.
/// - Response size caps and timeouts on every fetch; bodies are read
///   as a stream and aborted past the cap, never buffered unbounded.
/// - Responses are parsed as data (JSON / subtitle text) only. No
///   code from an addon is ever executed, and no addon-supplied
///   markup is rendered.
class SubtitleAddonClient {
  SubtitleAddonClient({
    http.Client? client,
    this.manifestTimeout = const Duration(seconds: 12),
    this.queryTimeout = const Duration(seconds: 15),
    this.downloadTimeout = const Duration(seconds: 20),
  }) : _http = client ?? http.Client();

  final http.Client _http;
  final Duration manifestTimeout;
  final Duration queryTimeout;
  final Duration downloadTimeout;

  static const maxManifestBytes = 256 * 1024;
  static const maxSubtitlesBytes = 512 * 1024;
  static const maxSubtitleFileBytes = 2 * 1024 * 1024;
  static const maxSubtitleEntries = 200;

  /// Normalizes a pasted install link to a manifest URL, or throws
  /// [AddonInstallException]. Accepts `stremio://…` links (how Stremio
  /// shares addons), a bare host/path, and links with or without the
  /// trailing `manifest.json`. Query strings are dropped: configuration
  /// belongs in the path, and a stray tracking parameter must not
  /// become part of the stored addon address.
  static String normalizeManifestUrl(String input) {
    var s = input.trim();
    if (s.isEmpty) {
      throw const AddonInstallException(AddonInstallFailure.invalidUrl);
    }
    if (s.startsWith('stremio://')) s = 'https://${s.substring(10)}';
    if (!s.contains('://')) s = 'https://$s';
    final uri = Uri.tryParse(s);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.host.contains(' ') ||
        !uri.host.contains('.') ||
        !RegExp(r'^[a-zA-Z0-9.-]+$').hasMatch(uri.host)) {
      throw const AddonInstallException(AddonInstallFailure.invalidUrl);
    }
    if (uri.scheme != 'https') {
      throw const AddonInstallException(AddonInstallFailure.notHttps);
    }
    var path = uri.path;
    if (path.isEmpty || path == '/') {
      path = '/manifest.json';
    } else if (path.endsWith('/')) {
      path = '${path}manifest.json';
    } else if (!path.endsWith('/manifest.json')) {
      path = '$path/manifest.json';
    }
    return Uri(
      scheme: 'https',
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path,
    ).toString();
  }

  /// Fetches and validates a manifest for install/preview. Throws
  /// [AddonInstallException] with a user-safe Arabic message on any
  /// refusal; nothing is persisted by this call.
  Future<InstalledSubtitleAddon> fetchForInstall(String input) async {
    final url = normalizeManifestUrl(input);
    final String body;
    try {
      body = await _getCapped(url, maxManifestBytes, manifestTimeout);
    } on _TooLarge {
      throw const AddonInstallException(AddonInstallFailure.tooLarge);
    } catch (e) {
      throw AddonInstallException(AddonInstallFailure.unreachable, '$e');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (e) {
      throw AddonInstallException(AddonInstallFailure.badManifest, '$e');
    }
    final manifest = AddonManifest.tryParse(decoded);
    if (manifest == null) {
      throw const AddonInstallException(AddonInstallFailure.badManifest);
    }
    if (!manifest.offersSubtitles) {
      throw const AddonInstallException(
        AddonInstallFailure.noSubtitlesResource,
      );
    }
    return InstalledSubtitleAddon(
      manifestUrl: url,
      manifest: manifest,
      installedAt: DateTime.now(),
    );
  }

  /// Asks one installed addon for subtitles matching [query]. Only ids
  /// the addon declared (types/idPrefixes) are sent. Returns declared
  /// entries of every language; filtering to Arabic (and the English
  /// auto-translate input) is the engine's job. A failing addon yields
  /// an empty list, never an exception into playback.
  Future<List<SubtitleEntry>> querySubtitles(
    InstalledSubtitleAddon addon,
    SubtitleQuery query,
  ) async {
    final entries = <SubtitleEntry>[];
    final seenUrls = <String>{};
    for (final id in query.candidateIds) {
      if (!addon.manifest.accepts(query.type, id)) continue;
      // Stremio form: /subtitles/{type}/{id}.json — the id segment is
      // percent-encoded as one path segment (colons included).
      final url =
          '${addon.baseUrl}subtitles/${Uri.encodeComponent(query.type)}/'
          '${Uri.encodeComponent(id)}.json';
      final List<SubtitleEntry> found;
      try {
        final body = await _getCapped(url, maxSubtitlesBytes, queryTimeout);
        found = _parseSubtitleEntries(body, addon);
      } catch (_) {
        continue; // This id form failed; other ids/addons may answer.
      }
      for (final e in found) {
        if (seenUrls.add(e.url)) entries.add(e);
        if (entries.length >= maxSubtitleEntries) return entries;
      }
      // One answered id form is enough for this addon; asking the same
      // addon under another id only duplicates results.
      if (found.isNotEmpty) break;
    }
    return entries;
  }

  List<SubtitleEntry> _parseSubtitleEntries(
    String body,
    InstalledSubtitleAddon addon,
  ) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const [];
    }
    if (decoded is! Map) return const [];
    final raw = decoded['subtitles'];
    if (raw is! List) return const [];
    final out = <SubtitleEntry>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final url = item['url'];
      final lang = item['lang'];
      if (url is! String || lang is! String) continue;
      final uri = Uri.tryParse(url.trim());
      // Declared file URLs must be https; anything else is dropped,
      // never fetched.
      if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) continue;
      out.add(
        SubtitleEntry(
          id: item['id'] is String ? item['id'] as String : url.trim(),
          url: url.trim(),
          lang: normalizeSubtitleLang(lang),
          addonId: addon.id,
          addonName: addon.name,
        ),
      );
      if (out.length >= maxSubtitleEntries) break;
    }
    return out;
  }

  /// Downloads a subtitle file an installed addon declared. Throws on
  /// transport failure, oversize, or non-text content; the caller
  /// treats that as "this entry is unusable" and moves on.
  Future<String> downloadSubtitle(SubtitleEntry entry) async {
    final body = await _getCapped(
      entry.url,
      maxSubtitleFileBytes,
      downloadTimeout,
    );
    // Reject binary/HTML payloads masquerading as a subtitle file.
    if (body.contains('\u0000')) {
      throw const FormatException('subtitle file is not text');
    }
    final head = body.trimLeft().toLowerCase();
    if (head.startsWith('<!doctype') || head.startsWith('<html')) {
      throw const FormatException('subtitle file is an HTML page');
    }
    return body;
  }

  /// GET with a hard byte cap and timeout. Decodes UTF-8 explicitly:
  /// subtitle hosts often omit the charset and package:http would
  /// otherwise fall back to latin1 and garble Arabic.
  Future<String> _getCapped(String url, int maxBytes, Duration timeout) async {
    final request = http.Request('GET', Uri.parse(url))
      ..headers['Accept'] = 'application/json, text/plain, */*';
    final response = await _http.send(request).timeout(timeout);
    if (response.statusCode != 200) {
      // Drain nothing: cancel by not listening further is not possible
      // on a StreamedResponse already sent; consume a bounded amount
      // so the connection can close cleanly.
      await response.stream
          .take(1)
          .drain<void>()
          .timeout(const Duration(seconds: 2), onTimeout: () {});
      throw http.ClientException('HTTP ${response.statusCode}', Uri.parse(url));
    }
    final bytes = <int>[];
    await for (final chunk in response.stream.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > maxBytes) throw const _TooLarge();
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      // Legacy Arabic subtitle files are often windows-1256; strict
      // UTF-8 failing there used to garble every Arabic cue into
      // replacement characters (then "no Arabic" refusal).
      return decodeWindows1256(bytes);
    }
  }
}

class _TooLarge implements Exception {
  const _TooLarge();
}

/// windows-1256 (legacy Arabic) byte decoding, for subtitle files
/// that are not UTF-8. ASCII passes through; 0xC0–0xFF and the
/// Arabic punctuation block map to their Unicode code points.
String decodeWindows1256(List<int> bytes) {
  const high = <int, int>{
    0x80: 0x20AC,
    0x82: 0x201A,
    0x84: 0x201E,
    0x85: 0x2026,
    0x86: 0x2020,
    0x87: 0x2021,
    0x89: 0x2030,
    0x8B: 0x2039,
    0x91: 0x2018,
    0x92: 0x2019,
    0x93: 0x201C,
    0x94: 0x201D,
    0x95: 0x2022,
    0x96: 0x2013,
    0x97: 0x2014,
    0x99: 0x2122,
    0x9B: 0x203A,
    0xA0: 0x00A0,
    0xA1: 0x060C,
    0xA2: 0x00A2,
    0xA3: 0x00A3,
    0xA4: 0x00A4,
    0xA5: 0x00A5,
    0xA6: 0x00A6,
    0xA7: 0x00A7,
    0xA8: 0x00A8,
    0xA9: 0x00A9,
    0xAA: 0x00AA,
    0xAB: 0x00AB,
    0xAC: 0x00AC,
    0xAD: 0x00AD,
    0xAE: 0x00AE,
    0xAF: 0x00AF,
    0xB0: 0x00B0,
    0xB1: 0x00B1,
    0xB2: 0x00B2,
    0xB3: 0x00B3,
    0xB4: 0x00B4,
    0xB5: 0x00B5,
    0xB6: 0x00B6,
    0xB7: 0x00B7,
    0xB8: 0x00B8,
    0xB9: 0x00B9,
    0xBA: 0x00BA,
    0xBB: 0x00BB,
    0xBC: 0x00BC,
    0xBD: 0x00BD,
    0xBE: 0x00BE,
    0xBF: 0x061F,
    0xC0: 0x0621,
    0xC1: 0x0622,
    0xC2: 0x0623,
    0xC3: 0x0624,
    0xC4: 0x0625,
    0xC5: 0x0626,
    0xC6: 0x0627,
    0xC7: 0x0628,
    0xC8: 0x0629,
    0xC9: 0x062A,
    0xCA: 0x062B,
    0xCB: 0x062C,
    0xCC: 0x062D,
    0xCD: 0x062E,
    0xCE: 0x062F,
    0xCF: 0x0630,
    0xD0: 0x0631,
    0xD1: 0x0632,
    0xD2: 0x0633,
    0xD3: 0x0634,
    0xD4: 0x0635,
    0xD5: 0x0636,
    0xD6: 0x0637,
    0xD7: 0x0638,
    0xD8: 0x0639,
    0xD9: 0x063A,
    0xDA: 0x0640,
    0xDB: 0x0641,
    0xDC: 0x0642,
    0xDD: 0x0643,
    0xDE: 0x0644,
    0xDF: 0x0645,
    0xE0: 0x0646,
    0xE1: 0x0647,
    0xE2: 0x0648,
    0xE3: 0x0649,
    0xE4: 0x064A,
    0xE5: 0x064B,
    0xE6: 0x064C,
    0xE7: 0x064D,
    0xE8: 0x064E,
    0xE9: 0x064F,
    0xEA: 0x0650,
    0xEB: 0x0651,
    0xEC: 0x0652,
    0xED: 0x200E,
    0xEE: 0x200F,
    0xEF: 0x00EF,
    0xF0: 0x00F0,
    0xF1: 0x00F1,
    0xF2: 0x00F2,
    0xF3: 0x00F3,
    0xF4: 0x00F4,
    0xF5: 0x00F5,
    0xF6: 0x00F6,
    0xF7: 0x00F7,
    0xF8: 0x00F8,
    0xF9: 0x00F9,
    0xFA: 0x00FA,
    0xFB: 0x00FB,
    0xFC: 0x00FC,
    0xFD: 0x200D,
    0xFE: 0x200C,
    0xFF: 0x00FF,
  };
  return String.fromCharCodes([
    for (final b in bytes) b < 0x80 ? b : (high[b] ?? 0xFFFD),
  ]);
}
