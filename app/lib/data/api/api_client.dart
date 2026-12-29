import 'dart:convert';

import 'package:http/http.dart' as http;

/// Thrown for any network or HTTP failure. Callers decide what to show.
class ApiException implements Exception {
  ApiException(
    this.message, {
    this.status,
    this.code,
    this.messageAr,
    this.retryable,
  });
  final String message;
  final int? status;

  /// Structured error fields from the own backend's Mia surface
  /// ({error: {code, message_ar, retryable}}): a stable code and a
  /// user-safe Arabic line. Null for every other source.
  final String? code;
  final String? messageAr;
  final bool? retryable;
  @override
  String toString() =>
      'ApiException($message${status == null ? '' : ', $status'})';
}

/// Small JSON client: one timeout, one error type.
///
/// The default [timeout] stays short (12s) for interactive calls. Calls
/// that hit the own backend on Render Free need much longer: a cold
/// backend takes ~25-60s to wake, so [BackendClient] passes its own
/// longer timeout per call instead of changing the default for everyone.
class ApiClient {
  ApiClient({http.Client? client, this.timeout = const Duration(seconds: 12)})
    : _http = client ?? http.Client();
  final http.Client _http;
  final Duration timeout;

  Future<dynamic> getJson(
    String url, {
    Duration? timeout,
    Map<String, String> headers = const {},
  }) async {
    try {
      final res = await _http
          .get(Uri.parse(url), headers: headers)
          .timeout(timeout ?? this.timeout);
      return _decode(res);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('$e');
    }
  }

  Future<dynamic> postJson(
    String url,
    Map<String, dynamic> body, {
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    try {
      final res = await _http
          .post(
            Uri.parse(url),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              ...headers,
            },
            body: jsonEncode(body),
          )
          .timeout(timeout ?? this.timeout);
      return _decode(res);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('$e');
    }
  }

  dynamic _decode(http.Response res) {
    // Decode UTF-8 explicitly: package:http falls back to latin1 for
    // text answers without a charset, which garbles Arabic.
    final body = utf8.decode(res.bodyBytes, allowMalformed: true);
    if (res.statusCode != 200) {
      throw _exception(res.statusCode, body);
    }
    return jsonDecode(body);
  }

  /// Reads the provider's own error detail out of the body, e.g. OpenAI's
  /// {"error": {"message": ...}} or GoTrue's {"msg": ...}. Truncated: bodies
  /// can be long, and raw provider text is for classification, never shown
  /// verbatim in the UI.
  static ApiException _exception(int status, String body) {
    try {
      final j = jsonDecode(body);
      if (j is Map && j['error'] is Map) {
        final e = j['error'] as Map;
        if (e['code'] is String && e['message_ar'] is String) {
          return ApiException(
            'HTTP $status',
            status: status,
            code: e['code'] as String,
            messageAr: e['message_ar'] as String,
            retryable: e['retryable'] as bool?,
          );
        }
      }
    } catch (_) {}
    return ApiException(_httpError(status, body), status: status);
  }

  static String _httpError(int status, String body) {
    var detail = '';
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final e = j['error'];
        if (e is Map && e['message'] != null) {
          detail = e['message'].toString();
        } else if (e is String) {
          detail = e;
        } else if (j['message'] != null) {
          detail = j['message'].toString();
        } else if (j['msg'] != null) {
          detail = j['msg'].toString();
        } else if (j['error_description'] != null) {
          detail = j['error_description'].toString();
        }
      }
    } catch (_) {}
    detail = detail.trim();
    if (detail.length > 200) detail = '${detail.substring(0, 200)}…';
    return detail.isEmpty ? 'HTTP $status' : 'HTTP $status: $detail';
  }

  /// Raw text fetch (e.g. subtitle files). Same timeout and error type
  /// as [getJson]. Decoded as UTF-8 explicitly: subtitle hosts serve
  /// `text/vtt` with no charset, and package:http's latin1 fallback
  /// garbles every Arabic line.
  Future<String> getText(String url, {Duration? timeout}) async {
    try {
      final res = await _http
          .get(Uri.parse(url))
          .timeout(timeout ?? this.timeout);
      final body = utf8.decode(res.bodyBytes, allowMalformed: true);
      if (res.statusCode != 200) {
        throw _exception(res.statusCode, body);
      }
      return body;
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('$e');
    }
  }
}
