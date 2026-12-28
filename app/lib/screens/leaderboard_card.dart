/// لوحة المتصدرين — approved preview design, literal: gold/silver/
/// bronze podium with crown and pulsing halo for #1, sliding
/// أسبوعية/دائمة segmented control, trend chips, relative bars and
/// the «ترتيبك» card. Entrance is the app's staggered fade/rise;
/// points count up.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show LinearProgressIndicator;

import '../data/rewards.dart';
import 'rewards_widgets.dart';

const Color _silver = Color(0xFFDFE4EE);
const Color _bronze = Color(0xFFD08A4E);

class LeaderboardCard extends StatefulWidget {
  const LeaderboardCard({super.key});

  @override
  State<LeaderboardCard> createState() => _LeaderboardCardState();
}

class _LeaderboardCardState extends State<LeaderboardCard> {
  String _board = 'weekly';
  Leaderboard? _data;
  bool _failed = false;
  int? _lastWeeklyRank;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final data = await RewardsRepository.instance.leaderboard(_board);
      if (!mounted) return;
      // Rank-up toast (preview): weekly only.
      if (_board == 'weekly' && data.myRank != null) {
        final before = _lastWeeklyRank;
        if (before != null && data.myRank! < before) {
          rewardsToast.value = null;
          rewardsToast.value =
              '🏆 طلعت للمركز ${data.myRank} في اللوحة الأسبوعية!';
        }
        _lastWeeklyRank = data.myRank;
      }
      setState(() {
        _data = data;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _pick(String board) {
    if (board == _board) return;
    setState(() {
      _board = board;
      _data = null;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    return Container(
      margin: const EdgeInsets.only(bottom: 18),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: rewardPanel,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: rewardLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'لوحة المتصدرين',
                  style: rewardText(18, FontWeight.w900, rewardInk),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: rewardPink.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _board == 'weekly'
                      ? 'باقي ${data?.weekDaysLeft ?? '…'} أيام'
                      : 'من أول يوم',
                  style: rewardText(11.5, FontWeight.w700, rewardPink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _segmented(),
          const SizedBox(height: 10),
          Text.rich(
            _board == 'weekly'
                ? const TextSpan(
                    children: [
                      TextSpan(text: 'تتصفّر كل أسبوع — '),
                      TextSpan(
                        text: 'فرصة جديدة للكل',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                      TextSpan(text: '، والأول ياخد لقب «أسطورة الموسم».'),
                    ],
                  )
                : const TextSpan(
                    children: [
                      TextSpan(text: 'مجموع نشاطك من '),
                      TextSpan(
                        text: 'أول يوم',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                      TextSpan(
                        text:
                            ' في Anivio — هذي لوحة الأساطير، ما تتصفّرش أبداً.',
                      ),
                    ],
                  ),
            style: rewardText(12.5, FontWeight.w500, rewardMuted, h: 1.5),
          ),
          const SizedBox(height: 14),
          if (_failed)
            RewardsUnavailable(
              title: 'لوحة المتصدرين مش متاحة توا',
              onRetry: () => unawaited(_load()),
            )
          else if (data == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 26),
              child: Center(
                child: Text(
                  'جارٍ التحميل…',
                  style: rewardText(13, FontWeight.w500, rewardMuted),
                ),
              ),
            )
          else if (data.rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Center(
                child: Text(
                  'اللوحة فاضية توا — شاهد حلقة أو اقرأ فصل وكن أول اسم فيها 🌸',
                  textAlign: TextAlign.center,
                  style: rewardText(13, FontWeight.w500, rewardMuted, h: 1.6),
                ),
              ),
            )
          else ...[
            _podium(data.rows.take(3).toList()),
            for (var i = 3; i < data.rows.length; i++)
              _Rise(
                delayMs: 240 + (i - 3) * 80,
                child: _row(data.rows[i], data.rows.first.points),
              ),
            const SizedBox(height: 12),
            _Rise(delayMs: 520, child: _myRankCard(data)),
          ],
        ],
      ),
    );
  }

  Widget _segmented() {
    return Container(
      height: 42,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: rewardPanel2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: rewardLine),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final half = constraints.maxWidth / 2;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 380),
                curve: const Cubic(0.3, 1.25, 0.4, 1),
                // RTL: weekly is the first (right) half.
                right: _board == 'weekly' ? 0 : half,
                top: 0,
                bottom: 0,
                width: half,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFFE11D48),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Row(
                children: [
                  _segment('أسبوعية', 'weekly'),
                  _segment('دائمة', 'all'),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _segment(String label, String board) {
    final active = _board == board;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _pick(board),
        child: Center(
          child: Text(
            label,
            style: rewardText(
              14,
              FontWeight.w700,
              active ? const Color(0xFFFFFFFF) : rewardMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _podium(List<LeaderboardRow> top) {
    LeaderboardRow? at(int rank) {
      for (final r in top) {
        if (r.rank == rank) return r;
      }
      return null;
    }

    final first = at(1), second = at(2), third = at(3);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          flex: 100,
          child: second == null
              ? const SizedBox.shrink()
              : _Rise(delayMs: 90, child: _podiumColumn(second, 76, _silver)),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 118,
          child: first == null
              ? const SizedBox.shrink()
              : _Rise(delayMs: 0, child: _podiumColumn(first, 104, rewardGold)),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 100,
          child: third == null
              ? const SizedBox.shrink()
              : _Rise(delayMs: 180, child: _podiumColumn(third, 58, _bronze)),
        ),
      ],
    );
  }

  Widget _podiumColumn(LeaderboardRow r, double height, Color medal) {
    final isFirst = r.rank == 1;
    final avatarSize = isFirst ? 70.0 : 52.0;
    final title = r.cosmetics.title;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isFirst)
          Transform.rotate(
            angle: -8 * math.pi / 180,
            child: const Text('👑', style: TextStyle(fontSize: 24)),
          ),
        Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (isFirst) const _PulsingHalo(size: 92),
            FramedAvatar(
              size: avatarSize,
              frameId: r.cosmetics.frame,
              child: _avatarImage(r, avatarSize),
            ),
            Positioned(
              bottom: -9,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      medal,
                      Color.lerp(medal, const Color(0xFF000000), 0.25)!,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: rewardPanel, width: 2),
                ),
                child: Text(
                  '${r.rank}',
                  style: rewardText(
                    12,
                    FontWeight.w900,
                    const Color(0xFF15151B),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                r.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: rewardText(
                  14,
                  FontWeight.w900,
                  r.cosmetics.nameColour ?? rewardInk,
                ),
              ),
            ),
            if (r.isMe) ...[const SizedBox(width: 5), _mePill()],
          ],
        ),
        if (title != null) ...[
          const SizedBox(height: 4),
          TitleBadge(title, small: true),
        ],
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            _CountUp(r.points),
            if (r.trend != null && !r.isMe) ...[
              const SizedBox(width: 5),
              _trendChip(r.trend!),
            ],
          ],
        ),
        Text('نقطة', style: rewardText(10.5, FontWeight.w500, rewardMuted)),
        const SizedBox(height: 8),
        Container(
          height: height,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                medal.withValues(alpha: 0.85),
                medal.withValues(alpha: 0.25),
              ],
            ),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
          ),
          child: Center(
            child: Text(
              '${r.rank}',
              style: rewardText(
                30,
                FontWeight.w900,
                const Color(0xFF15151B).withValues(alpha: 0.55),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(LeaderboardRow r, int leaderPoints) {
    final title = r.cosmetics.title;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: r.isMe
            ? const Color(0xFFE11D48).withValues(alpha: 0.10)
            : rewardPanel2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: r.isMe
              ? const Color(0xFFE11D48).withValues(alpha: 0.55)
              : rewardLine,
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 26,
            child: Text(
              '${r.rank}',
              textAlign: TextAlign.center,
              style: rewardText(
                15,
                FontWeight.w900,
                r.isMe ? const Color(0xFFFB4D6D) : rewardMuted,
              ),
            ),
          ),
          const SizedBox(width: 8),
          FramedAvatar(
            size: 44,
            frameId: r.cosmetics.frame,
            child: _avatarImage(r, 44),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: rewardText(
                          14,
                          FontWeight.w900,
                          r.cosmetics.nameColour ?? rewardInk,
                        ),
                      ),
                    ),
                    if (r.isMe) ...[const SizedBox(width: 5), _mePill()],
                    if (r.trend != null && !r.isMe) ...[
                      const SizedBox(width: 5),
                      _trendChip(r.trend!),
                    ],
                  ],
                ),
                if (title != null) ...[
                  const SizedBox(height: 3),
                  TitleBadge(title, small: true),
                ],
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: leaderPoints == 0
                        ? 0
                        : (r.points / leaderPoints).clamp(0.0, 1.0),
                    minHeight: 5,
                    backgroundColor: rewardPanel,
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFFE11D48),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _CountUp(r.points),
              Text(
                'نقطة',
                style: rewardText(10.5, FontWeight.w500, rewardMuted),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _myRankCard(Leaderboard data) {
    final rank = data.myRank;
    final isFirst = rank == 1;
    final gap = (data.abovePoints != null)
        ? data.abovePoints! - data.myPoints + 1
        : null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFFE11D48).withValues(alpha: 0.18),
            rewardGold.withValues(alpha: 0.10),
          ],
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: const Color(0xFFE11D48).withValues(alpha: 0.55),
        ),
      ),
      child: Row(
        children: [
          Column(
            children: [
              Text(
                rank == null ? '—' : '#$rank',
                style: rewardText(22, FontWeight.w900, const Color(0xFFFB4D6D)),
              ),
              Text(
                'ترتيبك',
                style: rewardText(11, FontWeight.w500, rewardMuted),
              ),
            ],
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  isFirst
                      ? TextSpan(
                          children: [
                            const TextSpan(text: 'أنت '),
                            const TextSpan(
                              text: 'المتصدّر',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                            TextSpan(
                              text: _board == 'weekly'
                                  ? ' — حافظ على مكانك لنهاية الأسبوع 👑'
                                  : ' — حافظ على مكانك 👑',
                            ),
                          ],
                        )
                      : gap != null && data.aboveName != null
                      ? TextSpan(
                          children: [
                            const TextSpan(text: 'باقيلك '),
                            TextSpan(
                              text: '$gap نقطة',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            TextSpan(
                              text:
                                  ' وتعدّي ${data.aboveName} للمركز ${(rank ?? 2) - 1}',
                            ),
                          ],
                        )
                      : const TextSpan(
                          text: 'اكسب بتلات من المشاهدة والقراءة واطلع في اللوحة 🌸',
                        ),
                  style: rewardText(13, FontWeight.w500, rewardInk, h: 1.5),
                ),
                const SizedBox(height: 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: isFirst
                        ? 1
                        : (data.abovePoints == null || data.abovePoints == 0)
                        ? 0
                        : (data.myPoints / data.abovePoints!).clamp(0.0, 1.0),
                    minHeight: 6,
                    backgroundColor: rewardPanel,
                    valueColor: const AlwaysStoppedAnimation<Color>(rewardGold),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Column(
            children: [
              _CountUp(data.myPoints),
              Text(
                'نقطتك',
                style: rewardText(11, FontWeight.w500, rewardMuted),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _mePill() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xFFE11D48),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        'أنت',
        style: rewardText(10.5, FontWeight.w700, const Color(0xFFFFFFFF)),
      ),
    );
  }

  Widget _trendChip(int trend) {
    final (label, colour) = trend > 0
        ? ('▲$trend', rewardGreen)
        : trend < 0
        ? ('▼${-trend}', const Color(0xFFFB4D6D))
        : ('—', rewardMuted);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(label, style: rewardText(10.5, FontWeight.w700, colour)),
    );
  }

  Widget _avatarImage(LeaderboardRow r, double size) {
    final url = r.avatarUrl;
    if (url != null && url.isNotEmpty) {
      return Image.network(
        url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _initial(r, size),
      );
    }
    return _initial(r, size);
  }

  Widget _initial(LeaderboardRow r, double size) {
    final initial = r.name.trim().isEmpty ? '؟' : r.name.trim()[0];
    return Container(
      width: size,
      height: size,
      color: rewardPanel2,
      child: Center(
        child: Text(
          initial,
          style: rewardText(size * 0.4, FontWeight.w900, rewardInk),
        ),
      ),
    );
  }
}

/// Points count-up, 750ms ease-out (preview).
class _CountUp extends StatelessWidget {
  const _CountUp(this.value);
  final int value;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: value.toDouble()),
      duration: const Duration(milliseconds: 750),
      curve: Curves.easeOut,
      builder: (context, v, _) => Text(
        '${v.round()}',
        style: rewardText(16, FontWeight.w900, rewardInk),
      ),
    );
  }
}

/// Staggered fade/rise entrance.
class _Rise extends StatefulWidget {
  const _Rise({required this.delayMs, required this.child});
  final int delayMs;
  final Widget child;

  @override
  State<_Rise> createState() => _RiseState();
}

class _RiseState extends State<_Rise> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(Duration(milliseconds: widget.delayMs), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = CurvedAnimation(parent: _c, curve: Curves.easeOut);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, 0.08),
          end: Offset.zero,
        ).animate(curved),
        child: widget.child,
      ),
    );
  }
}

/// Pulsing gold halo behind #1 (2.6s).
class _PulsingHalo extends StatefulWidget {
  const _PulsingHalo({required this.size});
  final double size;

  @override
  State<_PulsingHalo> createState() => _PulsingHaloState();
}

class _PulsingHaloState extends State<_PulsingHalo>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2600),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = Curves.easeInOut.transform(_c.value);
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: rewardGold.withValues(alpha: 0.25 + 0.3 * t),
                blurRadius: 22 + 14 * t,
                spreadRadius: 2 + 4 * t,
              ),
            ],
          ),
        );
      },
    );
  }
}
