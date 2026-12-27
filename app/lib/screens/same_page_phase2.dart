import 'package:material_ui/material_ui.dart';

import '../data/app_state.dart' show samePageRepo;
import '../data/same_page.dart';
import '../design/anivio_tokens.dart';

/// «على نفس الصفحة» phase 2 placement widgets — approved preview
/// `anivio-same-page-preview` placement map: one Mia line on Home,
/// main home in Community, companions/streak/titles in profile,
/// privacy keys in More, silent moment button in player/reader.
/// No cards anywhere: hairline rows on the background.

TextStyle _t(double s, FontWeight w, Color c) => TextStyle(
  fontFamily: AnivioType.arabicFace,
  fontSize: s,
  fontWeight: w,
  height: 1.4,
  color: c,
);

Widget _hairline() =>
    Container(height: 1, color: AnivioColour.muted.withValues(alpha: .18));

/// Pure title ladder (logic-tested): titles from real points only.
String samePageTitle(int points) => points >= 500
    ? 'حارس الصفحة'
    : points >= 250
    ? 'رفيق المجلس'
    : points >= 100
    ? 'قارئ اللحظة'
    : points >= 25
    ? 'صاحب توقّع'
    : 'وافد جديد';

/// Pure streak from activity dates (logic-tested).
int samePageStreak(List<DateTime> days, DateTime today) {
  final set = {for (final d in days) DateTime(d.year, d.month, d.day)};
  var cursor = DateTime(today.year, today.month, today.day);
  if (!set.contains(cursor)) {
    cursor = cursor.subtract(const Duration(days: 1));
    if (!set.contains(cursor)) return 0;
  }
  var n = 0;
  while (set.contains(cursor)) {
    n++;
    cursor = cursor.subtract(const Duration(days: 1));
  }
  return n;
}


/// Approved generated companion art (individually generated, transparent).
const samePageCompanions = <(String, String, String)>[
  ('kai', 'كاي', 'السياف الصامت'),
  ('yuna', 'يونا', 'رامية الساكورا'),
  ('ren', 'رين', 'حارس الظل'),
  ('saki', 'ساكي', 'المعالجة'),
  ('taro', 'تارو', 'المستكشف'),
  ('mika', 'ميكا', 'المخترعة'),
  ('haru', 'هارو', 'عازف الريح'),
  ('noa', 'نوا', 'قارئ النجوم'),
  ('layla', 'ليلى', 'فارسة الفجر'),
  ('jin', 'جين', 'صياد الوحوش'),
  ('aya', 'آيا', 'ساحرة الحبر'),
  ('kuro', 'كورو', 'القط الأسود'),
];

/// Companion roster: unified baseline/scale, no cards.
class SamePageCompanionRoster extends StatelessWidget {
  const SamePageCompanionRoster({super.key});
  @override
  Widget build(BuildContext context) => SizedBox(
    height: 132,
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      itemCount: samePageCompanions.length,
      separatorBuilder: (_, _) => const SizedBox(width: 10),
      itemBuilder: (_, i) {
        final (id, name, role) = samePageCompanions[i];
        return SizedBox(
          width: 76,
          child: Column(
            children: [
              Image.asset(
                'assets/companions/$id.png',
                height: 92,
                fit: BoxFit.contain,
                alignment: Alignment.bottomCenter,
              ),
              Text(name, style: _t(12, FontWeight.w800, AnivioColour.ink)),
              Text(
                role,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _t(10, FontWeight.w500, AnivioColour.muted),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Home: one Mia line only, opens Community's same-page section.
class SamePageHomeLine extends StatelessWidget {
  const SamePageHomeLine({super.key, this.onTap});
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Icon(Icons.local_florist, size: 18, color: AnivioColour.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'على نفس الصفحة: توقّع قبل، وعلّق على اللحظة، والمجلس بعد ما تكمّل',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _t(13, FontWeight.w700, AnivioColour.ink),
              ),
            ),
            Icon(Icons.chevron_left, size: 18, color: AnivioColour.muted),
          ],
        ),
      ),
    ),
  );
}

/// Community main home: companions, duel, league, premiere rows.
class SamePageCommunitySection extends StatefulWidget {
  const SamePageCommunitySection({super.key, this.source});
  final SamePagePhase2Source? source;
  @override
  State<SamePageCommunitySection> createState() =>
      _SamePageCommunitySectionState();
}

class _SamePageCommunitySectionState extends State<SamePageCommunitySection> {
  late final _src = widget.source ?? samePageRepo;
  List<SamePageCompanion> _companions = const [];
  List<SamePageLeagueEntry> _league = const [];
  List<SamePagePremiere> _premieres = const [];
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_src.signedIn) return;
    try {
      final r = await Future.wait([
        _src.companions(),
        _src.league(),
        _src.premieres(),
      ]);
      if (!mounted) return;
      setState(() {
        _companions = r[0] as List<SamePageCompanion>;
        _league = r[1] as List<SamePageLeagueEntry>;
        _premieres = r[2] as List<SamePagePremiere>;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Widget _row(String title, String sub) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: _t(14.5, FontWeight.w800, AnivioColour.ink)),
              Text(sub, style: _t(12.5, FontWeight.w500, AnivioColour.muted)),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 4),
          child: Text(
            'على نفس الصفحة',
            style: _t(17, FontWeight.w900, AnivioColour.ink),
          ),
        ),
        Text(
          'رفاق بنفس تقدّمك، مبارزة توقّعات، ودوري الأسبوع — بلا حرق.',
          style: _t(12.5, FontWeight.w500, AnivioColour.muted),
        ),
        const SamePageCompanionRoster(),
        if (_failed)
          _row('المجلس مش متاح توا', 'جرّب بعد شوية، تقدّمك محفوظ.')
        else ...[
          _row(
            'رفاقي',
            _companions.isEmpty
                ? 'لا رفاق بعد — ادعُ صاحبك من ملفه.'
                : _companions.map((c) => c.username).join('، '),
          ),
          _hairline(),
          _row(
            'مبارزة التوقّع',
            'تحدَّ رفيقك على توقّع الحلقة الجاية، والنتيجة بعد ما تكمّلوا.',
          ),
          _hairline(),
          _row(
            'دوري الأسبوع',
            _league.isEmpty
                ? 'لا نقاط بعد هذا الأسبوع.'
                : _league
                      .take(3)
                      .map((e) => '${e.username} · ${e.points}')
                      .join('  '),
          ),
          _hairline(),
          _row(
            'ليلة العرض',
            _premieres.isEmpty
                ? 'لا عروض مجدولة قريبة.'
                : _premieres.map((p) => p.title).join('، '),
          ),
        ],
      ],
    ),
  );
}

/// Profile: companions, streak, title — hairline rows, no cards.
class SamePageProfileSection extends StatefulWidget {
  const SamePageProfileSection({super.key, this.source});
  final SamePagePhase2Source? source;
  @override
  State<SamePageProfileSection> createState() => _SamePageProfileSectionState();
}

class _SamePageProfileSectionState extends State<SamePageProfileSection> {
  late final _src = widget.source ?? samePageRepo;
  int _streak = 0, _points = 0, _companions = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!_src.signedIn) return;
    try {
      final me = await _src.myStanding();
      if (!mounted) return;
      setState(() {
        _streak = me.streak;
        _points = me.points;
        _companions = me.companions;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 4),
          child: Text(
            'على نفس الصفحة',
            style: _t(17, FontWeight.w900, AnivioColour.ink),
          ),
        ),
        const SamePageCompanionRoster(),
        for (final (label, value) in [
          ('لقبك', samePageTitle(_points)),
          ('سلسلة الأيام', '$_streak'),
          ('نقاطك', '$_points'),
          ('رفاقك', '$_companions'),
        ]) ...[
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: _t(14, FontWeight.w700, AnivioColour.ink),
                  ),
                ),
                Text(
                  value,
                  style: _t(14, FontWeight.w800, AnivioColour.accent),
                ),
              ],
            ),
          ),
          _hairline(),
        ],
      ],
    ),
  );
}

/// More → privacy keys + notification switches for same-page only.
class SamePagePrivacyScreen extends StatefulWidget {
  const SamePagePrivacyScreen({super.key, this.source, this.onBack});
  final VoidCallback? onBack;
  final SamePagePhase2Source? source;
  @override
  State<SamePagePrivacyScreen> createState() => _SamePagePrivacyScreenState();
}

class _SamePagePrivacyScreenState extends State<SamePagePrivacyScreen> {
  late final _src = widget.source ?? samePageRepo;
  SamePagePrivacy _p = const SamePagePrivacy();

  @override
  void initState() {
    super.initState();
    _src
        .privacy()
        .then((p) {
          if (mounted) setState(() => _p = p);
        })
        .catchError((_) {});
  }

  Future<void> _set(SamePagePrivacy p) async {
    setState(() => _p = p);
    try {
      await _src.setPrivacy(p);
    } catch (_) {}
  }

  Widget _switch(String label, String sub, bool v, ValueChanged<bool> f) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: _t(14.5, FontWeight.w800, AnivioColour.ink)),
        subtitle: Text(
          sub,
          style: _t(12.5, FontWeight.w500, AnivioColour.muted),
        ),
        value: v,
        activeThumbColor: AnivioColour.accent,
        onChanged: f,
      );

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Material(
      color: AnivioColour.bg,
      child: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 40),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed:
                      widget.onBack ?? () => Navigator.of(context).maybePop(),
                  icon: Icon(Icons.arrow_forward, color: AnivioColour.ink),
                ),
                Text(
                  'خصوصية «على نفس الصفحة»',
                  style: _t(19, FontWeight.w900, AnivioColour.ink),
                ),
              ],
            ),
            _switch(
              'إظهار تقدّمي للرفاق',
              'يشوفوا وين وصلت، بلا أي تفاصيل قصة.',
              _p.shareProgress,
              (v) => _set(_p.copyWith(shareProgress: v)),
            ),
            _hairline(),
            _switch(
              'قبول دعوات الرفاق',
              'من يقدر يدعوك رفيقاً.',
              _p.acceptCompanions,
              (v) => _set(_p.copyWith(acceptCompanions: v)),
            ),
            _hairline(),
            _switch(
              'إشعارات الردود',
              'لما حد يرد عليك في المجلس.',
              _p.notifyReplies,
              (v) => _set(_p.copyWith(notifyReplies: v)),
            ),
            _hairline(),
            _switch(
              'إشعار نتيجة التوقّع',
              'لما تطلع نتيجة توقّعك.',
              _p.notifyPrediction,
              (v) => _set(_p.copyWith(notifyPrediction: v)),
            ),
            _hairline(),
            _switch(
              'إشعار ليلة العرض',
              'قبل عرض الحلقة اللي تتابعها.',
              _p.notifyPremiere,
              (v) => _set(_p.copyWith(notifyPremiere: v)),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Player/reader: one small silent sakura button. Never covers content,
/// no badge, no text. Tap opens a sheet to react at this exact moment.
class SamePageMomentButton extends StatelessWidget {
  const SamePageMomentButton({
    super.key,
    required this.mediaId,
    required this.title,
    required this.kind,
    required this.number,
    this.atSeconds,
    this.atPage,
    this.source,
  });
  final int mediaId;
  final String title;
  final SamePageKind kind;
  final String number;
  final int? atSeconds, atPage;
  final SamePageSource? source;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'علّق على اللحظة',
    icon: Icon(Icons.local_florist, size: 20, color: AnivioColour.accent),
    onPressed: () => showModalBottomSheet<void>(
      context: context,
      backgroundColor: AnivioColour.bg,
      builder: (sheet) {
        final controller = TextEditingController();
        return Directionality(
          textDirection: TextDirection.rtl,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              18,
              18,
              18,
              18 + MediaQuery.viewInsetsOf(sheet).bottom,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'تعليق على هذه اللحظة',
                  style: _t(16, FontWeight.w900, AnivioColour.ink),
                ),
                Text(
                  'يشوفه بس اللي وصلوا لنفس النقطة.',
                  style: _t(12.5, FontWeight.w500, AnivioColour.muted),
                ),
                TextField(
                  controller: controller,
                  maxLength: 500,
                  style: _t(14, FontWeight.w500, AnivioColour.ink),
                  decoration: const InputDecoration(hintText: 'شن حسّيت؟'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AnivioColour.accent,
                  ),
                  onPressed: () async {
                    final body = controller.text.trim();
                    if (body.isEmpty) return;
                    try {
                      await (source ?? samePageRepo).react(
                        mediaId,
                        kind,
                        number,
                        body,
                        atSeconds: atSeconds,
                        atPage: atPage,
                      );
                    } catch (_) {}
                    if (sheet.mounted) Navigator.of(sheet).pop();
                  },
                  child: const Text('انشر'),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}
