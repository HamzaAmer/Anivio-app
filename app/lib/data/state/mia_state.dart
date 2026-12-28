part of '../app_state.dart';

/// Transitional progress snapshot for Mia's spoiler cap (backend
/// contract, max miaProgressSnapshotLimit works) until the backend
/// reads library/progress server-side from Supabase. Works with
/// real progress first (current, then completed), planned last —
/// the slots go to
/// the works a spoiler cap can actually bind. The repository
/// additionally moves the discussed work to the front, so it is
/// never the one cut. Library membership never implies watched:
/// a planned work carries no completed position. Manhwa reports
/// its real medium from the entry's country data.
Future<List<MiaProgress>> miaProgressSnapshot() async {
  final entries = [...myList.entries];
  int rank(ListEntry e) => switch (e.status) {
    'watching' || 'reading' => 0,
    'completed' => 1,
    'onhold' => 2,
    'planned' => 3,
    _ => 4,
  };
  entries.sort((a, b) => rank(a).compareTo(rank(b)));
  final out = <MiaProgress>[];
  // Mia's backend resolves works by AniList id; synthetic/Jikan
  // negative ids are never sent (and never waste a snapshot slot).
  for (final e
      in entries.where((e) => e.id > 0).take(miaProgressSnapshotLimit)) {
    if (!e.manga) {
      final top = historyStore.highestWatched(e.id);
      out.add(
        MiaProgress(
          workId: '${e.id}',
          medium: 'anime',
          // Only episodes actually completed (threshold/eye/import)
          // cap spoilers; the resume pointer never does.
          lastCompleted: top > 0 ? top : null,
          lastStarted: lastEpisode.value[e.id],
          inLibrary: true,
        ),
      );
    } else {
      final pos = await readingProgress.load(e.id);
      final chapter = pos == null ? null : num.tryParse(pos.chapterNumber);
      // Exact completed-chapter set first. The scroll heuristic
      // (decision §22.5) is only a legacy fallback for titles read
      // before chapters were marked on completion.
      final read = historyStore.highestRead(e.id);
      out.add(
        MiaProgress(
          workId: '${e.id}',
          medium: e.medium,
          lastCompleted:
              read ??
              (chapter == null
                  ? null
                  : (pos!.scrollFraction >= 0.95 ? chapter : chapter - 1)),
          lastStarted: chapter,
          inLibrary: true,
        ),
      );
    }
  }
  return out;
}

/// Drops the in-memory greeting pick, last line, visit time and
/// streak so the next account cannot inherit the previous one's
/// home line (which can name that account's titles). Persistence
/// keys are unchanged.
void resetMiaGreetingMemory() {
  _miaGreetingPick = null;
  _miaGreetingLastShown = null;
  _miaLastSeen = null;
  _miaStreak = 0;
  _miaGreetingLoaded = false;
}

/// Test seam: the greeting currently held for this process, or null
/// when the next [miaGreetingLine] call will pick a fresh line.
@visibleForTesting
String? get debugMiaGreetingPick => _miaGreetingPick;

Future<void> _loadMiaGreetingState() async {
  if (_miaGreetingLoaded) return;
  _miaGreetingLoaded = true;
  try {
    final prefs = await SharedPreferences.getInstance();
    _miaGreetingLastShown = prefs.getString('mia_greeting_last');
    final seen = prefs.getInt('mia_greeting_seen_ms');
    _miaLastSeen = seen == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(seen);
    _miaStreak = prefs.getInt('mia_greeting_streak') ?? 0;
  } catch (_) {}
  // A pick made before the store loaded may repeat the last line;
  // drop it so the next build re-picks with full context.
  _miaGreetingPick = null;
}

/// A work title inside an Arabic greeting sentence: bidi-isolated
/// (FSI…PDI) so an English title with numbers/punctuation cannot
/// reorder the Arabic around it, and truncated on its own — the
/// header line ellipsizes as one line, and a long title used to
/// eat the sentence's tail («…تستنى فيك») instead of itself.
String _miaGreetingTitle(String title) {
  final t = title.trim();
  final runes = t.runes.toList();
  final short = runes.length > 30
      ? '${String.fromCharCodes(runes.take(29)).trimRight()}…'
      : t;
  return '\u2066$short\u2069';
}

List<String> _miaGreetingCandidates(DateTime now) {
  final hour = now.hour;
  final out = <String>[];
  final watching = [
    for (final e in myList.entries)
      if (e.status == 'watching' && !e.manga) e,
  ];
  final reading = [
    for (final e in myList.entries)
      if (e.status == 'reading' && e.manga) e,
  ];
  for (final e in watching.take(3)) {
    final ep = lastEpisode.value[e.id];
    if (ep != null && ep > 0) {
      out.addAll([
        'كمّل ${_miaGreetingTitle(e.title)} من الحلقة $ep؟',
        'الحلقة $ep من ${_miaGreetingTitle(e.title)} تستنى فيك 🌸',
        'وين وصلنا في ${_miaGreetingTitle(e.title)}؟ الحلقة $ep',
        'جاهز للحلقة $ep من ${_miaGreetingTitle(e.title)}؟',
      ]);
    } else {
      out.add('شن رأيك نكمّلوا ${_miaGreetingTitle(e.title)}؟');
    }
  }
  for (final e in reading.take(3)) {
    out.addAll([
      'كمّل قراءة ${_miaGreetingTitle(e.title)}؟',
      '${_miaGreetingTitle(e.title)} يناديك، نكمّلوا القراءة؟',
      'وقفت في ${_miaGreetingTitle(e.title)}… نرجعولها؟',
      'فصل جديد من ${_miaGreetingTitle(e.title)} قبل النوم؟',
    ]);
  }
  final planned = [
    for (final e in myList.entries)
      if (e.status == 'planned') e,
  ];
  if (planned.isNotEmpty) {
    out.add(
      'عندك ${_miaGreetingTitle(planned.first.title)} في الانتظار، نبدوه؟',
    );
    out.add('قائمتك فيها كنوز، نختاروا واحد؟');
  }
  final total = myList.entries.length;
  if (total >= 10) out.add('مكتبتك فيها $total عمل، ذوقك يعجبني 🌸');
  if (total >= 50) out.add('$total عمل في مكتبتك! أنت أسطورة');
  // Return after absence / streak, from the persisted last visit.
  final last = _miaLastSeen;
  if (last != null) {
    final days = now.difference(last).inDays;
    if (days >= 7) {
      out.addAll(['وحشتني! وين كنت هالأيام؟ 🌸', 'رجعت أخيراً! شن بنشاهدوا؟']);
    } else if (days >= 2) {
      out.addAll(['أهلاً برجعتك 🌸', 'غيبت عليّا، كمّلنا من وين وقفنا؟']);
    }
  }
  if (_miaStreak >= 3) out.add('$_miaStreak أيام ورا بعض، استمر يا بطل 🌸');
  // بتلات ساكورا: Mia guides quests/streak (preview placement map).
  final rewards = rewardsState.value;
  if (rewards != null) {
    if (rewards.questsLeft > 0) {
      out.add('باقيلك مهام اليوم، وبعدها بتلاتك تقرّبك من إطار جديد.');
      out.add(
          'باقيلك ${rewards.questsLeft} من مهام اليوم، وبتلاتك ${rewards.balance} 🌸');
    } else {
      out.add('كملت مهامك اليوم، فخورة بيك 🌸');
    }
    if (rewards.streakDays >= 2) {
      out.add('سلسلتك وصلت ${rewards.streakDays} أيام 🔥 نكملوا اليوم؟');
    }
  }
  if (_miaStreak >= 7) out.add('أسبوع كامل مع بعضنا، نحب هالعادة');
  // Time of day.
  out.addAll(switch (hour) {
    >= 5 && < 12 => [
      'صباح الأنمي 🌸 شن بنشاهدوا؟',
      'قهوتك جاهزة؟ وحلقة معاها؟',
      'يوم جديد، عمل جديد؟',
    ],
    >= 12 && < 18 => [
      'عندك وقت لحلقة؟',
      'استراحة قصيرة مع فصل؟',
      'شن خطتك لليوم؟ عندي اقتراحات',
    ],
    >= 18 && < 23 => [
      'شن بنشاهدوا الليلة؟',
      'ليلة أنمي؟ أنا جاهزة 🌸',
      'حلقة قبل ما يخلص اليوم؟',
    ],
    _ => [
      'سهرة أنمي؟ أنا معاك 🌸',
      'ما جاكش النوم؟ عندي حلقة',
      'الليل للأنمي، صح؟',
    ],
  });
  // Weekday / season flavour.
  if (now.weekday == DateTime.friday) {
    out.addAll(['جمعة مباركة 🌸 شن بنشاهدوا؟', 'عطلة! ماراثون أنمي؟']);
  }
  if (now.weekday == DateTime.saturday) out.add('سبت هادي، فصل وحلقة؟');
  out.add(switch (now.month) {
    12 || 1 || 2 => 'برد برا، ودفا الأنمي جوا 🌸',
    6 || 7 || 8 => 'حر الصيف يبي حلقة باردة',
    _ => 'جو حلو لعمل جديد، صح؟',
  });
  // Playful, always in scope.
  out.addAll(const [
    'اسألني على أي عمل، بلا حرق وعد 🌸',
    'عندي ذوق، جرّب تسألني',
    'شن مزاجك اليوم؟ نلقولك عمل',
    'أنا ميا، رفيقتك في الأنمي 🌸',
    'تبي عمل يبكّيك ولا يضحّكك؟',
    'حاسّة إن اليوم يوم عمل عظيم',
  ]);
  return out;
}

String miaGreetingLine({DateTime? now}) {
  final at = now ?? DateTime.now();
  if (_miaGreetingPick != null && now == null) return _miaGreetingPick!;
  _loadMiaGreetingState();
  final candidates = _miaGreetingCandidates(at)
      .where((c) => c != _miaGreetingLastShown)
      .toList();
  // Rotate by day + entry count so consecutive entries walk the
  // pool instead of landing on the same context line every time.
  final seed = at.millisecondsSinceEpoch ~/ 1000 + candidates.length * 7;
  final pick = candidates[seed.abs() % candidates.length];
  if (now == null) {
    _miaGreetingPick = pick;
    _miaGreetingLastShown = pick;
    final last = _miaLastSeen;
    final sameDay =
        last != null &&
        last.year == at.year &&
        last.month == at.month &&
        last.day == at.day;
    if (!sameDay) {
      final yesterday =
          last != null &&
          at.difference(DateTime(last.year, last.month, last.day)).inDays == 1;
      _miaStreak = yesterday ? _miaStreak + 1 : 1;
    }
    _miaLastSeen = at;
    SharedPreferences.getInstance()
        .then((prefs) {
          prefs.setString('mia_greeting_last', pick);
          prefs.setInt('mia_greeting_seen_ms', at.millisecondsSinceEpoch);
          prefs.setInt('mia_greeting_streak', _miaStreak);
        })
        .catchError((_) {});
  }
  return pick;
}
