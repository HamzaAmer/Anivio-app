/// الإنجازات والألقاب — titles and companions are earned, never
/// bought. Earned companions show their transparent image in full
/// colour; locked ones show as a dark silhouette with their name,
/// the requirement and progress. Choosing the assistant
/// (assistantName) goes back to the floating assistant. No cards
/// (owner rule 2026-12-23): hairline-separated rows directly on
/// the background, same style as the store/titles screens.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, LinearProgressIndicator;

import '../data/assistant_name.dart' show assistantName, withAssistantName;
import '../data/rewards.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/mia_character.dart' show MiaCharacter;
import '../glass/native_glass.dart' show GlassCircleButton;
import 'rewards_widgets.dart';

class ReferenceAchievementsScreen extends StatefulWidget {
  const ReferenceAchievementsScreen({super.key, this.onBack});
  final VoidCallback? onBack;

  @override
  State<ReferenceAchievementsScreen> createState() =>
      _ReferenceAchievementsScreenState();
}

class _ReferenceAchievementsScreenState
    extends State<ReferenceAchievementsScreen> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(RewardsRepository.instance.load());
  }

  Future<void> _selectTitle(RewardTitle title) async {
    if (_busy) return;
    setState(() => _busy = true);
    await RewardsRepository.instance.selectTitle(title);
    if (mounted) setState(() => _busy = false);
  }

  /// Null goes back to the floating assistant.
  Future<void> _selectCompanion(RewardItem? item) async {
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
              // companionOverride too: selecting a companion updates
              // it without re-emitting rewardsState.
              ValueListenableBuilder<String?>(
                valueListenable: companionOverride,
                builder: (context, _, _) => ValueListenableBuilder<RewardsState?>(
                  valueListenable: rewardsState,
                  builder: (context, state, _) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 10, 18, 168),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _head(),
                          if (state == null)
                            RewardsUnavailable(
                              title: 'الإنجازات مش متاحة توا',
                              onRetry: () => unawaited(
                                RewardsRepository.instance.load(force: true),
                              ),
                            )
                          else ...[
                            _sectionHead(
                              'الألقاب ',
                              'ما تنشراش بالبتلات. تنفتح بإنجاز حقيقي، وتختار واحد يظهر جنب اسمك في التعليقات والمجتمع والملف.',
                            ),
                            for (final title in rewardTitles)
                              _titleRow(title, state),
                            const SizedBox(height: 22),
                            _sectionHead(
                              'الرفقاء ',
                              'الرفيق ما ينشريش — تكسبه بإنجاز. تشوف ظله واسمه، وشكله الكامل ينفتح لما تكسبه. اختر رفيقك، أو ارجع لـ\u2068$name\u2069 العائمة.',
                            ),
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

  Widget _head() {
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
                  'الإنجازات والألقاب',
                  style: rewardText(23, FontWeight.w900, rewardInk, h: 1.2),
                ),
                const SizedBox(height: 2),
                Text(
                  'كل شيء هنا تكسبه بإنجاز حقيقي، ما ينشريش بالبتلات.',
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

  Widget _sectionHead(String title, String sub) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: rewardText(17, FontWeight.w900, rewardInk)),
          const SizedBox(height: 2),
          Text(
            sub,
            style: rewardText(12.5, FontWeight.w500, rewardMuted, h: 1.5),
          ),
        ],
      ),
    );
  }

  /// Same row logic as the store's titles screen.
  Widget _titleRow(RewardTitle title, RewardsState state) {
    final unlocked = state.titlesUnlocked.contains(title.id);
    final chosen = state.equipped.titleId == title.id;
    final progress = state.titleProgress(title);
    return Opacity(
      opacity: unlocked ? 1 : 0.78,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: chosen ? rewardGold.withValues(alpha: 0.65) : rewardLine,
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                TitleBadge(title),
                const Spacer(),
                if (!unlocked)
                  AnivioIcon('lock', size: 17, color: rewardMuted)
                else
                  _selectButton(
                    chosen: chosen,
                    onTap: chosen ? null : () => unawaited(_selectTitle(title)),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              withAssistantName(title.requirement),
              style: rewardText(13.5, FontWeight.w500, rewardMuted),
            ),
            const SizedBox(height: 8),
            if (unlocked)
              Text(
                'مفتوح عندك ',
                style: rewardText(12.5, FontWeight.w700, rewardGreen),
              )
            else ...[
              _progressBar(
                title.goal == 0 ? 0 : progress / title.goal,
                titleTierColour(title.tier),
              ),
              const SizedBox(height: 6),
              Text(
                'واصل $progress من ${title.goal}',
                style: rewardText(12.5, FontWeight.w500, rewardMuted),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Back to the floating assistant — always available.
  Widget _assistantRow(String name, RewardsState state) {
    final chosen = state.effectiveCompanionId == null;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: chosen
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
                  'رفيقتك الأصلية العائمة',
                  style: rewardText(12.5, FontWeight.w500, rewardMuted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _selectButton(
            chosen: chosen,
            onTap: chosen ? null : () => unawaited(_selectCompanion(null)),
          ),
        ],
      ),
    );
  }

  Widget _companionRow(RewardItem item, RewardsState state) {
    // Every catalog companion has an earning achievement.
    final achievement = companionAchievement(item)!;
    final earned = state.isCompanionEarned(item);
    final chosen = earned && state.effectiveCompanionId == item.id;
    final progress = state.companionProgress(item);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: chosen
                ? const Color(0xFFE11D48).withValues(alpha: 0.65)
                : rewardLine,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Earned: the transparent companion in full colour.
          // Locked: its dark silhouette, name still shown.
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
                  withAssistantName(item.name),
                  style: rewardText(
                    15,
                    FontWeight.w900,
                    earned ? rewardInk : rewardMuted,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  withAssistantName(achievement.requirement),
                  style: rewardText(12.5, FontWeight.w500, rewardMuted, h: 1.5),
                ),
                const SizedBox(height: 8),
                if (earned)
                  Text(
                    'كسبته ',
                    style: rewardText(12.5, FontWeight.w700, rewardGreen),
                  )
                else ...[
                  _progressBar(
                    achievement.goal == 0 ? 0 : progress / achievement.goal,
                    const Color(0xFFE11D48),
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
            _selectButton(
              chosen: chosen,
              onTap: chosen ? null : () => unawaited(_selectCompanion(item)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _selectButton({required bool chosen, required VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
        decoration: BoxDecoration(
          color: chosen ? rewardGold : rewardPanel2,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: chosen ? rewardGold : rewardLine),
        ),
        child: Text(
          chosen ? 'مختار ' : 'اختره',
          style: rewardText(
            13,
            FontWeight.w700,
            chosen ? const Color(0xFF15151B) : rewardInk,
          ),
        ),
      ),
    );
  }

  Widget _progressBar(double value, Color colour) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: LinearProgressIndicator(
        value: value.clamp(0.0, 1.0),
        minHeight: 6,
        backgroundColor: rewardPanel2,
        valueColor: AlwaysStoppedAnimation<Color>(colour),
      ),
    );
  }
}
