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
    return utf8.decode(bytes, allowMalformed: true);
  }
}

class _TooLarge implements Exception {
  const _TooLarge();
}
