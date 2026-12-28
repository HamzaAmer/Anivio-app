/// Shared بتلات ساكورا widgets: title badge, frame ring, the Home
/// chips + daily-quests card. Preview `anivio-store-titles-preview`
/// literal copy and colours; surfaces follow the app palette so
/// light mode reads correctly.
library;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show LinearProgressIndicator;

import '../data/rewards.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';

const Color rewardGold = Color(0xFFF5C451);
const Color rewardGreen = Color(0xFF34D399);
const Color rewardPink = Color(0xFFFFB7C9);

TextStyle rewardText(double size, FontWeight w, Color c, {double? h}) =>
    TextStyle(
      fontFamily: AnivioType.arabicFace,
      fontSize: size,
      fontWeight: w,
      height: h,
      color: c,
    );

Color get rewardPanel => anivioTone(0xFF101013);
Color get rewardPanel2 => anivioTone(0xFF17171C);
Color get rewardInk => anivioTone(0xFFF5F3F4);
Color get rewardMuted => anivioTone(0xFFA7A3AB);
Color get rewardLine => anivioTone(0xFF232329);

Color titleTierColour(TitleTier tier) => switch (tier) {
  TitleTier.gold => rewardGold,
  TitleTier.silver => const Color(0xFFDFE4EE),
  TitleTier.rose => const Color(0xFFFB4D6D),
};

/// «🏅 بداية الحكاية» badge beside a name.
class TitleBadge extends StatelessWidget {
  const TitleBadge(this.title, {super.key, this.small = false});
  final RewardTitle title;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final colour = titleTierColour(title.tier);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: small ? 7 : 9,
        vertical: small ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colour.withValues(alpha: 0.55)),
      ),
      child: Text(
        '🏅 ${title.name}',
        maxLines: 1,
        style: rewardText(small ? 10.5 : 11.5, FontWeight.w700, colour),
      ),
    );
  }
}

/// Avatar with the equipped frame ring (dashed for the winter frame).
class FramedAvatar extends StatelessWidget {
  const FramedAvatar({
    super.key,
    required this.size,
    required this.child,
    this.frameId,
  });
  final double size;
  final Widget child;
  final String? frameId;

  @override
  Widget build(BuildContext context) {
    final item = rewardItemById(frameId);
    final ring = item?.colour;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: ring == null ? null : Border.all(color: ring, width: 3),
        boxShadow: ring == null
            ? null
            : [BoxShadow(color: ring.withValues(alpha: 0.45), blurRadius: 10)],
      ),
      child: ClipOval(child: child),
    );
  }
}

/// Home strip under the greeting: three chips + مهام اليوم card.
/// Renders nothing until rewards load (no invented numbers).
class RewardsHomeStrip extends StatelessWidget {
  const RewardsHomeStrip({
    super.key,
    required this.onOpenStore,
    required this.onOpenTitles,
  });
  final VoidCallback onOpenStore;
  final VoidCallback onOpenTitles;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<RewardsState?>(
      valueListenable: rewardsState,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        final title = rewardTitleById(state.equipped.titleId);
        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _chip(
                          '🌸 ${state.balance} بتلة',
                          hot: true,
                          onTap: onOpenStore,
                        ),
                        _chip('🔥 سلسلة ${state.streakDays} أيام'),
                        if (title != null)
                          _chip('🏅 ${title.name}', onTap: onOpenTitles),
                      ],
                    ),
                  ),
                  if (rewardItemById(state.equipped.companion)?.asset != null)
                    Image.asset(
                      rewardItemById(state.equipped.companion)!.asset!,
                      height: 64,
                      fit: BoxFit.contain,
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _questsCard(state),
            ],
          ),
        );
      },
    );
  }

  Widget _chip(String label, {bool hot = false, VoidCallback? onTap}) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
      decoration: BoxDecoration(
        color: hot
            ? const Color(0xFFE11D48).withValues(alpha: 0.16)
            : rewardPanel,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: hot
              ? const Color(0xFFE11D48).withValues(alpha: 0.55)
              : rewardLine,
        ),
      ),
      child: Text(
        label,
        style: rewardText(
          13,
          FontWeight.w700,
          hot ? const Color(0xFFFB4D6D) : rewardInk,
        ),
      ),
    );
    if (onTap == null) return chip;
    return GestureDetector(onTap: onTap, child: chip);
  }

  Widget _questsCard(RewardsState state) {
    final done = state.questsDone;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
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
                  'مهام اليوم',
                  style: rewardText(16, FontWeight.w900, rewardInk),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: rewardPanel2,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '$done من 3',
                  style: rewardText(11.5, FontWeight.w700, rewardMuted),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _questRow('شاهد حلقة كاملة', 10, state.questEpisode),
          _questRow('اقرأ فصل', 8, state.questChapter),
          _questRow('انشر تعليق أو رد', 5, state.questComment),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: done / 3,
              minHeight: 6,
              backgroundColor: rewardPanel2,
              valueColor: const AlwaysStoppedAnimation<Color>(
                Color(0xFFE11D48),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            state.questBonus
                ? 'كملت مهام اليوم وخديت مكافأتك 🎉 ارجع بكرة لمهام جديدة.'
                : 'أكمل الثلاثة وخود مكافأة إضافية +20 بتلة',
            style: rewardText(12.5, FontWeight.w500, rewardMuted),
          ),
          const SizedBox(height: 4),
          Text(
            'سقف الكسب اليومي من الحلقات والفصول: 60 بتلة — كسبت اليوم ${state.capUsed} منها. هكي ما فيش طحن ولا غش، والدخول كل يوم هو الطريق.',
            style: rewardText(
              11.5,
              FontWeight.w500,
              rewardMuted.withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }

  Widget _questRow(String name, int reward, bool done) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: done ? const Color(0xFFE11D48) : rewardPanel2,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: done ? const Color(0xFFE11D48) : rewardLine,
              ),
            ),
            child: done
                ? const Center(
                    child: Text(
                      '✓',
                      style: TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              name,
              style: rewardText(
                14,
                FontWeight.w700,
                done ? rewardMuted : rewardInk,
              ).copyWith(decoration: done ? TextDecoration.lineThrough : null),
            ),
          ),
          Text(
            '+$reward 🌸',
            style: rewardText(13, FontWeight.w700, rewardPink),
          ),
        ],
      ),
    );
  }
}

/// Equipped look for one author (frame / name colour / title),
/// fetched once and cached in the repository. Renders the plain
/// look until it arrives — never blocks the comment.
class CosmeticsBuilder extends StatelessWidget {
  const CosmeticsBuilder({
    super.key,
    required this.userId,
    required this.builder,
  });
  final String userId;
  final Widget Function(RewardCosmetics cosmetics) builder;

  @override
  Widget build(BuildContext context) {
    // My own look is already live in rewardsState.
    return ValueListenableBuilder<RewardsState?>(
      valueListenable: rewardsState,
      builder: (context, state, _) {
        return FutureBuilder<Map<String, RewardCosmetics>>(
          future: RewardsRepository.instance.cosmeticsFor([userId]),
          builder: (context, snap) {
            final cosmetics = snap.data?[userId] ?? const RewardCosmetics();
            return builder(cosmetics);
          },
        );
      },
    );
  }
}

/// Honest unavailable panel for store/titles/leaderboard when the
/// server side is not applied or unreachable.
class RewardsUnavailable extends StatelessWidget {
  const RewardsUnavailable({
    super.key,
    required this.onRetry,
    this.title = 'المتجر مش متاح توا',
  });
  final VoidCallback onRetry;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: rewardPanel,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: rewardLine),
      ),
      child: Column(
        children: [
          Text(title, style: rewardText(16, FontWeight.w900, rewardInk)),
          const SizedBox(height: 6),
          Text(
            'بتلاتك وألقابك محفوظة في حسابك، بس ما قدرناش نوصلوا للخادم توا.',
            textAlign: TextAlign.center,
            style: rewardText(13, FontWeight.w500, rewardMuted, h: 1.5),
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: onRetry,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFE11D48),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                'إعادة المحاولة',
                style: rewardText(
                  13.5,
                  FontWeight.w700,
                  const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
