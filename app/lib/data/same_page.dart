import 'supabase/supabase_client.dart';

/// «على نفس الصفحة» phase 1 — data layer.
///
/// Spoiler safety is enforced server-side (migration 0017): predictions
/// only before completion, moment reactions only up to the viewer's
/// position, council only after completion. This client never receives
/// rows past the viewer's boundary, so there is nothing to hide locally.
enum SamePageKind { episode, chapter }

extension SamePageKindWire on SamePageKind {
  String get wire => name;
  String get unitLabel => this == SamePageKind.episode ? 'الحلقة' : 'الفصل';
}

class SamePagePoll {
  const SamePagePoll({
    required this.id,
    required this.question,
    required this.options,
    this.myOption,
    this.revealed = false,
    this.correctOption,
    this.counts = const [],
  });
  final String id;
  final String question;
  final List<String> options;
  final int? myOption;
  final bool revealed;
  final int? correctOption;
  final List<int> counts;

  int get total => counts.fold(0, (a, b) => a + b);
  double share(int i) => total == 0 ? 0 : counts[i] / total;

  static SamePagePoll? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final options = raw['options'];
    if (raw['id'] is! String || options is! List) return null;
    return SamePagePoll(
      id: raw['id'] as String,
      question: '${raw['question'] ?? ''}',
      options: [for (final o in options) '$o'],
      myOption: (raw['my_option'] as num?)?.toInt(),
      revealed: raw['revealed'] == true,
      correctOption: (raw['correct_option'] as num?)?.toInt(),
      counts: [
        for (final c in (raw['counts'] as List? ?? const []))
          (c as num?)?.toInt() ?? 0,
      ],
    );
  }
}

class SamePageReaction {
  const SamePageReaction({
    required this.id,
    required this.username,
    required this.body,
    this.atSeconds,
    this.atPage,
    this.petals = 0,
    this.minePetal = false,
  });
  final String id, username, body;
  final int? atSeconds, atPage, petals;
  final bool minePetal;

  String get atLabel {
    if (atSeconds != null) {
      final m = atSeconds! ~/ 60, s = atSeconds! % 60;
      return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return 'صفحة $atPage';
  }

  static SamePageReaction? fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! String) return null;
    return SamePageReaction(
      id: raw['id'] as String,
      username: '${raw['username'] ?? ''}',
      body: '${raw['body'] ?? ''}',
      atSeconds: (raw['at_seconds'] as num?)?.toInt(),
      atPage: (raw['at_page'] as num?)?.toInt(),
      petals: (raw['petals'] as num?)?.toInt() ?? 0,
      minePetal: raw['mine_petal'] == true,
    );
  }
}

class SamePageCouncilPost {
  const SamePageCouncilPost({
    required this.id,
    required this.username,
    required this.body,
    this.parentId,
    this.mine = false,
  });
  final String id, username, body;
  final String? parentId;
  final bool mine;

  static SamePageCouncilPost? fromJson(Object? raw) {
    if (raw is! Map || raw['id'] is! String) return null;
    return SamePageCouncilPost(
      id: raw['id'] as String,
      username: '${raw['username'] ?? ''}',
      body: '${raw['body'] ?? ''}',
      parentId: raw['parent_id'] as String?,
      mine: raw['mine'] == true,
    );
  }
}

/// What the screen calls; tests inject a fake.
abstract interface class SamePageSource {
  bool get signedIn;
  Future<SamePagePoll?> poll(int mediaId, SamePageKind kind, String number);
  Future<void> predict(String pollId, int option, {String? note});
  Future<List<SamePageReaction>> reactions(
    int mediaId,
    SamePageKind kind,
    String number, {
    int? upToSeconds,
    int? upToPage,
  });
  Future<void> react(
    int mediaId,
    SamePageKind kind,
    String number,
    String body, {
    int? atSeconds,
    int? atPage,
  });
  Future<bool> petal(String reactionId);
  Future<List<SamePageCouncilPost>> council(
    int mediaId,
    SamePageKind kind,
    String number,
  );
  Future<void> councilPost(
    int mediaId,
    SamePageKind kind,
    String number,
    String body, {
    String? parentId,
  });
  Future<int> presence(int mediaId, SamePageKind kind, String number);
}

class SamePageRepository implements SamePageSource {
  SamePageRepository(this._sb);
  final SupabaseClient _sb;
  @override
  bool get signedIn => _sb.signedIn;

  @override
  Future<SamePagePoll?> poll(
    int mediaId,
    SamePageKind kind,
    String number,
  ) async => SamePagePoll.fromJson(
    await _sb.rpc('same_page_poll', {
      'p_media': mediaId,
      'p_kind': kind.wire,
      'p_number': number,
    }),
  );

  @override
  Future<void> predict(String pollId, int option, {String? note}) async {
    await _sb.rpc('same_page_predict', {
      'p_poll': pollId,
      'p_option': option,
      'p_note': note,
    });
  }

  @override
  Future<List<SamePageReaction>> reactions(
    int mediaId,
    SamePageKind kind,
    String number, {
    int? upToSeconds,
    int? upToPage,
  }) async {
    final raw = await _sb.rpc('same_page_reactions_list', {
      'p_media': mediaId,
      'p_kind': kind.wire,
      'p_number': number,
      'p_up_to_seconds': upToSeconds,
      'p_up_to_page': upToPage,
    });
    return [
      for (final r in (raw as List? ?? const [])) ?SamePageReaction.fromJson(r),
    ];
  }

  @override
  Future<void> react(
    int mediaId,
    SamePageKind kind,
    String number,
    String body, {
    int? atSeconds,
    int? atPage,
  }) async {
    await _sb.rpc('same_page_react', {
      'p_media': mediaId,
      'p_kind': kind.wire,
      'p_number': number,
      'p_body': body.trim(),
      'p_at_seconds': atSeconds,
      'p_at_page': atPage,
    });
  }

  @override
  Future<bool> petal(String reactionId) async =>
      await _sb.rpc('same_page_petal', {'p_reaction': reactionId}) == true;

  @override
  Future<List<SamePageCouncilPost>> council(
    int mediaId,
    SamePageKind kind,
    String number,
  ) async {
    final raw = await _sb.rpc('same_page_council_list', {
      'p_media': mediaId,
      'p_kind': kind.wire,
      'p_number': number,
    });
    return [
      for (final r in (raw as List? ?? const []))
        ?SamePageCouncilPost.fromJson(r),
    ];
  }

  @override
  Future<void> councilPost(
    int mediaId,
    SamePageKind kind,
    String number,
    String body, {
    String? parentId,
  }) async {
    await _sb.rpc('same_page_council_post', {
      'p_media': mediaId,
      'p_kind': kind.wire,
      'p_number': number,
      'p_body': body.trim(),
      'p_parent': parentId,
    });
  }

  @override
  Future<int> presence(int mediaId, SamePageKind kind, String number) async =>
      (await _sb.rpc('same_page_presence', {
        'p_media': mediaId,
        'p_kind': kind.wire,
        'p_number': number,
      }) as num?)?.toInt() ??
      0;
}
