import 'package:material_ui/material_ui.dart';

import '../data/same_page.dart';
import '../design/anivio_palette.dart';
import '../design/mia_character.dart';

/// «على نفس الصفحة» — approved preview `anivio-same-page-preview`,
/// phase 1 core: Mia's prediction (قبل), timestamp/page moment
/// reactions (أثناء), post-completion council (بعد).
///
/// No cards: rows sit on the background with hairline separators,
/// exactly like the preview. Thmanyah comes from the app theme.
/// Reactions are optional and never cover the player: this screen is
/// opened from entry points, and the player/reader only gain a small
/// optional button (see [SamePageEntryRow]).
class SamePageScreen extends StatefulWidget {
  const SamePageScreen({
    super.key,
    required this.source,
    required this.mediaId,
    required this.title,
    required this.kind,
    required this.number,
    required this.completed,
    this.currentSeconds,
    this.currentPage,
    this.initialStage = 0,
  });

  final SamePageSource source;
  final int mediaId;
  final String title;
  final SamePageKind kind;
  final String number;

  /// Whether the viewer completed this unit (client hint for the first
  /// paint only — the server re-checks every read and write).
  final bool completed;
  final int? currentSeconds;
  final int? currentPage;
  final int initialStage;

  @override
  State<SamePageScreen> createState() => _SamePageScreenState();
}

const _crimson = Color(0xFFE11D48);
const _rose = Color(0xFFFB7185);

Color get _bg => anivioTone(0xFF050505);
Color get _ink => anivioTone(0xFFF5F3F4);
Color get _dim => anivioTone(0xFFA7A3AB);
Color get _line => anivioTone(0xFF232329);

class _SamePageScreenState extends State<SamePageScreen> {
  late int _stage = widget.initialStage;
  SamePagePoll? _poll;
  List<SamePageReaction> _reactions = const [];
  List<SamePageCouncilPost> _council = const [];
  int _presence = 0;
  bool _loading = true;
  String? _error;
  bool _reactionsOn = true;
  final _reactCtl = TextEditingController();
  final _councilCtl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _reactCtl.dispose();
    _councilCtl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final s = widget.source;
      final poll = await s.poll(widget.mediaId, widget.kind, widget.number);
      final reactions = await s.reactions(
        widget.mediaId,
        widget.kind,
        widget.number,
        upToSeconds: widget.currentSeconds,
        upToPage: widget.currentPage,
      );
      var council = const <SamePageCouncilPost>[];
      if (widget.completed) {
        council = await s.council(widget.mediaId, widget.kind, widget.number);
      }
      final presence = await s.presence(
        widget.mediaId,
        widget.kind,
        widget.number,
      );
      if (!mounted) return;
      setState(() {
        _poll = poll;
        _reactions = reactions;
        _council = council;
        _presence = presence;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'تعذر تحميل المجلس. تأكد من اتصالك وحاول مجدداً.';
      });
    }
  }

  String get _miaLine => switch (_stage) {
    0 => 'قبل ما تبدأ، شن تتوقع يصير؟ اختر توقعك وخليه مقفل لين تكمل.',
    1 =>
      widget.kind == SamePageKind.episode
          ? 'ردود اللحظة تظهر لك بس لين النقطة اللي وصلتها. بلا حرق.'
          : 'ردود الصفحات تظهر لك بس لين الصفحة اللي وصلتها. بلا حرق.',
    _ =>
      widget.completed
          ? 'كملت، فالمجلس مفتوح لك. شن رأيك في اللي صار؟'
          : 'المجلس يفتح بعد ما تكمل. كمّل وتعال.',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 34),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).maybePop(),
                  icon: Icon(Icons.arrow_forward, color: _ink),
                  tooltip: 'رجوع',
                ),
                Text(
                  'على نفس الصفحة',
                  style: TextStyle(
                    color: _rose,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            Text(
              widget.title,
              style: TextStyle(
                color: _ink,
                fontSize: 23,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${widget.kind.unitLabel} ${widget.number}'
              '${_presence > 0 ? ' · $_presence وصلوا هنا قبلك' : ''}',
              style: TextStyle(color: _dim, fontSize: 14),
            ),
            const SizedBox(height: 16),
            _StageSeg(
              stage: _stage,
              councilLocked: !widget.completed,
              onChanged: (i) => setState(() => _stage = i),
            ),
            const SizedBox(height: 18),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const MiaCharacter(size: 74),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'ميا',
                        style: TextStyle(
                          color: _rose,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        _miaLine,
                        style: TextStyle(
                          color: _ink,
                          fontSize: 16,
                          height: 1.75,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: CircularProgressIndicator(color: _crimson),
                ),
              )
            else if (_error != null)
              _Note(_error!, actionLabel: 'حاول مجدداً', onAction: _load)
            else
              switch (_stage) {
                0 => _before(),
                1 => _during(),
                _ => _after(),
              },
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------- قبل
  Widget _before() {
    final poll = _poll;
    if (poll == null) {
      return const _Note(
        'ميا ما جهزتش توقع لهذي الحلقة بعد. '
        'أول ما يجهز بيطلع هنا، وبلا ما ينحرق عليك شيء.',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SecHead(
          'توقع ميا',
          hint: poll.revealed ? 'انكشفت النتيجة' : 'ينقفل عند الإكمال',
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            poll.question,
            style: TextStyle(
              color: _ink,
              fontSize: 17,
              fontWeight: FontWeight.w700,
              height: 1.6,
            ),
          ),
        ),
        for (var i = 0; i < poll.options.length; i++)
          _OptionRow(
            label: poll.options[i],
            selected: poll.myOption == i,
            revealed: poll.revealed,
            correct: poll.correctOption == i,
            share: poll.revealed && poll.counts.length > i
                ? poll.share(i)
                : null,
            onTap: poll.revealed || widget.completed
                ? null
                : () async {
                    await widget.source.predict(poll.id, i);
                    await _load();
                  },
          ),
        if (!poll.revealed)
          const _Note(
            'توقعك يقعد مخفي عن الكل لين تكمل، '
            'وبعدها ميا تقولك أصبت ولا لا.',
          ),
      ],
    );
  }

  // ------------------------------------------------------------ أثناء
  Widget _during() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'ردود اللحظة',
                style: TextStyle(
                  color: _ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            Text(
              'إظهار الردود',
              style: TextStyle(
                color: _dim,
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
            Switch(
              value: _reactionsOn,
              activeThumbColor: Colors.white,
              activeTrackColor: _crimson,
              onChanged: (v) => setState(() => _reactionsOn = v),
            ),
          ],
        ),
        if (!_reactionsOn)
          const _Note('الردود مخفية. المشاهدة والقراءة نظيفة كيف ما تحب.')
        else if (_reactions.isEmpty)
          const _Note(
            'ما فيش ردود لين النقطة اللي وصلتها بعد. '
            'كن أول من يترك رداً هنا.',
          )
        else
          for (final r in _reactions)
            _ReactionRow(
              reaction: r,
              onPetal: () async {
                await widget.source.petal(r.id);
                await _load();
              },
            ),
        const SizedBox(height: 16),
        _Composer(
          controller: _reactCtl,
          hint: widget.kind == SamePageKind.episode
              ? 'ردّك عند هذي اللحظة…'
              : 'ردّك عند هذي الصفحة…',
          onSend: () async {
            final body = _reactCtl.text.trim();
            if (body.isEmpty) return;
            await widget.source.react(
              widget.mediaId,
              widget.kind,
              widget.number,
              body,
              atSeconds: widget.kind == SamePageKind.episode
                  ? (widget.currentSeconds ?? 0)
                  : null,
              atPage: widget.kind == SamePageKind.chapter
                  ? (widget.currentPage ?? 1)
                  : null,
            );
            _reactCtl.clear();
            await _load();
          },
        ),
      ],
    );
  }

  // ------------------------------------------------------------- بعد
  Widget _after() {
    if (!widget.completed) {
      return const _Note(
        'المجلس مقفل لين تكمل. '
        'هذا باش ما ينحرق عليك شيء من اللي جاي.',
      );
    }
    final poll = _poll;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (poll != null && poll.revealed) ...[
          _SecHead('نتيجة التوقع'),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              poll.myOption == null
                  ? 'ما توقعتش هذي المرة.'
                  : poll.myOption == poll.correctOption
                  ? 'أصبت! توقعك كان في محله.'
                  : 'ما أصبتش هذي المرة، والمجلس يعوضك.',
              style: TextStyle(
                color: _ink,
                fontSize: 17,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ],
        _SecHead('المجلس', hint: 'ناس كملوا نفس ${widget.kind.unitLabel}'),
        if (_council.isEmpty)
          const _Note('المجلس فاضي بعد. افتح الكلام.')
        else
          for (final p in _council.where((p) => p.parentId == null))
            _CouncilRow(
              post: p,
              replies: _council.where((r) => r.parentId == p.id).toList(),
            ),
        const SizedBox(height: 16),
        _Composer(
          controller: _councilCtl,
          hint: 'شن رأيك؟',
          onSend: () async {
            final body = _councilCtl.text.trim();
            if (body.isEmpty) return;
            await widget.source.councilPost(
              widget.mediaId,
              widget.kind,
              widget.number,
              body,
            );
            _councilCtl.clear();
            await _load();
          },
        ),
      ],
    );
  }
}

class _StageSeg extends StatelessWidget {
  const _StageSeg({
    required this.stage,
    required this.councilLocked,
    required this.onChanged,
  });
  final int stage;
  final bool councilLocked;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    const labels = ['قبل', 'أثناء', 'بعد'];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: anivioTone(0xFF17171C),
        border: Border.all(color: _line),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (var i = 0; i < 3; i++)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 280),
                  padding: const EdgeInsets.symmetric(vertical: 9),
                  decoration: BoxDecoration(
                    color: stage == i ? _crimson : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        labels[i],
                        style: TextStyle(
                          color: stage == i ? Colors.white : _dim,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (i == 2 && councilLocked) ...[
                        const SizedBox(width: 6),
                        Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: Color(0xFFFDA4AF),
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SecHead extends StatelessWidget {
  const _SecHead(this.title, {this.hint});
  final String title;
  final String? hint;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.only(bottom: 10, top: 18),
    decoration: BoxDecoration(
      border: Border(bottom: BorderSide(color: _line)),
    ),
    child: Row(
      children: [
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              color: _ink,
              fontSize: 18,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        if (hint != null)
          Text(hint!, style: TextStyle(color: _dim, fontSize: 12.5)),
      ],
    ),
  );
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.selected,
    required this.revealed,
    required this.correct,
    required this.share,
    required this.onTap,
  });
  final String label;
  final bool selected, revealed, correct;
  final double? share;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _line)),
        ),
        child: Row(
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? _crimson : Colors.transparent,
                border: Border.all(
                  color: selected ? _crimson : _dim,
                  width: 1.6,
                ),
              ),
              child: selected
                  ? const Icon(Icons.check, size: 14, color: Colors.white)
                  : null,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: _ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (revealed && correct)
              const Text(
                'الصح',
                style: TextStyle(
                  color: Color(0xFF4ADE80),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            if (share != null) ...[
              const SizedBox(width: 10),
              Text(
                '${(share! * 100).round()}%',
                style: TextStyle(
                  color: _dim,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ReactionRow extends StatelessWidget {
  const _ReactionRow({required this.reaction, required this.onPetal});
  final SamePageReaction reaction;
  final VoidCallback onPetal;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 2),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: _crimson,
            child: Text(
              reaction.username.isEmpty
                  ? '؟'
                  : reaction.username.characters.first,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      reaction.username,
                      style: TextStyle(
                        color: _ink,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      reaction.atLabel,
                      style: const TextStyle(
                        color: _rose,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                Text(
                  reaction.body,
                  style: TextStyle(color: _ink, fontSize: 15, height: 1.7),
                ),
              ],
            ),
          ),
          TextButton.icon(
            onPressed: onPetal,
            icon: Icon(
              Icons.local_florist,
              size: 15,
              color: reaction.minePetal ? _rose : _dim,
            ),
            label: Text(
              '${reaction.petals ?? 0}',
              style: TextStyle(
                color: reaction.minePetal ? _rose : _dim,
                fontSize: 12.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CouncilRow extends StatelessWidget {
  const _CouncilRow({required this.post, required this.replies});
  final SamePageCouncilPost post;
  final List<SamePageCouncilPost> replies;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 2),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            post.username,
            style: TextStyle(
              color: _ink,
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            post.body,
            style: TextStyle(color: _ink, fontSize: 15, height: 1.7),
          ),
          for (final r in replies)
            Padding(
              padding: const EdgeInsets.only(top: 10, right: 14),
              child: Container(
                padding: const EdgeInsets.only(right: 12),
                decoration: const BoxDecoration(
                  border: Border(
                    right: BorderSide(color: Color(0x66E11D48), width: 2),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      r.username,
                      style: TextStyle(
                        color: _ink,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      r.body,
                      style: TextStyle(
                        color: _ink,
                        fontSize: 14.5,
                        height: 1.7,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.hint,
    required this.onSend,
  });
  final TextEditingController controller;
  final String hint;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: controller,
            style: TextStyle(color: _ink, fontSize: 15),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(color: _dim),
              filled: true,
              fillColor: anivioTone(0xFF17171C),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide(color: _line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
                borderSide: BorderSide(color: _line),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 12,
              ),
            ),
          ),
        ),
        const SizedBox(width: 9),
        FilledButton(
          onPressed: onSend,
          style: FilledButton.styleFrom(
            backgroundColor: _crimson,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          ),
          child: const Text(
            'انشر',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
          ),
        ),
      ],
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text, {this.actionLabel, this.onAction});
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text, style: TextStyle(color: _dim, fontSize: 14.5, height: 1.8)),
        if (actionLabel != null)
          TextButton(
            onPressed: onAction,
            child: Text(
              actionLabel!,
              style: const TextStyle(color: _rose, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    ),
  );
}

/// Placement-map entry row (details / community / home): one hairline
/// row, no card, opens the council for a unit.
class SamePageEntryRow extends StatelessWidget {
  const SamePageEntryRow({
    super.key,
    required this.onTap,
    this.subtitle = 'توقع ميا، ردود اللحظة، والمجلس بعد الإكمال',
  });
  final VoidCallback onTap;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 2),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _line)),
        ),
        child: Row(
          children: [
            const MiaCharacter(size: 40),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'على نفس الصفحة',
                    style: TextStyle(
                      color: _ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(color: _dim, fontSize: 13.5, height: 1.65),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_left, color: _dim),
          ],
        ),
      ),
    );
  }
}
