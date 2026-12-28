// Mia — Anivio's specialized assistant, wired to the own backend.
//
// The model key lives server-side only; the app never sees a provider
// name, model name or key. Identity is the Supabase session JWT sent as
// a Bearer token — the client never sends a user_id (the backend takes
// identity from the verified token only). Signed out, Mia runs in the
// backend's limited guest mode: general/search questions only, no
// personal context, no writes.
//
// Progress: the backend contract still takes a transitional snapshot
// (max 100 works, miaProgressSnapshotLimit) until it reads
// library/progress server-side from
// Supabase. The snapshot is the user's OWN progress hint for the
// spoiler cap; it is sent only when signed in, and library membership
// never implies watched (in_library is separate from last_completed).
import 'api/api_client.dart';
import 'assistant_name.dart' show assistantNameInline;
import 'api/backend_client.dart';
import 'mia_preferences.dart' show MiaResponseStyle;

/// One work card in a Mia reply. Tapping opens the work's details.
class MiaCard {
  const MiaCard({
    required this.workId,
    required this.medium,
    required this.titleEn,
    this.coverUrl,
    this.subtitleAr,
  });
  final String workId;

  /// 'anime' | 'manga' | 'manhwa'
  final String medium;
  final String titleEn;
  final String? coverUrl;
  final String? subtitleAr;

  bool get manga => medium != 'anime';

  Map<String, dynamic> toJson() => {
    'work_id': workId,
    'medium': medium,
    'title_en': titleEn,
    'cover_url': coverUrl,
    'subtitle_ar': subtitleAr,
  };
  int? get mediaId => int.tryParse(workId);

  static MiaCard? fromJson(dynamic j) {
    if (j is! Map) return null;
    final id = j['work_id']?.toString() ?? '';
    final title = j['title_en']?.toString() ?? '';
    if (id.isEmpty || title.isEmpty) return null;
    return MiaCard(
      workId: id,
      medium: j['medium']?.toString() ?? 'anime',
      titleEn: title,
      coverUrl: (j['cover_url'] as String?)?.trim().isEmpty ?? true
          ? null
          : j['cover_url'] as String,
      subtitleAr: j['subtitle_ar'] as String?,
    );
  }
}

/// One suggested action in a Mia reply (login, open, write, reveal…).
class MiaAction {
  const MiaAction({
    required this.kind,
    required this.labelAr,
    this.workId,
    this.medium,
    this.position,
    this.requiresConfirmation = false,
    this.confirmationToken,
    this.undoToken,
  });
  final String kind;
  final String labelAr;
  final String? workId;
  final String? medium;
  final num? position;
  final bool requiresConfirmation;
  final String? confirmationToken;
  final String? undoToken;

  bool get isWrite => kind == 'add_to_library' || kind == 'update_progress';

  // Confirmation/undo tokens are never persisted.
  Map<String, dynamic> toJson() => {
    'kind': kind,
    'label_ar': labelAr,
    'work_id': workId,
    'medium': medium,
    'position': position,
    'requires_confirmation': requiresConfirmation,
  };

  static MiaAction? fromJson(dynamic j) {
    if (j is! Map) return null;
    final kind = j['kind']?.toString() ?? '';
    if (kind.isEmpty) return null;
    return MiaAction(
      kind: kind,
      labelAr: j['label_ar']?.toString() ?? '',
      workId: j['work_id']?.toString(),
      medium: j['medium']?.toString(),
      position: j['position'] as num?,
      requiresConfirmation: j['requires_confirmation'] == true,
      confirmationToken: j['confirmation_token'] as String?,
      undoToken: j['undo_token'] as String?,
    );
  }
}

/// Spoiler-guard state the backend applied to one answer.
class MiaSpoiler {
  const MiaSpoiler({
    required this.state,
    this.medium,
    this.cap,
    this.effectiveCap,
    this.needsProgress = false,
  });
  final String state;
  final String? medium;
  final num? cap;
  final num? effectiveCap;
  final bool needsProgress;

  bool get protected => state == 'protected';
  bool get askFirst => needsProgress || state == 'needs_progress';
  bool get guestUnprotected => state == 'guest_unprotected';
  bool get revealConfirmed => state == 'reveal_confirmed';

  Map<String, dynamic> toJson() => {
    'state': state,
    'medium': medium,
    'cap': cap,
    'effective_cap': effectiveCap,
    'needs_progress': needsProgress,
  };

  static MiaSpoiler fromJson(dynamic j) {
    if (j is! Map) return const MiaSpoiler(state: 'not_applicable');
    return MiaSpoiler(
      state: j['state']?.toString() ?? 'not_applicable',
      medium: j['medium']?.toString(),
      cap: j['cap'] as num?,
      effectiveCap: j['effective_cap'] as num?,
      needsProgress: j['needs_progress'] == true,
    );
  }
}

class MiaReply {
  const MiaReply({
    required this.conversationId,
    required this.text,
    this.cards = const [],
    this.actions = const [],
    this.spoiler = const MiaSpoiler(state: 'not_applicable'),
    this.needsConfirmation = false,
    this.guest = false,
  });
  final String conversationId;
  final String text;
  final List<MiaCard> cards;
  final List<MiaAction> actions;
  final MiaSpoiler spoiler;
  final bool needsConfirmation;
  final bool guest;

  Map<String, dynamic> toJson() => {
    'conversation_id': conversationId,
    'reply_text': text,
    'cards': [for (final c in cards) c.toJson()],
    'actions': [for (final a in actions) a.toJson()],
    'spoiler_state': spoiler.toJson(),
    'needs_confirmation': needsConfirmation,
    'guest': guest,
  };

  static MiaReply fromJson(Map<String, dynamic> j) => MiaReply(
    conversationId: j['conversation_id']?.toString() ?? '',
    text: (j['reply_text']?.toString() ?? '').trim(),
    cards: [
      for (final c in (j['cards'] as List? ?? const [])) ?MiaCard.fromJson(c),
    ],
    actions: [
      for (final a in (j['actions'] as List? ?? const []))
        ?MiaAction.fromJson(a),
    ],
    spoiler: MiaSpoiler.fromJson(j['spoiler_state']),
    needsConfirmation: j['needs_confirmation'] == true,
    guest: j['guest'] == true,
  );
}

/// Backend contract cap for the transitional progress snapshot
/// (schemas.py MAX_PROGRESS_SNAPSHOT). Raised 20 -> 100: the payload
/// stays ~15KB, and the backend resolves titles in 50-id pages.
/// The discussed work still rides first, so it is never the one cut.
/// Deploy order matters: a backend still capped at 20 rejects a
/// >20 snapshot with a validation error, so the backend change must
/// be live before an app build that can send more than 20.
const int miaProgressSnapshotLimit = 100;

/// Transitional progress hint for one work (see file header).
class MiaProgress {
  const MiaProgress({
    required this.workId,
    required this.medium,
    this.lastCompleted,
    this.lastStarted,
    this.inLibrary = false,
  });
  final String workId;
  final String medium;
  final num? lastCompleted;
  final num? lastStarted;
  final bool inLibrary;

  Map<String, dynamic> toJson() => {
    'work_id': workId,
    'medium': medium,
    'last_completed': lastCompleted,
    'last_started': lastStarted,
    'in_library': inLibrary,
  };
}

/// A per-answer spoiler reveal the user explicitly confirmed. Valid for
/// exactly one answer, one work, one medium — never a standing setting.
class MiaReveal {
  const MiaReveal({
    required this.workId,
    required this.medium,
    required this.upTo,
  });
  final String workId;
  final String medium;
  final num upTo;

  Map<String, dynamic> toJson() => {
    'work_id': workId,
    'medium': medium,
    'up_to': upTo,
    'confirmed': true,
  };
}

/// The work a story question is about, when the client knows it (a
/// library title named in the message, or the last card discussed).
class MiaScreenContext {
  const MiaScreenContext({
    required this.workId,
    required this.medium,
    required this.titleEn,
  });
  final String workId;
  final String medium;
  final String titleEn;

  Map<String, dynamic> toJson() => {
    'work_id': workId,
    'medium': medium,
    'title_en': titleEn,
  };

  static MiaScreenContext? fromJson(dynamic j) {
    if (j is! Map) return null;
    final id = '${j['work_id'] ?? ''}';
    if (id.isEmpty) return null;
    return MiaScreenContext(
      workId: id,
      medium: '${j['medium'] ?? 'anime'}',
      titleEn: '${j['title_en'] ?? ''}',
    );
  }
}

/// Result of confirming (or undoing) a proposed write action.
class MiaConfirmResult {
  const MiaConfirmResult({
    required this.status,
    required this.executed,
    this.kind,
    this.undoToken,
  });
  final String status;

  /// False while the backend's write executor is not live yet: the
  /// token lifecycle is real, and the app applies the change locally
  /// (library/progress are on-device first) so the user sees it.
  final bool executed;
  final String? kind;
  final String? undoToken;

  static MiaConfirmResult fromJson(Map<String, dynamic> j) => MiaConfirmResult(
    status: j['status']?.toString() ?? '',
    executed: j['executed'] == true,
    kind: j['kind']?.toString(),
    undoToken: j['undo_token'] as String?,
  );
}

/// Plain-Arabic failure for the UI. Raw codes/status/provider text are
/// never shown; [messageAr] is either the backend's own Arabic message
/// or a local honest line for transport failures.
class MiaFailure implements Exception {
  const MiaFailure(this.messageAr, {this.code, this.retryable = true});
  final String messageAr;
  final String? code;
  final bool retryable;
  @override
  String toString() => 'MiaFailure($code)';
}

/// Classifies the message so the backend can gate guest/personal/story
/// correctly. The backend's scope guard still decides what is in scope;
/// this only picks the contract's intent field.
String miaIntentFor(String message) {
  final m = message.trim();
  bool has(List<String> words) => words.any(m.contains);
  // Title request first: «نبي مانهوا البداية بعد النهاية» contains
  // «النهاية» but asks for the work card, never a story answer.
  final lower = m.toLowerCase();
  final titleRequest =
      (has([
            'نبي',
            'نبغي',
            'ابغى',
            'أبغى',
            'جيب',
            'هات',
            'اعرض',
            'افتح',
            'عطني',
            'وريني',
          ]) &&
          has([
            'مانهوا',
            'مانجا',
            'أنمي',
            'انمي',
            'anime',
            'manga',
            'manhwa',
          ])) ||
      lower == 'tbate' ||
      lower.contains('نبي tbate') ||
      lower.contains('مانهوا tbate');
  if (titleRequest &&
      !has(['شن صار', 'ماذا حدث', 'ملخص', 'أحداث', 'احداث', 'حرق', 'سبويلر'])) {
    return 'search';
  }
  if (has([
        'ضيف',
        'أضف',
        'اضف',
        'زيد',
        'حط',
        'احذف',
        'شيل',
        'علّم',
        'علم',
        'سجّل إني',
        'سجل اني',
        'خلصت الحلقة',
        'كملت الحلقة',
        'أنهيت',
      ]) &&
      has(['قائمت', 'مكتبت', 'المشاهدة لاحقاً', 'لاحقا', 'الحلقة', 'الفصل'])) {
    return 'write_action';
  }
  if (has([
    'مكتبتي',
    'قائمتي',
    'وين وصلت',
    'وين وقفت',
    'آخر شي شاهدت',
    'اخر شي شاهدت',
    'شن شاهدت',
    'شن قريت',
    'تقدمي',
    'إحصائياتي',
    'احصائياتي',
    'أكمل من وين',
    'اكمل من وين',
    'شن نكمل',
  ])) {
    return 'personal';
  }
  if (has([
    'شن صار',
    'شو صار',
    'ماذا حدث',
    'شن يصير',
    'أحداث',
    'احداث',
    'ملخص',
    'لخّص',
    'لخص',
    'نهاية',
    'يموت',
    'مات ',
    'شخصية',
    'من هو',
    'من هي',
    'شن قصة',
    'قصة الحلقة',
    'قصة الفصل',
    'اكشف الحرق',
    'حرق',
    'سبويلر',
  ])) {
    return 'story';
  }
  if (has([
    'رشح',
    'رشّح',
    'ابحث',
    'دور لي',
    'يشبه',
    'مشابه',
    'أعمال',
    'اعمال',
    'أنمي قصير',
    'انمي قصير',
    'شن نشاهد',
    'شن نقرأ',
    'اقترح',
    'ترشيح',
  ])) {
    return 'search';
  }
  return 'general';
}

/// The episode/chapter number in a reveal request («اكشف الحرق لعند
/// الحلقة 60»), or null when the message names none.
num? miaRevealUpTo(String message) {
  final m = RegExp(
    r'(?:الحلقة|الفصل|حلقة|فصل|ep(?:isode)?\.?|ch(?:apter)?\.?)\s*(\d+(?:\.\d+)?)',
    caseSensitive: false,
  ).firstMatch(message);
  if (m != null) return num.tryParse(m.group(1)!);
  final any = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(message);
  return any == null ? null : num.tryParse(any.group(1)!);
}

/// True when [title] appears in [text] as a whole phrase, bounded
/// by non-word characters — «Naruto» must not match inside
/// «Narutopia», and a one-letter title matches nothing. Case and
/// surrounding punctuation are ignored; the words themselves must
/// be exact.
bool miaTitleMentioned(String text, String title) {
  final t = title.trim().toLowerCase();
  if (t.length < 2) return false;
  final hay = text.toLowerCase();
  var from = 0;
  while (true) {
    final at = hay.indexOf(t, from);
    if (at < 0) return false;
    final beforeOk =
        at == 0 ||
        !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(hay[at - 1]);
    final end = at + t.length;
    final afterOk =
        end >= hay.length ||
        !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(hay[end]);
    if (beforeOk && afterOk) return true;
    from = at + 1;
  }
}

bool miaAsksReveal(String message) =>
    message.contains('اكشف الحرق') ||
    message.contains('اكشفلي الحرق') ||
    message.contains('عادي احرق') ||
    message.contains('احرق عليّ') ||
    message.contains('احرق علي');

/// Talks to /ai/* on the own backend. [tokenProvider] returns a valid
/// Supabase access token or null for guest mode; [progressProvider]
/// returns the transitional snapshot (signed-in only).
class MiaRepository {
  MiaRepository(
    this._backend, {
    required this._tokenProvider,
    required this._signedIn,
    this._progressProvider,
  });

  final BackendClient _backend;
  final Future<String?> Function() _tokenProvider;
  final bool Function() _signedIn;
  final Future<List<MiaProgress>> Function()? _progressProvider;

  bool get signedIn => _signedIn();

  /// [style], [useLibrary] and [allowReveal] are the user's Mia
  /// settings and take effect here, not just in the sheet:
  ///   * style appends its instruction to model-bound messages
  ///     (general/story) and rides as `response_style`; deterministic
  ///     search/personal/write paths keep the clean message so title
  ///     search and discovery parsing are never polluted;
  ///   * useLibrary false never pulls the progress snapshot (an
  ///     explicit [progressOverride] the user just stated for one
  ///     answer still rides — that is consent, not library reading);
  ///   * allowReveal false drops any reveal, so it is never sent.
  Future<MiaReply> chat(
    String message, {
    String? conversationId,
    String? intent,
    MiaScreenContext? screenContext,
    MiaReveal? reveal,
    List<MiaProgress>? progressOverride,
    MiaResponseStyle? style,
    bool? useLibrary,
    bool? allowReveal,
  }) async {
    // The backend resolves works by positive AniList id only:
    // synthetic/Jikan negative ids never ride the snapshot,
    // screen context, or a spoiler reveal.
    bool aniListWork(String workId) => (int.tryParse(workId) ?? 0) > 0;
    if (screenContext != null && !aniListWork(screenContext.workId)) {
      screenContext = null;
    }
    if (reveal != null && !aniListWork(reveal.workId)) reveal = null;
    if (progressOverride != null) {
      progressOverride = [
        for (final p in progressOverride)
          if (aniListWork(p.workId)) p,
      ];
    }
    final resolvedIntent = intent ?? miaIntentFor(message);
    final token = _signedIn() ? await _tokenProvider() : null;
    var progress = const <MiaProgress>[];
    if (token != null) {
      progress =
          progressOverride ??
          (useLibrary == false
              ? const <MiaProgress>[]
              : await (_progressProvider?.call() ??
                    Future.value(const <MiaProgress>[])));
    }
    final modelBound = resolvedIntent == 'general' || resolvedIntent == 'story';
    final sentMessage = style != null && modelBound
        ? '$message\n\n${style.instructionAr}'
        : message;
    // The discussed work's cap must never be the one cut by the
    // backend's snapshot limit: it rides first.
    progress = [
      for (final p in progress)
        if (aniListWork(p.workId)) p,
    ];
    final orderedProgress = screenContext == null
        ? progress
        : [
            for (final p in progress)
              if (p.workId == screenContext.workId) p,
            for (final p in progress)
              if (p.workId != screenContext.workId) p,
          ];
    final body = <String, dynamic>{
      'message': sentMessage,
      if (conversationId != null && conversationId.isNotEmpty)
        'conversation_id': conversationId,
      'intent': resolvedIntent,
      if (screenContext != null) 'screen_context': screenContext.toJson(),
      if (progress.isNotEmpty)
        'progress': [
          for (final p in orderedProgress.take(miaProgressSnapshotLimit))
            p.toJson(),
        ],
      if (reveal != null && allowReveal != false) 'reveal': reveal.toJson(),
      'response_style': ?style?.wire,
      'use_library': ?useLibrary,
      'allow_reveal': ?allowReveal,
    };
    try {
      final j = await _backend.miaChat(body, accessToken: token);
      final reply = MiaReply.fromJson(j);
      if (reply.text.isEmpty && reply.cards.isEmpty) {
        throw MiaFailure('$assistantNameInline ما ردّتش توا. حاول مرة ثانية.');
      }
      return reply;
    } on MiaFailure {
      rethrow;
    } catch (e) {
      throw miaFailureFrom(e);
    }
  }

  /// Confirms a proposed write (or undoes one with its undo token).
  Future<MiaConfirmResult> confirmAction(String token) async {
    final access = _signedIn() ? await _tokenProvider() : null;
    try {
      final j = await _backend.miaConfirmAction(token, accessToken: access);
      return MiaConfirmResult.fromJson(j);
    } catch (e) {
      throw miaFailureFrom(e);
    }
  }
}

/// Maps any transport/backend failure to a plain Arabic line. The
/// backend's own message_ar wins when present (it is already user-safe
/// and provider-free); raw text never reaches the UI.
MiaFailure miaFailureFrom(Object e) {
  if (e is MiaFailure) return e;
  if (e is ApiException) {
    if (e.messageAr != null && e.messageAr!.isNotEmpty) {
      return MiaFailure(
        e.messageAr!,
        code: e.code,
        retryable: e.retryable ?? true,
      );
    }
    final lower = e.message.toLowerCase();
    if (lower.contains('socketexception') ||
        lower.contains('timeoutexception') ||
        lower.contains('clientexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection closed') ||
        lower.contains('connection refused') ||
        lower.contains('network is unreachable')) {
      return const MiaFailure(
        'ما فيش اتصال توا. تأكد من النت وحاول مرة ثانية.',
        code: 'offline',
      );
    }
    if (e.status == 429) {
      return const MiaFailure(
        'طلبات هلبا في وقت قصير. استنى شوية وحاول مرة ثانية.',
        code: 'rate_limited',
      );
    }
    if (e.status == 401 || e.status == 403) {
      return const MiaFailure(
        'جلستك انتهت. سجّل دخولك من جديد وجرّب.',
        code: 'auth_invalid',
        retryable: false,
      );
    }
  }
  if (e is StateError) {
    return MiaFailure(
      '$assistantNameInline مش متاحة في هذا الإصدار توا.',
      code: 'not_configured',
      retryable: false,
    );
  }
  return MiaFailure('تعذّر الوصول ل$assistantNameInline توا. حاول مرة ثانية.');
}
