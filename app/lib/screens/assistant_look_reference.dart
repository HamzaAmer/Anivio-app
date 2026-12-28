/// شكل المساعد الشخصي — who stands beside you: the assistant
/// (assistantName, the real MiaCharacter) first, then the twelve
/// companions. Companions are earned by achievement, never bought:
/// locked ones show as a dark silhouette with their name, how to
/// earn them and progress; earned ones show in full colour and can
/// be activated here. No cards (owner rule 2026-12-23):
/// hairline-separated rows directly on the background.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, LinearProgressIndicator;

import '../data/assistant_name.dart' show assistantName;
import '../data/rewards.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/mia_character.dart' show MiaCharacter;
import '../glass/native_glass.dart' show GlassCircleButton;
import 'rewards_widgets.dart';

class ReferenceAssistantLookScreen extends StatefulWidget {
  const ReferenceAssistantLookScreen({super.key, this.onBack});
  final VoidCallback? onBack;

  @override
  State<ReferenceAssistantLookScreen> createState() =>
      _ReferenceAssistantLookScreenState();
}

class _ReferenceAssistantLookScreenState
    extends State<ReferenceAssistantLookScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(RewardsRepository.instance.load());
  }

  /// Null activates the assistant herself.
  Future<void> _activate(RewardItem? item) async {
    if (_busy) return;
    setState(() => _busy = true);
    await RewardsRepository.instance.selectCompanion(item);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: ValueListenableBuilder<String>(
          valueListenable: assistantName,
          builder: (context, name, _) =>
              // companionOverride too: activating a companion updates
              // it without re-emitting rewardsState.
              ValueListenableBuilder<String?>(
                valueListenable: companionOverride,
                builder: (context, _, _) =>
                    ValueListenableBuilder<RewardsState?>(
                      valueListenable: rewardsState,
                      builder: (context, state, _) {
                        return SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(18, 10, 18, 168),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _head(name),
                              if (state == null)
                                RewardsUnavailable(
                                  title: 'شكل المساعد مش متاح توا',
                                  onRetry: () => unawaited(
                                    RewardsRepository.instance.load(
                                      force: true,
                                    ),
                                  ),
                                )
                              else ...[
                                _assistantRow(name, state),
                                for (final item in rewardCatalog.where(
                                  (i) => i.category == RewardCategory.companion,
                                ))
                                  _companionRow(item, state),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
              ),
        ),
      ),
    );
  }

  Widget _head(String name) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GlassCircleButton(
            onTap: widget.onBack,
            symbol: 'chevron.right',
            label: 'رجوع',
            size: 42,
            fallback: AnivioPressable(
              onTap: widget.onBack,
              behavior: HitTestBehavior.opaque,
              semanticLabel: 'رجوع',
              child: SizedBox(
                width: 42,
                height: 42,
                child: Center(
                  child: AnivioIcon(
                    'chevron-right',
                    size: 19,
                    color: rewardInk,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'شكل المساعد الشخصي',
                  style: rewardText(23, FontWeight.w900, rewardInk, h: 1.2),
                ),
                const SizedBox(height: 2),
                Text(
                  'اختر من يرافقك: \u2068$name\u2069، أو رفيق كسبته بإنجاز. الرفقاء ما ينشروش — تشوف ظلهم واسمهم، وشكلهم الكامل ينفتح لما تكسبهم.',
                  style: rewardText(
                    12.5,
                    FontWeight.w500,
                    rewardMuted,
                    h: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The assistant herself — always available, first row.
  Widget _assistantRow(String name, RewardsState state) {
    final active = state.effectiveCompanion == null;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: active
                ? const Color(0xFFE11D48).withValues(alpha: 0.65)
                : rewardLine,
          ),
        ),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            height: 72,
            child: Center(child: MiaCharacter(size: 52, semanticLabel: name)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: rewardText(15, FontWeight.w900, rewardInk)),
                const SizedBox(height: 2),
                Text(
                  'مساعدتك الأصلية العائمة',
                  style: rewardText(12.5, FontWeight.w500, rewardMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _activateButton(
            active: active,
            activeLabel: 'مفعّلة ',
            onTap: active ? null : () => unawaited(_activate(null)),
          ),
        ],
      ),
    );
  }

  Widget _companionRow(RewardItem item, RewardsState state) {
    // Every catalog companion has an earning achievement.
    final achievement = companionAchievement(item)!;
    final earned = state.isCompanionEarned(item);
    final active = earned && state.effectiveCompanionId == item.id;
    final progress = state.companionProgress(item);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: active
                ? const Color(0xFFE11D48).withValues(alpha: 0.65)
                : rewardLine,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 56,
            height: 72,
            child: Center(
              child: CompanionImage(item: item, earned: earned, height: 72),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.name,
                  style: rewardText(
                    15,
                    FontWeight.w900,
                    earned ? rewardInk : rewardMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  achievement.requirement,
                  style: rewardText(12.5, FontWeight.w500, rewardMuted, h: 1.5),
                ),
                const SizedBox(height: 8),
                if (earned)
                  Text(
                    'كسبته ',
                    style: rewardText(12.5, FontWeight.w700, rewardGreen),
                  )
                else ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: achievement.goal == 0
                          ? 0
                          : (progress / achievement.goal).clamp(0.0, 1.0),
                      minHeight: 6,
                      backgroundColor: rewardPanel2,
                      valueColor: const AlwaysStoppedAnimation<Color>(
                        Color(0xFFE11D48),
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'واصل $progress من ${achievement.goal}',
                    style: rewardText(12.5, FontWeight.w500, rewardMuted),
                  ),
                ],
              ],
            ),
          ),
          if (earned) ...[
            const SizedBox(width: 10),
            _activateButton(
              active: active,
              activeLabel: 'مفعّل ',
              onTap: active ? null : () => unawaited(_activate(item)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _activateButton({
    required bool active,
    required String activeLabel,
    required VoidCallback? onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
        decoration: BoxDecoration(
          color: active ? rewardGold : rewardPanel2,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: active ? rewardGold : rewardLine),
        ),
        child: Text(
          active ? activeLabel : 'تفعيل',
          style: rewardText(
            13,
            FontWeight.w700,
            active ? const Color(0xFF15151B) : rewardInk,
          ),
        ),
      ),
    );
  }
}
