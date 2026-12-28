/// متجر البتلات + الألقاب — approved preview
/// `anivio-store-titles-preview` screens 2 and 3, literal copy,
/// prices and states. Buy = buy + equip in one tap; titles are
/// earned, never bought. Companions are earned by achievements
/// too, so the store never lists them (frames, name colours,
/// backgrounds and assistant motions only).
/// No cards (owner rule 2026-12-23): items
/// and titles are hairline-separated rows directly on the
/// background; only the preview swatches, chips and buttons keep
/// their shape.
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show Material, LinearProgressIndicator;

import '../data/rewards.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/anivio_tokens.dart';
import '../glass/native_glass.dart' show GlassCircleButton;
import 'real_data_widgets.dart' show CurrentAvatar;
import 'rewards_widgets.dart';

Widget _head({
  required String title,
  required String sub,
  required VoidCallback? onBack,
  Widget? trailing,
}) {
  return Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GlassCircleButton(
          onTap: onBack,
          symbol: 'chevron.right',
          label: 'رجوع',
          size: 42,
          fallback: AnivioPressable(
            onTap: onBack,
            behavior: HitTestBehavior.opaque,
            semanticLabel: 'رجوع',
            child: SizedBox(
              width: 42,
              height: 42,
              child: Center(
                child: AnivioIcon('chevron-right', size: 19, color: rewardInk),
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
                title,
                style: rewardText(23, FontWeight.w900, rewardInk, h: 1.2),
              ),
              const SizedBox(height: 2),
              Text(
                sub,
                style: rewardText(12.5, FontWeight.w500, rewardMuted, h: 1.45),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 10), trailing],
      ],
    ),
  );
}

class ReferenceStoreScreen extends StatefulWidget {
  const ReferenceStoreScreen({
    super.key,
    this.onBack,
    this.initialCategory = RewardCategory.frame,
  });
  final VoidCallback? onBack;
  final RewardCategory initialCategory;

  @override
  State<ReferenceStoreScreen> createState() => _ReferenceStoreScreenState();
}

class _ReferenceStoreScreenState extends State<ReferenceStoreScreen> {
  // Companions left the store (earned, never sold): a companion
  // initial category falls back to frames.
  late RewardCategory _category =
      widget.initialCategory == RewardCategory.companion
      ? RewardCategory.frame
      : widget.initialCategory;
  String? _shakeItem;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(RewardsRepository.instance.load());
  }

  Future<void> _tapItem(RewardItem item, RewardsState state) async {
    if (_busy) return;
    final equippedId = switch (item.category) {
      RewardCategory.frame => state.equipped.frame,
      RewardCategory.nameColor => state.equipped.nameColor,
      RewardCategory.background => state.equipped.background,
      RewardCategory.companion => state.equipped.companion,
      RewardCategory.miaMotion => state.equipped.miaMotion,
    };
    if (equippedId == item.id) {
      rewardsToast.value = null;
      rewardsToast.value = 'هذا مجهّز عندك أصلاً 🌸';
      return;
    }
    setState(() => _busy = true);
    if (state.inventory.contains(item.id)) {
      await RewardsRepository.instance.equip(item);
    } else {
      final missing = await RewardsRepository.instance.buy(item);
      if (missing > 0 && mounted) {
        setState(() => _shakeItem = item.id);
        rewardsToast.value = null;
        rewardsToast.value =
            'ناقصك $missing بتلة على «${item.name}» — كمل مهام اليوم وتقرّب 🌸';
        Timer(const Duration(milliseconds: 500), () {
          if (mounted) setState(() => _shakeItem = null);
        });
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: ValueListenableBuilder<RewardsState?>(
          valueListenable: rewardsState,
          builder: (context, state, _) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 168),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _head(
                    title: 'متجر البتلات 🌸',
                    sub: 'كل شيء هنا شكلي بس. ما فيش شيء يقفل حلقة ولا فصل.',
                    onBack: widget.onBack,
                    trailing: state == null
                        ? null
                        : Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFE11D48)
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: const Color(0xFFE11D48)
                                    .withValues(alpha: 0.55),
                              ),
                            ),
                            child: Text(
                              '🌸 ${state.balance} بتلة معاك',
                              style: rewardText(
                                12.5,
                                FontWeight.w700,
                                const Color(0xFFFB4D6D),
                              ),
                            ),
                          ),
                  ),
                  if (state == null)
                    RewardsUnavailable(
                      onRetry: () => unawaited(
                        RewardsRepository.instance.load(force: true),
                      ),
                    )
                  else ...[
                    _categoryPills(),
                    const SizedBox(height: 14),
                    for (final item in rewardCatalog.where(
                      (i) => i.category == _category,
                    ))
                      _itemRow(item, state),
                    const SizedBox(height: 8),
                    _earnSection(),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _categoryPills() {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final c in RewardCategory.values.where(
            (c) => c != RewardCategory.companion,
          )) ...[
            GestureDetector(
              onTap: () => setState(() => _category = c),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: c == _category ? rewardInk : rewardPanel,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: c == _category ? rewardInk : rewardLine,
                  ),
                ),
                child: Text(
                  c.label,
                  style: rewardText(
                    13.5,
                    FontWeight.w700,
                    c == _category ? rewardPanel : rewardInk,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _itemRow(RewardItem item, RewardsState state) {
    final owned = state.inventory.contains(item.id);
    final equippedId = switch (item.category) {
      RewardCategory.frame => state.equipped.frame,
      RewardCategory.nameColor => state.equipped.nameColor,
      RewardCategory.background => state.equipped.background,
      RewardCategory.companion => state.equipped.companion,
      RewardCategory.miaMotion => state.equipped.miaMotion,
    };
    final equipped = equippedId == item.id;
    final afford = state.balance >= item.price;
    final buttonLabel = equipped
        ? 'مجهّز ✓'
        : owned
        ? 'جهّز'
        : '🌸 ${item.price}';
    final buttonColour = equipped
        ? rewardGreen
        : (owned || afford)
        ? const Color(0xFFE11D48)
        : rewardPanel2;
    return _Shake(
      active: _shakeItem == item.id,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: equipped
                  ? const Color(0xFFE11D48).withValues(alpha: 0.65)
                  : rewardLine,
            ),
          ),
        ),
        child: Row(
          children: [
            _thumb(item),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.name,
                    style: rewardText(15, FontWeight.w900, rewardInk),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.description,
                    style: rewardText(12.5, FontWeight.w500, rewardMuted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            GestureDetector(
              onTap: () => unawaited(_tapItem(item, state)),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: buttonColour,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  buttonLabel,
                  style: rewardText(
                    13.5,
                    FontWeight.w700,
                    (owned || afford || equipped)
                        ? const Color(0xFFFFFFFF)
                        : rewardMuted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _thumb(RewardItem item) {
    const size = 58.0;
    return switch (item.category) {
      RewardCategory.frame => FramedAvatar(
        size: size,
        frameId: item.id,
        child: const CurrentAvatar(),
      ),
      RewardCategory.nameColor => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: rewardPanel2,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Center(
          child: Text(
            'حمزة',
            style: rewardText(15, FontWeight.w900, item.colour ?? rewardInk),
          ),
        ),
      ),
      RewardCategory.background => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors:
                item.gradient ?? const [Color(0xFF1A1A20), Color(0xFF0C0C0F)],
          ),
        ),
      ),
      RewardCategory.companion => ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Image.asset(
          item.asset!,
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      ),
      RewardCategory.miaMotion => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: rewardPanel2,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Center(
          child: Text(
            '🌸',
            style: TextStyle(
              fontSize: 26,
              fontFamily: AnivioType.arabicFace,
              color: rewardInk,
            ),
          ),
        ),
      ),
    };
  }

  Widget _earnSection() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: rewardLine),
          bottom: BorderSide(color: rewardLine),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'من وين تجي البتلات؟',
            style: rewardText(15, FontWeight.w900, rewardInk),
          ),
          const SizedBox(height: 6),
          Text(
            'حلقة كاملة +10 · فصل +8 · مهام اليوم +20 · عمل كامل +50 · دخول يومي +15. بلا إعلانات وبلا شراء.',
            style: rewardText(13, FontWeight.w500, rewardMuted, h: 1.6),
          ),
        ],
      ),
    );
  }
}

/// Preview shake on insufficient petals.
class _Shake extends StatefulWidget {
  const _Shake({required this.active, required this.child});
  final bool active;
  final Widget child;

  @override
  State<_Shake> createState() => _ShakeState();
}

class _ShakeState extends State<_Shake> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );

  @override
  void didUpdateWidget(_Shake old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) _c.forward(from: 0);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value;
        final dx = t == 0 ? 0.0 : (t * 6 % 2 < 1 ? -6.0 : 6.0) * (1 - t);
        return Transform.translate(offset: Offset(dx, 0), child: child);
      },
      child: widget.child,
    );
  }
}

class ReferenceTitlesScreen extends StatefulWidget {
  const ReferenceTitlesScreen({super.key, this.onBack});
  final VoidCallback? onBack;

  @override
  State<ReferenceTitlesScreen> createState() => _ReferenceTitlesScreenState();
}

class _ReferenceTitlesScreenState extends State<ReferenceTitlesScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(RewardsRepository.instance.load());
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: ValueListenableBuilder<RewardsState?>(
          valueListenable: rewardsState,
          builder: (context, state, _) {
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 168),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _head(
                    title: 'الألقاب 🏅',
                    sub: 'ما تنشراش بالبتلات. تنفتح بإنجاز حقيقي، وتختار واحد يظهر جنب اسمك في التعليقات والمجتمع والملف.',
                    onBack: widget.onBack,
                  ),
                  if (state == null)
                    RewardsUnavailable(
                      title: 'الألقاب مش متاحة توا',
                      onRetry: () => unawaited(
                        RewardsRepository.instance.load(force: true),
                      ),
                    )
                  else
                    for (final title in rewardTitles) _titleRow(title, state),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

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
                  const Text('🔒', style: TextStyle(fontSize: 17))
                else
                  GestureDetector(
                    onTap: chosen
                        ? null
                        : () => unawaited(
                            RewardsRepository.instance.selectTitle(title),
                          ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 15,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: chosen ? rewardGold : rewardPanel2,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: chosen ? rewardGold : rewardLine,
                        ),
                      ),
                      child: Text(
                        chosen ? 'مختار ✓' : 'اختره',
                        style: rewardText(
                          13,
                          FontWeight.w700,
                          chosen ? const Color(0xFF15151B) : rewardInk,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              title.requirement,
              style: rewardText(13.5, FontWeight.w500, rewardMuted),
            ),
            const SizedBox(height: 8),
            if (unlocked)
              Text(
                'مفتوح عندك 🎉',
                style: rewardText(12.5, FontWeight.w700, rewardGreen),
              )
            else ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: title.goal == 0 ? 0 : progress / title.goal,
                  minHeight: 6,
                  backgroundColor: rewardPanel2,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    titleTierColour(title.tier),
                  ),
                ),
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
}
