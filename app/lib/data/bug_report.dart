// Bug reports («زر إبلاغ»): the form's data, validation, consent-gated
// technical context, and delivery to Supabase (table `bug_reports`,
// migration 0008) with an honest on-device queue when delivery is not
// possible yet — table not applied, offline, or signed out. A queued
// report is never reported to the user as sent.
//
// Design link to Mia (not implemented here): when a report is confirmed
// real, its row's status becomes 'verified'; that verified state is the
// future hook for widening the reporter's Mia usage limit. Nothing in
// this file grants or reads any reward.
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:shared_preferences/shared_preferences.dart';

import 'supabase/supabase_client.dart';

/// The app version shown in About and (only with consent) attached to a
/// bug report. Keep in sync with `version:` in app/pubspec.yaml — there
/// is no package_info dependency to read it at runtime.
const String anivioAppVersion = String.fromEnvironment(
  'ANIVIO_APP_VERSION',
  defaultValue: '0.1.4',
);
const String anivioBuildNumber = String.fromEnvironment(
  'ANIVIO_BUILD_NUMBER',
  defaultValue: '16',
);

/// What the report is about; [code] is what the database stores.
enum BugCategory {
  playback('playback', 'التشغيل والترجمة'),
  reader('reader', 'القراءة والفصول'),
  account('account', 'الحساب والمزامنة'),
  library('library', 'المكتبة والتنزيلات'),
  community('community', 'المجتمع'),
  other('other', 'شي ثاني');

  const BugCategory(this.code, this.label);
  final String code;
  final String label;

  static BugCategory fromCode(String? code) =>
      values.firstWhere((c) => c.code == code, orElse: () => BugCategory.other);
}

/// One report as the user wrote it, before delivery.
class BugReportDraft {
  const BugReportDraft({
    required this.title,
    required this.description,
    required this.category,
    required this.includeTechContext,
    this.screenContext,
  });

  final String title;
  final String description;
  final BugCategory category;

  /// Explicit consent: technical context is attached only when true.
  final bool includeTechContext;

  /// Where the report was opened from (e.g. 'المزيد', a work title),
  /// when the caller knows. Part of the consented context only.
  final String? screenContext;

  /// A plain Arabic reason the form cannot be sent yet, or null.
  String? validate() {
    if (title.trim().length < 4) {
      return 'اكتب عنوان قصير يوضّح الخطأ (٤ حروف على الأقل).';
    }
    if (title.trim().length > 120) {
      return 'العنوان طويل هلبا، اختصره شوية.';
    }
    if (description.trim().length < 10) {
      return 'اشرح شن صار بالتفصيل شوية (١٠ حروف على الأقل) عشان نقدروا نصلّحوه.';
    }
    if (description.trim().length > 4000) {
      return 'الشرح طويل هلبا، اختصره شوية.';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'title': title.trim(),
    'description': description.trim(),
    'category': category.code,
    'include_tech_context': includeTechContext,
    if (screenContext != null) 'screen_context': screenContext,
  };

  static BugReportDraft? fromJson(Object? j) {
    if (j is! Map) return null;
    final title = j['title'], description = j['description'];
    if (title is! String || description is! String) return null;
    return BugReportDraft(
      title: title,
      description: description,
      category: BugCategory.fromCode(j['category'] as String?),
      includeTechContext: j['include_tech_context'] == true,
      screenContext: j['screen_context'] as String?,
    );
  }
}

/// The minimal technical context attached only with explicit consent:
/// app version, the screen the report came from, and the platform/OS.
/// No device identifiers, no account email, no device model (reading the
/// model would need a new native dependency; the OS version is what
/// actually helps reproduce).
Map<String, dynamic> bugReportTechContext(String? screenContext) {
  String platform;
  try {
    platform = '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
  } catch (_) {
    platform = 'unknown';
  }
  return {
    'app_version': '$anivioAppVersion+$anivioBuildNumber',
    if (screenContext != null && screenContext.isNotEmpty)
      'screen': screenContext,
    'platform': platform,
  };
}

/// Where a report row goes; tests inject a fake.
abstract interface class BugReportSink {
  bool get signedIn;
  String get me;
  Future<void> insert(Map<String, dynamic> row);
}

/// Delivery through the app's Supabase client; RLS (0008) allows a
/// signed-in user to insert and read only their own reports.
class SupabaseBugReportSink implements BugReportSink {
  SupabaseBugReportSink(this._sb);
  final SupabaseClient _sb;
  @override
  bool get signedIn => _sb.signedIn;
  @override
  String get me => _sb.session?.userId ?? '';
  @override
  Future<void> insert(Map<String, dynamic> row) =>
      _sb.insert('bug_reports', row);
}

/// What actually happened to a submitted report — the screen words each
/// one honestly; only [sent] means the server has it.
enum BugReportOutcome {
  sent,

  /// Saved on this device only (offline, or the table is not applied
  /// yet); retried when the report screen opens again.
  queued,

  /// Saved on this device only because nobody is signed in; RLS needs
  /// an account, so it can only go out after sign-in.
  queuedNeedsSignIn,
}

class BugReportService {
  BugReportService(
    this._sink, {
    Map<String, dynamic> Function(String? screenContext)? techContext,
  }) : _techContext = techContext ?? bugReportTechContext;

  final BugReportSink _sink;
  final Map<String, dynamic> Function(String?) _techContext;

  String get _queueKey =>
      _sink.signedIn ? 'u_${_sink.me}_bug_report_queue_v1' : _guestQueueKey;

  Map<String, dynamic> _row(BugReportDraft draft) => {
    'user_id': _sink.me,
    'title': draft.title.trim(),
    'description': draft.description.trim(),
    'category': draft.category.code,
    // status stays the database default ('new'); 'verified' is set
    // later by review and is the future Mia-limit reward hook.
    if (draft.includeTechContext)
      'tech_context': _techContext(draft.screenContext),
  };

  Future<BugReportOutcome> submit(BugReportDraft draft) async {
    final key = _queueKey;
    if (!_sink.signedIn) {
      await _enqueue(draft, key: key);
      return BugReportOutcome.queuedNeedsSignIn;
    }
    try {
      await _sink.insert(_row(draft));
      return BugReportOutcome.sent;
    } catch (_) {
      // Offline, or migration 0008 not applied yet: keep the report on
      // the device and say so — never claim it was sent.
      await _enqueue(draft, key: key);
      return BugReportOutcome.queued;
    }
  }

  /// Retries queued reports; returns how many reached the server.
  /// Anything still failing stays queued.
  static const _guestQueueKey = 'guest_bug_report_queue_v1';

  Future<int> flushQueue() async {
    if (!_sink.signedIn) return 0;
    final key = _queueKey;
    // Reports written signed-out live in the guest queue; signing
    // in adopts them (the form promises delivery after sign-in),
    // so both queues drain under the signed-in account.
    final queued = [
      ...await _readQueue(key: key),
      if (key != _guestQueueKey) ...await _readQueue(key: _guestQueueKey),
    ];
    if (queued.isEmpty) return 0;
    final remaining = <BugReportDraft>[];
    var sent = 0;
    for (final draft in queued) {
      if (key != _queueKey || !_sink.signedIn) {
        remaining.add(draft);
        continue;
      }
      try {
        await _sink.insert(_row(draft));
        sent++;
      } catch (_) {
        remaining.add(draft);
      }
    }
    await _writeQueue(remaining, key: key);
    if (key != _guestQueueKey) {
      await _writeQueue(const [], key: _guestQueueKey);
    }
    return sent;
  }

  Future<int> queuedCount() async => (await _readQueue()).length;

  Future<void> _enqueue(BugReportDraft draft, {required String key}) async {
    final queued = await _readQueue(key: key);
    queued.add(draft);
    await _writeQueue(queued, key: key);
  }

  Future<List<BugReportDraft>> _readQueue({String? key}) async {
    key ??= _queueKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getStringList(key) ?? const [];
      return [for (final s in raw) ?BugReportDraft.fromJson(jsonDecode(s))];
    } catch (_) {
      return [];
    }
  }

  Future<void> _writeQueue(List<BugReportDraft> queued, {String? key}) async {
    key ??= _queueKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, [
        for (final d in queued) jsonEncode(d.toJson()),
      ]);
    } catch (_) {}
  }
}
