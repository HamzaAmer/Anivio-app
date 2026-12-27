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

class SamePageRepository implements SamePageSource, SamePagePhase2Source {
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
  Future<List<T>> _list<T>(String fn, T? Function(Object?) parse) async {
    final raw = await _sb.rpc(fn, const {});
    return [for (final r in (raw as List? ?? const [])) ?parse(r)];
  }

  @override
  Future<List<SamePageCompanion>> companions() =>
      _list('same_page_companions', SamePageCompanion.fromJson);
  @override
  Future<void> inviteCompanion(String u) async =>
      _sb.rpc('same_page_companion_invite', {'p_username': u});
  @override
  Future<void> acceptCompanion(String u) async =>
      _sb.rpc('same_page_companion_accept', {'p_username': u});
  @override
  Future<void> challengeDuel(String u, int m, SamePageKind k, String n) async =>
      _sb.rpc('same_page_duel_challenge', {
        'p_username': u,
        'p_media': m,
        'p_kind': k.wire,
        'p_number': n,
      });
  @override
  Future<List<SamePageLeagueEntry>> league() =>
      _list('same_page_league', SamePageLeagueEntry.fromJson);
  @override
  Future<List<SamePagePremiere>> premieres() =>
      _list('same_page_premieres', SamePagePremiere.fromJson);
  @override
  Future<SamePageStanding> myStanding() async {
    final r = await _sb.rpc('same_page_my_standing', const {});
    if (r is! Map) return const SamePageStanding();
    return SamePageStanding(
      streak: (r['streak'] as num?)?.toInt() ?? 0,
      points: (r['points'] as num?)?.toInt() ?? 0,
      companions: (r['companions'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<SamePagePrivacy> privacy() async => SamePagePrivacy.fromJson(
    await _sb.rpc('same_page_privacy_get', const {}),
  );
  @override
  Future<void> setPrivacy(SamePagePrivacy p) async =>
      _sb.rpc('same_page_privacy_set', {
        'p_share': p.shareProgress,
        'p_accept': p.acceptCompanions,
        'p_replies': p.notifyReplies,
        'p_prediction': p.notifyPrediction,
        'p_premiere': p.notifyPremiere,
      });
  @override
  Future<void> touchActivity() async =>
      _sb.rpc('same_page_touch_activity', const {});
  @override
  Future<SamePagePoll?> ensurePoll(int m, SamePageKind k, String n) async =>
      SamePagePoll.fromJson(
        await _sb.rpc('same_page_ensure_poll', {
          'p_media': m,
          'p_kind': k.wire,
          'p_number': n,
        }),
      );
}

// ------------------------------------------------------------- phase 2
class SamePageCompanion {
  const SamePageCompanion(this.username, {this.accepted = false});
  final String username;
  final bool accepted;
  static SamePageCompanion? fromJson(Object? r) => r is Map
      ? SamePageCompanion(
          '${r['username'] ?? ''}',
          accepted: r['accepted'] == true,
        )
      : null;
}

class SamePageLeagueEntry {
  const SamePageLeagueEntry(this.username, this.points);
  final String username;
  final int points;
  static SamePageLeagueEntry? fromJson(Object? r) => r is Map
      ? SamePageLeagueEntry(
          '${r['username'] ?? ''}',
          (r['points'] as num?)?.toInt() ?? 0,
        )
      : null;
}

class SamePagePremiere {
  const SamePagePremiere(this.title, this.at);
  final String title;
  final DateTime? at;
  static SamePagePremiere? fromJson(Object? r) => r is Map
      ? SamePagePremiere(
          '${r['title'] ?? ''}',
          DateTime.tryParse('${r['premiere_at'] ?? ''}'),
        )
      : null;
}

class SamePageStanding {
  const SamePageStanding({
    this.streak = 0,
    this.points = 0,
    this.companions = 0,
  });
  final int streak, points, companions;
}

class SamePagePrivacy {
  const SamePagePrivacy({
    this.shareProgress = false,
    this.acceptCompanions = true,
    this.notifyReplies = true,
    this.notifyPrediction = true,
    this.notifyPremiere = true,
  });
  final bool shareProgress, acceptCompanions, notifyReplies;
  final bool notifyPrediction, notifyPremiere;
  SamePagePrivacy copyWith({
    bool? shareProgress,
    bool? acceptCompanions,
    bool? notifyReplies,
    bool? notifyPrediction,
    bool? notifyPremiere,
  }) => SamePagePrivacy(
    shareProgress: shareProgress ?? this.shareProgress,
    acceptCompanions: acceptCompanions ?? this.acceptCompanions,
    notifyReplies: notifyReplies ?? this.notifyReplies,
    notifyPrediction: notifyPrediction ?? this.notifyPrediction,
    notifyPremiere: notifyPremiere ?? this.notifyPremiere,
  );
  static SamePagePrivacy fromJson(Object? r) => r is Map
      ? SamePagePrivacy(
          shareProgress: r['share_progress'] == true,
          acceptCompanions: r['accept_companions'] != false,
          notifyReplies: r['notify_replies'] != false,
          notifyPrediction: r['notify_prediction'] != false,
          notifyPremiere: r['notify_premiere'] != false,
        )
      : const SamePagePrivacy();
}

abstract interface class SamePagePhase2Source {
  bool get signedIn;
  Future<List<SamePageCompanion>> companions();
  Future<void> inviteCompanion(String username);
  Future<void> acceptCompanion(String username);
  Future<void> challengeDuel(
    String username,
    int mediaId,
    SamePageKind kind,
    String number,
  );
  Future<List<SamePageLeagueEntry>> league();
  Future<List<SamePagePremiere>> premieres();
  Future<SamePageStanding> myStanding();
  Future<SamePagePrivacy> privacy();
  Future<void> setPrivacy(SamePagePrivacy p);
  Future<void> touchActivity();
  Future<SamePagePoll?> ensurePoll(
    int mediaId,
    SamePageKind kind,
    String number,
  );
}
