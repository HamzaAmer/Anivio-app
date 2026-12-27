/// Resolving a pasted avatar link to real image bytes.
///
/// Accepts a direct https image URL and page links whose image is
/// declared in Open Graph / Twitter meta tags — Pinterest pins
/// (pinterest.* and pin.it short links) are the case Hamza asked
/// for (2026-12-27): pasting a pin link used to save the page URL
/// itself, which never renders as an avatar. The resolved direct
/// image URL is what gets saved/synced, never the page link.
///
/// Every failure is a plain Arabic reason, never a raw code.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:http/http.dart' as http;

class AvatarResolveException implements Exception {
  const AvatarResolveException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ResolvedAvatarImage {
  const ResolvedAvatarImage({required this.bytes, required this.directUrl});
  final Uint8List bytes;

  /// The direct https image URL the bytes came from.
  final String directUrl;
}

const int avatarMaxBytes = 12 * 1024 * 1024;

bool _isPinterest(Uri uri) {
  final host = uri.host.toLowerCase();
  return host == 'pin.it' ||
      host == 'pinterest.com' ||
      host.endsWith('.pinterest.com') ||
      RegExp(r'^([a-z]{2}\.)?pinterest\.[a-z.]+$').hasMatch(host);
}

/// Extracts og:image / twitter:image from an HTML page, or null.
String? avatarOgImage(String html) {
  final patterns = [
    RegExp(
      r'''<meta[^>]+(?:property|name)\s*=\s*["'](?:og:image(?::secure_url)?|twitter:image(?::src)?)["'][^>]*>''',
      caseSensitive: false,
    ),
  ];
  for (final tag in patterns.first.allMatches(html)) {
    final content = RegExp(
      r'''content\s*=\s*["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(tag.group(0)!);
    final value = content?.group(1)?.replaceAll('&amp;', '&').trim();
    if (value != null && value.isNotEmpty) return value;
  }
  // content-before-property ordering.
  final reversed = RegExp(
    r'''<meta[^>]+content\s*=\s*["']([^"']+)["'][^>]+(?:property|name)\s*=\s*["'](?:og:image(?::secure_url)?|twitter:image(?::src)?)["']''',
    caseSensitive: false,
  ).firstMatch(html);
  return reversed?.group(1)?.replaceAll('&amp;', '&').trim();
}

Future<void> _checkDecodable(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    frame.image.dispose();
    codec.dispose();
  } catch (_) {
    throw const AvatarResolveException(
      'الملف اللي وصلنا مش صورة نقدر نقروها — جرّب رابط صورة ثاني.',
    );
  }
}

Future<http.Response> _get(http.Client client, Uri uri) async {
  try {
    return await client
        .get(
          uri,
          headers: const {
            'Accept': 'image/*,text/html;q=0.8',
            'User-Agent':
                'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
                'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
                'Mobile/15E148 Safari/604.1',
          },
        )
        .timeout(const Duration(seconds: 25));
  } catch (_) {
    throw const AvatarResolveException(
      'ما قدرناش نوصل للرابط — تأكد من اتصالك وحاول مرة ثانية.',
    );
  }
}

Future<ResolvedAvatarImage> _fetchImage(
  http.Client client,
  Uri uri, {
  required bool fromPage,
}) async {
  final res = await _get(client, uri);
  if (res.statusCode == 404) {
    throw const AvatarResolveException(
      'الرابط ما لقيناش عنده صورة (404) — تأكد إن الرابط صحيح.',
    );
  }
  if (res.statusCode >= 400) {
    throw AvatarResolveException(
      'الموقع رفض يعطينا الصورة (${res.statusCode}) — جرّب رابط ثاني.',
    );
  }
  final type = (res.headers['content-type'] ?? '').toLowerCase();
  if (type.startsWith('image/')) {
    if (res.bodyBytes.length > avatarMaxBytes) {
      throw const AvatarResolveException(
        'الصورة كبيرة هلبا (أكثر من 12MB) — اختر صورة أصغر.',
      );
    }
    await _checkDecodable(res.bodyBytes);
    return ResolvedAvatarImage(bytes: res.bodyBytes, directUrl: '$uri');
  }
  if (fromPage) {
    throw const AvatarResolveException(
      'الرابط هذا مش صورة مباشرة — حط رابط صورة أو رابط منشور فيه صورة.',
    );
  }
  // A page: look for its declared image (Pinterest pins land here).
  final og = avatarOgImage(res.body);
  if (og == null) {
    throw AvatarResolveException(
      _isPinterest(uri)
          ? 'ما لقيناش صورة في رابط Pinterest هذا — افتح المنشور وانسخ رابط الصورة نفسها.'
          : 'ما لقيناش صورة في الصفحة هذي — حط رابط الصورة مباشرة.',
    );
  }
  final imageUri = uri.resolve(og);
  if (imageUri.scheme != 'https') {
    throw const AvatarResolveException(
      'صورة الصفحة مش https — ما نقدروش نستخدموها بأمان.',
    );
  }
  return _fetchImage(client, imageUri, fromPage: true);
}

/// Resolves [raw] (direct image or page/Pinterest link) to bytes.
Future<ResolvedAvatarImage> resolveAvatarUrl(
  String raw, {
  http.Client? client,
}) async {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    throw const AvatarResolveException(
      'الرابط مش صحيح — حط رابط يبدأ بـ https://',
    );
  }
  final own = client == null;
  final c = client ?? http.Client();
  try {
    return await _fetchImage(c, uri, fromPage: false);
  } finally {
    if (own) c.close();
  }
}
