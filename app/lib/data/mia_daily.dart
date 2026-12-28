/// باب ميا اليومي — Mia's Daily Door.
///
/// Approved preview `anivio-mia-daily-preview`: a small Home strip
/// under the greeting plus a red dot on floating Mia while today's
/// door is unopened (no new tab). Seven weekday doors, content only
/// from the user's own library/progress (spoiler ceiling = last
/// watched episode / read chapter, opinion & memory questions with
/// no wrong answer, never plot beyond progress). Petals and the
/// door streak are server-owned (migration 0020, prepared locally,
/// not applied): kind `mia_door`, one completion per Tripoli day,
/// one protected rest day per week, title «فاتح أبواب الفجر» at 14 door
/// days. When the RPCs are missing the client shows an honest
/// unavailable state — never invented petals or streak.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import 'account_scope.dart';
import 'assistant_name.dart' show assistantNameInline, withAssistantName;
import 'app_state.dart' show supabase;
import 'history_store.dart' show historyStore;
import 'models.dart' show Media;
import 'my_list.dart' show ListEntry, myList;
import 'prefs.dart' show Prefs;
import 'rewards.dart' show RewardsRepository, rewardsToast;

enum MiaDoorKind {
  watchNight,
  chapter,
  memory,
  challenge,
  prediction,
  pick,
  versus,
}

class MiaDoorSpec {
  const MiaDoorSpec({
    required this.weekday,
    required this.kind,
    required this.weekdayName,
    required this.title,
    required this.petals,
    required this.durationLabel,
    required this.cta,
    required this.description,
  });

  /// DateTime.weekday (Mon=1 … Sun=7).
  final int weekday;
  final MiaDoorKind kind;
  final String weekdayName;
  final String title;
  final int petals;
  final String durationLabel;
  final String cta;
  final String description;

  String get displayTitle => withAssistantName(title);
  String get displayCta => withAssistantName(cta);
  String get displayDescription => withAssistantName(description);

  String get kindKey => switch (kind) {
    MiaDoorKind.watchNight => 'watch_night',
    MiaDoorKind.chapter => 'chapter',
    MiaDoorKind.memory => 'memory',
    MiaDoorKind.challenge => 'challenge',
    MiaDoorKind.prediction => 'prediction',
    MiaDoorKind.pick => 'pick',
    MiaDoorKind.versus => 'versus',
  };
}

/// The seven doors, Saturday first (preview order). Copy is the
/// preview's, verbatim.
const List<MiaDoorSpec> miaDoorWeekSpecs = [
  MiaDoorSpec(
    weekday: DateTime.saturday,
    kind: MiaDoorKind.watchNight,
    weekdayName: 'السبت',
    title: 'ليلة مشاهدة',
    petals: 10,
    durationLabel: '٤٥د',
    cta: 'ابدأ الليلة',
    description: 'الويكند للمشاهدة الطويلة: ميا تجهز لك حلقتين ورا بعض من عملك الحالي، بلا ما تدور',
  ),
  MiaDoorSpec(
    weekday: DateTime.sunday,
    kind: MiaDoorKind.chapter,
    weekdayName: 'الأحد',
    title: 'فصل على ميا',
    petals: 5,
    durationLabel: '١٠د',
    cta: 'اقرأ الفصل',
    description: 'يوم القراءة: فصل واحد من مانغا أو مانهوا في مكتبتك، تكمله ميا معاك وتسألك عنه بكرة',
  ),
  MiaDoorSpec(
    weekday: DateTime.monday,
    kind: MiaDoorKind.memory,
    weekdayName: 'الاثنين',
    title: 'سؤال من ذاكرتك',
    petals: 5,
    durationLabel: '<دقيقة',
    cta: 'جاوب ميا',
    description:
        'سؤال رأي أو ذاكرة من عمل تتابعه، بحدود تقدمك. بلا إجابة غلط وبلا حرق',
  ),
  MiaDoorSpec(
    weekday: DateTime.tuesday,
    kind: MiaDoorKind.challenge,
    weekdayName: 'الثلاثاء',
    title: 'تحدي خفيف',
    petals: 8,
    durationLabel: '٢٤د',
    cta: 'اقبل التحدي',
    description: 'هدف صغير واحد: حلقة، فصل، أو تضيف عمل لقائمتك. يخلص اليوم وينحسب على طول',
  ),
  MiaDoorSpec(
    weekday: DateTime.wednesday,
    kind: MiaDoorKind.prediction,
    weekdayName: 'الأربعاء',
    title: 'توقّع الجاي',
    petals: 5,
    durationLabel: '<دقيقة',
    cta: 'سجّل توقعك',
    description: 'قبل حلقة الأسبوع، ميا تسألك شن تتوقع يصير. توقعك ينتظر معاك، والنتيجة تنعرض بعد الحلقة',
  ),
  MiaDoorSpec(
    weekday: DateTime.thursday,
    kind: MiaDoorKind.pick,
    weekdayName: 'الخميس',
    title: 'اختيار ميا لك',
    petals: 5,
    durationLabel: '٥د',
    cta: 'شوف اختيارها',
    description: 'عمل واحد جديد ترشحه ميا على ذوقك وتشرح علاش في سطرين، بترجمة عربية جاهزة',
  ),
  MiaDoorSpec(
    weekday: DateTime.friday,
    kind: MiaDoorKind.versus,
    weekdayName: 'الجمعة',
    title: 'مواجهة الشخصيتين',
    petals: 5,
    durationLabel: '<دقيقة',
    cta: 'صوّت توّا',
    description:
        'تصويت سريع بين شخصيتين من أعمالك، والنتيجة تنعرض في المجتمع ثاني يوم',
  ),
];

MiaDoorSpec miaDoorSpecForWeekday(int weekday) =>
    miaDoorWeekSpecs.firstWhere((s) => s.weekday == weekday);

MiaDoorSpec miaDoorSpecForDate(DateTime date) =>
    miaDoorSpecForWeekday(date.weekday);

String miaDoorDateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

int _seedFor(DateTime date, int salt) =>
    (date.year * 372 + date.month * 31 + date.day) * 7 + salt;

/// Deterministic-by-date work pick from the user's own list:
/// current (watching/reading) first, then planned/on-hold/completed;
/// dropped never. [manga] filters the medium when given.
ListEntry? pickDoorWork(
  List<ListEntry> entries,
  DateTime date, {
  bool? manga,
  int salt = 0,
  Set<int> excludeIds = const {},
}) {
  bool usable(ListEntry e) =>
      e.status != 'dropped' &&
      !excludeIds.contains(e.id) &&
      (manga == null || e.manga == manga);
  List<ListEntry> pool(bool Function(ListEntry) test) {
    final list = entries.where((e) => usable(e) && test(e)).toList()
      ..sort((a, b) {
        final byId = a.id.compareTo(b.id);
        return byId != 0 ? byId : a.title.compareTo(b.title);
      });
    return list;
  }

  final current = pool((e) => e.status == 'watching' || e.status == 'reading');
  final rest = pool((e) => e.status != 'watching' && e.status != 'reading');
  final chosen = current.isNotEmpty ? current : rest;
  if (chosen.isEmpty) return null;
  return chosen[_seedFor(date, salt) % chosen.length];
}

/// Time-appropriate greeting word (preview line uses صباح الخير).
String miaDoorGreeting(DateTime now) {
  final h = now.hour;
  if (h < 5) return 'سهرة سعيدة';
  if (h < 12) return 'صباح الخير';
  if (h < 18) return 'نهارك سعيد';
  return 'مساء الخير';
}

/// Live countdown to local midnight, HH:MM:SS.
Duration untilLocalMidnight(DateTime now) {
  final midnight = DateTime(now.year, now.month, now.day + 1);
  final left = midnight.difference(now);
  return left.isNegative ? Duration.zero : left;
}

String formatCountdown(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(d.inHours)}:${two(d.inMinutes % 60)}:${two(d.inSeconds % 60)}';
}

/// One day's door content, built only from the user's library,
/// progress and (Thursday) the real catalog. [emptyReason] is Mia's
/// honest line when there is nothing real to build from — no work
/// or question is ever invented.
class MiaDoorContent {
  const MiaDoorContent({
    this.work,
    this.secondWork,
    this.media,
    this.question,
    this.options = const [],
    this.reactions = const [],
    this.nextUnit,
    this.bodyLine,
    this.whyLine,
    this.emptyReason,
  });

  final ListEntry? work;
  final ListEntry? secondWork;

  /// Thursday's catalog recommendation.
  final Media? media;
  final String? question;
  final List<String> options;
  final List<String> reactions;

  /// Next episode/chapter number for the picked work (progress + 1).
  final int? nextUnit;
  final String? bodyLine;
  final String? whyLine;
  final String? emptyReason;

  bool get isEmpty => emptyReason != null;
  bool get hasOptions => options.isNotEmpty;

  /// What gets stored server-side as the door's work reference.
  String get workRef => work?.title ?? media?.name ?? secondWork?.title ?? '';
}

/// Arabic genre chip → AniList genre name (first-30s + Thursday).
const Map<String, String> miaDoorGenreEn = {
  'أكشن': 'Action',
  'مغامرات': 'Adventure',
  'دراما': 'Drama',
  'كوميديا': 'Comedy',
  'خيال': 'Fantasy',
  'رومانسي': 'Romance',
  'غموض': 'Mystery',
  'شريحة حياة': 'Slice of Life',
};

/// One real catalog recommendation matching [genresAr], excluding
/// [excludeTitles] (known works) and [excludeIds] (library).
/// Frieren is only ever returned when it is actually in [catalog].
Media? pickCatalogRecommendation(
  List<Media> catalog, {
  required List<String> genresAr,
  Set<String> excludeTitles = const {},
  Set<int> excludeIds = const {},
  DateTime? date,
}) {
  final wanted = {
    for (final g in genresAr)
      if (miaDoorGenreEn[g] != null) miaDoorGenreEn[g]!,
  };
  final pool = catalog.where((m) {
    if (m.manga) return false;
    if (excludeTitles.contains(m.name)) return false;
    if (m.id != null && excludeIds.contains(m.id)) return false;
    return true;
  }).toList();
  if (pool.isEmpty) return null;
  int score(Media m) => m.genres.where(wanted.contains).length;
  final matched = pool.where((m) => score(m) > 0).toList()
    ..sort((a, b) {
      final byScore = score(b).compareTo(score(a));
      if (byScore != 0) return byScore;
      return a.name.compareTo(b.name);
    });
  if (matched.isNotEmpty) {
    // Deterministic by date among the best matches.
    final best = score(matched.first);
    final top = matched.where((m) => score(m) == best).toList();
    final seed = date == null ? 0 : _seedFor(date, 11);
    return top[seed % top.length];
  }
  // No genre signal in the catalog rows: Frieren only if present,
  // else the first real catalog work — never an invented title.
  for (final m in pool) {
    if (m.name.contains('Frieren')) return m;
  }
  return pool.first;
}

String _whyFor(Media media, List<String> genresAr) {
  final matchedAr = [
    for (final e in miaDoorGenreEn.entries)
      if (genresAr.contains(e.key) && media.genres.contains(e.value)) e.key,
  ];
  if (matchedAr.isNotEmpty) {
    return 'اخترته لك لأنك تحب ${matchedAr.join(' و')} — جرّب أول حلقة وشوف.';
  }
  return 'جرّب أول حلقة — لو شدّتك، كمّل، ولو لا، باب بكرة غيره.';
}

/// Builds today's content. [lastUnitOf] returns the spoiler ceiling
/// (highest watched episode / read chapter, 0 = none) for a work.
MiaDoorContent buildDoorContent({
  required MiaDoorSpec spec,
  required DateTime date,
  required List<ListEntry> entries,
  required int Function(ListEntry work) lastUnitOf,
  List<Media> catalog = const [],
  List<String> favoriteGenres = const [],
  bool useLibrary = true,
}) {
  if (!useLibrary && spec.kind != MiaDoorKind.pick) {
    return MiaDoorContent(
      emptyReason:
          'أنت مطفّي «استخدام مكتبتي» عند $assistantNameInline، فما نقدرش نبني باب اليوم من أعمالك. شغّله من إعدادات $assistantNameInline ويرجع الباب يتعرف عليك ',
    );
  }
  switch (spec.kind) {
    case MiaDoorKind.watchNight:
      final work = pickDoorWork(entries, date, manga: false);
      if (work == null) {
        return const MiaDoorContent(
          emptyReason: 'مكتبتك ما فيهاش أنمي توا، فما فيش ليلة مشاهدة نجهزها لك. زيد عمل وارجع لي ',
        );
      }
      final next = lastUnitOf(work) + 1;
      final total = work.totalUnits;
      final String line;
      if (total != null && next > total) {
        line =
            'كمّلت ${work.title} كله — الليلة إعادة لأحلى حلقة عندك، على ذوقك.';
      } else if (total != null && next + 1 > total) {
        line = 'حلقة وحدة قعدت لك من ${work.title}: الحلقة $next، وهي الختام.';
      } else {
        line =
            'حلقتين ورا بعض من ${work.title}: الحلقة $next والحلقة ${next + 1}. جهّز فشارك ';
      }
      return MiaDoorContent(work: work, nextUnit: next, bodyLine: line);
    case MiaDoorKind.chapter:
      final work = pickDoorWork(entries, date, manga: true);
      if (work == null) {
        return const MiaDoorContent(
          emptyReason: 'ما عندكش مانغا ولا مانهوا في مكتبتك توا، ففصل اليوم ما عنداش من وين يجي. زيد عمل وارجع لي ',
        );
      }
      final next = lastUnitOf(work) + 1;
      return MiaDoorContent(
        work: work,
        nextUnit: next,
        bodyLine:
            'فصل اليوم من ${work.title}: الفصل $next. نقراه معاك على مهل ',
      );
    case MiaDoorKind.memory:
      final work = pickDoorWork(entries, date);
      if (work == null) return _emptyLibrary();
      final last = lastUnitOf(work);
      final unitWord = work.manga ? 'الفصل' : 'الحلقة';
      final templates = <(String, List<String>, List<String>)>[
        (
          last > 0
              ? 'في ${work.title}، شن أكثر شيء شدّك لعند $unitWord $last؟'
              : 'شن أول انطباعك عن ${work.title}؟',
          ['الشخصيات', 'الأجواء والموسيقى', 'القصة وتطوّرها'],
          [
            'الشخصيات هي الروح فعلاً ',
            'ذوقك في الأجواء واضح عليك ',
            'القصة شدّتك، معناها الجاي أحلى ',
          ],
        ),
        (
          last > 0
              ? 'لو تعيد ${work.title} من الأول لعند $unitWord $last، شن تغيّر في طريقة مشاهدتك؟'
              : 'شن تتوقع من ${work.title} قبل ما تبدأ فيه؟',
          ['نشوفه على مهل أكثر', 'نفس الطريقة، عجبتني', 'نركز على التفاصيل'],
          [
            'على مهل تنشاف الأشياء الحلوة ',
            'ثقة حلوة، كمّل زي ما أنت ',
            'التفاصيل هي كنز الأعمال هذي ',
          ],
        ),
        (
          last > 0
              ? 'بكلمة وحدة، كيف توصف ${work.title} لعند $unitWord $last؟'
              : 'بكلمة وحدة، شن إحساسك تجاه ${work.title}؟',
          ['حماس', 'هدوء', 'فضول'],
          [
            'حماسك يوصلني من هنا ',
            'الهدوء هذا أحلى شعور ',
            'الفضول هو بداية كل حكاية ',
          ],
        ),
      ];
      final t = templates[_seedFor(date, 3) % templates.length];
      return MiaDoorContent(
        work: work,
        question: t.$1,
        options: t.$2,
        reactions: t.$3,
      );
    case MiaDoorKind.challenge:
      final work = pickDoorWork(entries, date);
      if (work == null) {
        return const MiaDoorContent(
          bodyLine: 'تحدي اليوم: زيد عمل واحد لقائمتك، وخلاص. صغير ويخلص توا ',
        );
      }
      final next = lastUnitOf(work) + 1;
      return MiaDoorContent(
        work: work,
        nextUnit: next,
        bodyLine: work.manga
            ? 'تحدي اليوم: اقرأ الفصل $next من ${work.title}. واحد بس، وينحسب على طول.'
            : 'تحدي اليوم: شاهد الحلقة $next من ${work.title}. وحدة بس، وتنحسب على طول.',
      );
    case MiaDoorKind.prediction:
      final work =
          pickDoorWork(entries, date, manga: false) ??
          pickDoorWork(entries, date);
      if (work == null) return _emptyLibrary();
      final last = lastUnitOf(work);
      final unitWord = work.manga ? 'الفصل' : 'الحلقة';
      return MiaDoorContent(
        work: work,
        question: last > 0
            ? 'بعد $unitWord $last من ${work.title}، شن تتوقع يصير في الجاي؟'
            : 'شن تتوقع يصير في بداية ${work.title}؟',
        options: const [
          'حلقة هادية تجهّز للي بعدها',
          'مفاجأة تقلب الموازين',
          'لحظة شخصية ما تتنسيش',
        ],
        reactions: const [
          'سجّلته عندي، نتحققوا بعد الحلقة ',
          'توقع جريء، عجبني ',
          'قلبك حاسس بشيء، نشوفوا ',
        ],
      );
    case MiaDoorKind.pick:
      final libraryGenres = <String>{
        for (final e in entries)
          for (final g in e.genres)
            for (final entry in miaDoorGenreEn.entries)
              if (entry.value.toLowerCase() == g.trim().toLowerCase())
                entry.key,
      };
      final genres = libraryGenres.isNotEmpty
          ? libraryGenres.toList()
          : favoriteGenres;
      final media = pickCatalogRecommendation(
        catalog,
        genresAr: genres,
        excludeIds: {for (final e in entries) e.id},
        date: date,
      );
      if (media == null) {
        return const MiaDoorContent(
          emptyReason: 'ما قدرتش نوصل للكتالوج توا باش نرشح لك عمل حقيقي، وما نبيش نخترع لك اسم. حاول بعد شوية ',
        );
      }
      return MiaDoorContent(
        media: media,
        bodyLine: media.name,
        whyLine: _whyFor(media, genres),
      );
    case MiaDoorKind.versus:
      final first = pickDoorWork(entries, date, salt: 5);
      final second = first == null
          ? null
          : pickDoorWork(entries, date, salt: 9, excludeIds: {first.id});
      if (first == null || second == null) {
        return const MiaDoorContent(
          emptyReason: 'المواجهة تحتاج عملين على الأقل من مكتبتك، وعندك أقل من هكي توا. زيد أعمال وارجع الجمعة الجاية ',
        );
      }
      // Sides are the user's own work titles — characters are only
      // named when known, and we do not know them here, so none are
      // invented.
      return MiaDoorContent(
        work: first,
        secondWork: second,
        question: 'من يكسب قلبك أكثر؟',
        options: [first.title, second.title],
        reactions: [
          'صوتك مشى لـ${first.title} النتيجة في المجتمع بكرة',
          'صوتك مشى لـ${second.title} النتيجة في المجتمع بكرة',
        ],
      );
  }
}

MiaDoorContent _emptyLibrary() => const MiaDoorContent(
  emptyReason: 'مكتبتك فاضية توا، وباب اليوم يتبنى من أعمالك أنت. زيد عمل تتفرج عليه وارجع، والباب يستنى فيك ',
);

/// Server state for today's door (migration 0020). Null in
/// [miaDailyState] = not loaded or server side not applied yet.
class MiaDailyServerState {
  const MiaDailyServerState({
    required this.status,
    required this.kindKey,
    required this.petalsToday,
    required this.streakDays,
    required this.totalDoorDays,
    required this.balance,
    required this.week,
    required this.restAvailable,
    required this.titleUnlocked,
    this.choice,
  });

  /// unopened | skipped | completed
  final String status;
  final String kindKey;
  final int petalsToday;

  /// سلسلة الباب — derived server-side from door completions with
  /// one protected rest per week. Distinct from the rewards login
  /// streak on Home, and labelled as such everywhere.
  final int streakDays;
  final int totalDoorDays;
  final int balance;

  /// Current Saturday→Friday week: weekday → status
  /// (completed | skipped | unopened | future).
  final Map<int, String> week;
  final bool restAvailable;
  final bool titleUnlocked;
  final String? choice;

  factory MiaDailyServerState.fromJson(Map<dynamic, dynamic> j) {
    int n(Object? v) => v is num ? v.toInt() : 0;
    final week = <int, String>{};
    final rawWeek = j['week'];
    if (rawWeek is List) {
      for (final row in rawWeek) {
        if (row is Map) {
          final wd = (row['weekday'] as num?)?.toInt();
          if (wd != null) week[wd] = '${row['status'] ?? 'unopened'}';
        }
      }
    }
    return MiaDailyServerState(
      status: '${j['status'] ?? 'unopened'}',
      kindKey: '${j['kind'] ?? ''}',
      petalsToday: n(j['petals_today']),
      streakDays: n(j['streak_days']),
      totalDoorDays: n(j['total_door_days']),
      balance: n(j['balance']),
      week: week,
      restAvailable: j['rest_available'] == true,
      titleUnlocked: j['title_unlocked'] == true,
      choice: j['choice'] as String?,
    );
  }
}

final ValueNotifier<MiaDailyServerState?> miaDailyState =
    ValueNotifier<MiaDailyServerState?>(null);
final ValueNotifier<String?> miaDailyError = ValueNotifier<String?>(null);

/// Local per-account cache of today's door status, driving the Home
/// strip and floating-Mia red dot before/without the server.
/// 'unknown' until read — no dot is shown on a guess.
final ValueNotifier<String> miaDailyLocalStatus = ValueNotifier<String>(
  'unknown',
);

class MiaDailyRepository {
  MiaDailyRepository._();
  static final MiaDailyRepository instance = MiaDailyRepository._();

  bool get available => supabase.configured && supabase.signedIn;
  String? _loadedFor;
  Future<void>? _loading;

  static String get _cacheKey => AccountScope.key('mia_daily_cache_v1');
  static String get _reminderOnKey =>
      AccountScope.key('mia_daily_reminder_on_v1');
  static String get _reminderTimeKey =>
      AccountScope.key('mia_daily_reminder_time_v1');
  static String get _firstSeenKey => AccountScope.key('mia_first30_seen_v1');

  /// Reads the local cache (dot/strip) for the current account.
  Future<void> loadLocal() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_cacheKey);
      final today = miaDoorDateKey(DateTime.now());
      if (raw != null && raw.startsWith('$today:')) {
        miaDailyLocalStatus.value = raw.substring(today.length + 1);
      } else {
        miaDailyLocalStatus.value = available ? 'unopened' : 'unknown';
      }
    } catch (_) {
      miaDailyLocalStatus.value = 'unknown';
    }
  }

  Future<void> _saveLocal(String status) async {
    miaDailyLocalStatus.value = status;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_cacheKey, '${miaDoorDateKey(DateTime.now())}:$status');
    } catch (_) {}
  }

  Future<void> load({bool force = false}) {
    if (!available) return Future.value();
    final me = supabase.session?.userId;
    if (!force && _loadedFor == me && miaDailyState.value != null) {
      return Future.value();
    }
    return _loading ??= _load(me).whenComplete(() => _loading = null);
  }

  Future<void> _load(String? me) async {
    await loadLocal();
    try {
      final raw = await supabase.rpc('mia_daily_state');
      if (supabase.session?.userId != me) return;
      final state = MiaDailyServerState.fromJson(raw as Map<dynamic, dynamic>);
      miaDailyState.value = state;
      miaDailyError.value = null;
      _loadedFor = me;
      await _saveLocal(state.status);
      unawaited(_syncReminder());
    } catch (_) {
      if (supabase.session?.userId != me) return;
      miaDailyState.value = null;
      miaDailyError.value =
          'باب $assistantNameInline مش متاح توا — حاول مرة ثانية.';
      _loadedFor = null;
    }
  }

  /// Completes today's door on the server. Returns earned petals,
  /// or null when the server side is unavailable (nothing is
  /// claimed locally in that case).
  Future<int?> complete({String choice = '', String work = ''}) async {
    if (!available) return null;
    try {
      final raw = await supabase.rpc('mia_daily_complete', {
        'p_choice': choice,
        'p_work': work,
      }) as Map<dynamic, dynamic>;
      final earned = (raw['earned'] as num?)?.toInt() ?? 0;
      await _saveLocal('completed');
      await load(force: true);
      unawaited(RewardsRepository.instance.load(force: true));
      final fresh = raw['new_titles'];
      if (fresh is List && fresh.contains('title_door_opener')) {
        rewardsToast.value = null;
        rewardsToast.value = ' لقب جديد انفتح: «فاتح أبواب الفجر»';
      }
      unawaited(_syncReminder());
      return earned;
    } catch (_) {
      miaDailyError.value =
          'باب $assistantNameInline مش متاح توا — حاول مرة ثانية.';
      return null;
    }
  }

  /// Protected skip: the door stays openable today, the streak is
  /// protected (one rest per week, enforced server-side).
  Future<bool> skip() async {
    if (!available) {
      // Local-only skip still hides the dot honestly for today;
      // streak protection is a server fact we cannot claim.
      await _saveLocal('skipped');
      return false;
    }
    try {
      await supabase.rpc('mia_daily_skip');
      await _saveLocal('skipped');
      await load(force: true);
      return true;
    } catch (_) {
      await _saveLocal('skipped');
      return false;
    }
  }

  void clearForSignOut() {
    miaDailyState.value = null;
    miaDailyError.value = null;
    miaDailyLocalStatus.value = 'unknown';
    _loadedFor = null;
    unawaited(MiaDoorReminder.instance.cancel());
  }

  // ---- reminder preference (local, per account) ----

  Future<bool> reminderOn() async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getBool(_reminderOnKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Chosen reminder time, default morning 09:00.
  Future<(int, int)> reminderTime() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_reminderTimeKey);
      final parts = raw?.split(':');
      if (parts != null && parts.length == 2) {
        final h = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        if (h != null && m != null) return (h, m);
      }
    } catch (_) {}
    return (9, 0);
  }

  Future<void> setReminder({bool? on, int? hour, int? minute}) async {
    try {
      final p = await SharedPreferences.getInstance();
      if (on != null) await p.setBool(_reminderOnKey, on);
      if (hour != null && minute != null) {
        await p.setString(_reminderTimeKey, '$hour:$minute');
      }
    } catch (_) {}
    await _syncReminder(requestPermission: on == true);
  }

  Future<void> _syncReminder({bool requestPermission = false}) async {
    if (!available) return;
    final on = await reminderOn();
    final (hour, minute) = await reminderTime();
    await MiaDoorReminder.instance.sync(
      enabled: on,
      hour: hour,
      minute: minute,
      doorDoneToday: miaDailyLocalStatus.value == 'completed',
      requestPermission: requestPermission,
    );
  }

  // ---- first-30-seconds (once per account, after sign-in) ----

  Future<bool> first30Seen() async {
    try {
      final p = await SharedPreferences.getInstance();
      return p.getBool(_firstSeenKey) ?? false;
    } catch (_) {
      return true;
    }
  }

  Future<void> markFirst30Seen() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_firstSeenKey, true);
    } catch (_) {}
  }

  /// New account = signed in, never saw it, library still empty.
  /// An existing library marks it seen silently — no surprise
  /// onboarding for returning users.
  Future<bool> shouldShowFirst30() async {
    if (!available) return false;
    if (await first30Seen()) return false;
    if (myList.count > 0) {
      await markFirst30Seen();
      return false;
    }
    return true;
  }
}

/// Next reminder instant: today at the chosen time when the door is
/// still unopened and the time is ahead, else tomorrow. Max one
/// scheduled notification, replaced on every sync.
DateTime miaDoorReminderTime({
  required DateTime now,
  required int hour,
  required int minute,
  required bool doorDoneToday,
}) {
  final todayAt = DateTime(now.year, now.month, now.day, hour, minute);
  if (!doorDoneToday && now.isBefore(todayAt)) return todayAt;
  return DateTime(now.year, now.month, now.day + 1, hour, minute);
}

/// Schedules the single local «باب ميا» reminder, mirroring
/// StreakReminder's infra. Permission is requested only from the
/// streak screen toggle, never on cold start.
class MiaDoorReminder {
  MiaDoorReminder._();
  static final instance = MiaDoorReminder._();

  static const _id = 7102;
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<bool> _ensureInitialized() async {
    if (_initialized) return true;
    try {
      tz_data.initializeTimeZones();
      try {
        final zone = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(zone.identifier));
      } catch (_) {}
      await _plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
      );
      _initialized = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _permissionGranted() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.areNotificationsEnabled() ??
            false;
      }
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
      return options?.isEnabled ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _requestPermission() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await _plugin
                .resolvePlatformSpecificImplementation<
                  AndroidFlutterLocalNotificationsPlugin
                >()
                ?.requestNotificationsPermission() ??
            false;
      }
      return await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: false, sound: true) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> sync({
    required bool enabled,
    required int hour,
    required int minute,
    required bool doorDoneToday,
    bool requestPermission = false,
  }) async {
    if (!_supported) return;
    try {
      if (!await _ensureInitialized()) return;
      if (!enabled) {
        await _plugin.cancel(id: _id);
        return;
      }
      var granted = await _permissionGranted();
      if (!granted && requestPermission) {
        granted = await _requestPermission();
      }
      if (!granted) return;
      final when = miaDoorReminderTime(
        now: DateTime.now(),
        hour: hour,
        minute: minute,
        doorDoneToday: doorDoneToday,
      );
      await _plugin.zonedSchedule(
        id: _id,
        title: 'باب $assistantNameInline اليومي',
        body: 'باب جديد يستنى فيك — افتحه وخد بتلاتك قبل نص الليل.',
        scheduledDate: tz.TZDateTime.from(when, tz.local),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            'mia_daily_door',
            'باب $assistantNameInline اليومي',
            channelDescription: 'تذكير يومي بباب $assistantNameInline',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: false,
            presentSound: true,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: 'mia_door',
      );
    } catch (_) {
      // A reminder must never break the app around it.
    }
  }

  Future<void> cancel() async {
    if (!_supported) return;
    try {
      if (await _ensureInitialized()) await _plugin.cancel(id: _id);
    } catch (_) {}
  }
}

/// Spoiler ceiling for a library work from real progress.
int miaDoorLastUnit(ListEntry work) => work.manga
    ? (historyStore.highestRead(work.id)?.floor() ?? 0)
    : historyStore.highestWatched(work.id);

/// Favorite genres saved by first-run / first-30s.
List<String> miaDoorFavoriteGenres() => Prefs.favoriteGenres;
