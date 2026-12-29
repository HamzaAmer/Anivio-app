/// Shared بتلات ساكورا widgets: title badge, frame ring, the Home
/// chips, and the daily-quests section (More only). Preview `anivio-store-titles-preview`
/// literal copy and colours; no cards (owner rule 2026-12-23) —
/// content sits directly on the background between hairlines, and
/// colours follow the app palette so light mode reads correctly.
library;

import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show LinearProgressIndicator;

import '../data/rewards.dart';
import '../design/anivio_icons.dart' show AnivioIcon;
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';

const Color rewardGold = Color(0xFFF5C451);
const Color rewardGreen = Color(0xFF34D399);
Color get rewardPink =>
    anivioLightMode ? const Color(0xFFE11D48) : const Color(0xFFFFB7C9);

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

/// Tier colours read on both appearances: the dark silver/gold
/// are near-white/pale and vanished on the light background
/// (Hamza), so light mode takes deep counterparts.
Color titleTierColour(TitleTier tier) => switch (tier) {
  TitleTier.gold => anivioLightMode ? const Color(0xFF92400E) : rewardGold,
  TitleTier.silver =>
    anivioLightMode ? const Color(0xFF475569) : const Color(0xFFDFE4EE),
  TitleTier.rose =>
    anivioLightMode ? const Color(0xFFE11D48) : const Color(0xFFFB4D6D),
};

/// « أول العهد» badge beside a name.
class TitleBadge extends StatelessWidget {
  const TitleBadge(this.title, {super.key, this.small = false});
  final RewardTitle title;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final colour = titleTierColour(title.tier);
    return Container(
      constraints: const BoxConstraints(maxWidth: 230),
      padding: EdgeInsets.symmetric(
        horizontal: small ? 7 : 9,
        vertical: small ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: colour.withValues(alpha: anivioLightMode ? 0.10 : 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: colour.withValues(alpha: anivioLightMode ? 0.75 : 0.55),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnivioIcon('medal', size: small ? 12 : 13, color: colour),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              title.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: rewardText(small ? 10.5 : 11.5, FontWeight.w700, colour),
            ),
          ),
        ],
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
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: ring == null ? null : Border.all(color: ring, width: 3),
                boxShadow: ring == null
                    ? null
                    : [
                        BoxShadow(
                          color: ring.withValues(alpha: 0.45),
                          blurRadius: 10,
                        ),
                      ],
              ),
              child: ClipOval(child: child),
            ),
          ),
          if (item?.asset != null)
            Positioned(
              left: -size * 0.24,
              right: -size * 0.24,
              top: -size * 0.24,
              bottom: -size * 0.24,
              // The generated frames' decoration ring sits at
              // ~0.2-0.43 of the artwork width. At the old 1.28x
              // box with an avatar-sized hole, the clip ate the
              // whole ring but its tips — frame invisible outside
              // the avatar (Hamza). At 1.48x with the hole cut a
              // little inside the avatar edge, a clear decoration
              // band blooms around the avatar and the face (centre
              // of the hole) stays uncovered.
              child: IgnorePointer(
                child: ClipPath(
                  clipper: _FrameHoleClipper(size * 0.44),
                  child: Image.asset(item!.asset!, fit: BoxFit.contain),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Even-odd clip: everything except the avatar circle.
class _FrameHoleClipper extends CustomClipper<Path> {
  const _FrameHoleClipper(this.radius);
  final double radius;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addOval(
      Rect.fromCircle(
        center: Offset(size.width / 2, size.height / 2),
        radius: radius,
      ),
    );

  @override
  bool shouldReclip(_FrameHoleClipper old) => old.radius != radius;
}

/// Shared frame overlay for the profile hero (same hole rule).
class FrameOverlay extends StatelessWidget {
  const FrameOverlay({
    super.key,
    required this.asset,
    required this.avatarDiameter,
  });
  final String asset;
  final double avatarDiameter;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ClipPath(
      clipper: _FrameHoleClipper(avatarDiameter * 0.44),
      child: Image.asset(asset, fit: BoxFit.contain),
    ),
  );
}

/// Home strip under the greeting: petals / streak / title chips
/// only — no companion/outfit image here (Hamza). Daily quests are NOT here — they
/// live in More only ([RewardsQuestsSection]). Renders nothing
/// until rewards load (no invented numbers).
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
    // companionOverride too: selecting a companion updates it
    // without re-emitting rewardsState.
    return ValueListenableBuilder<String?>(
      valueListenable: companionOverride,
      builder: (context, _, _) => ValueListenableBuilder<RewardsState?>(
        valueListenable: rewardsState,
        builder: (context, state, _) {
          if (state == null) return const SizedBox.shrink();
          final title = rewardTitleById(state.equipped.titleId);
          return Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _chip(
                        '${state.balance} بتلة',
                        hot: true,
                        onTap: onOpenStore,
                      ),
                      _chip(
                        'سلسلة ${state.streakDays} أيام',
                        icon: 'flame',
                        iconColour: state.streakLit
                            ? const Color(0xFFF97316)
                            : AnivioColour.faint,
                      ),
                      if (title != null)
                        _chip(
                          title.name,
                          icon: 'medal',
                          iconColour: titleTierColour(title.tier),
                          onTap: onOpenTitles,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _chip(
    String label, {
    bool hot = false,
    VoidCallback? onTap,
    String? icon,
    Color iconColour = const Color(0xFFF97316),
  }) {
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
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            AnivioIcon(icon, size: 15, color: iconColour),
            const SizedBox(width: 6),
          ],
          Text(
            label,
            style: rewardText(
              13,
              FontWeight.w700,
              hot ? const Color(0xFFFB4D6D) : rewardInk,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return chip;
    return GestureDetector(onTap: onTap, child: chip);
  }
}

/// مهام اليوم — daily quests, shown in More (settings) only, never
/// on Home. Hairline section directly on the background; renders
/// nothing until rewards load (no invented numbers).
class RewardsQuestsSection extends StatelessWidget {
  const RewardsQuestsSection({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<RewardsState?>(
      valueListenable: rewardsState,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        return _section(state);
      },
    );
  }

  Widget _section(RewardsState state) {
    final done = state.questsDone;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(vertical: 10),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: rewardLine),
          bottom: BorderSide(color: rewardLine),
        ),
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
          const SizedBox(height: 4),
          _questRow('شاهد حلقة كاملة', 10, state.questEpisode),
          _questRow('اقرأ فصل', 8, state.questChapter),
          _questRow('انشر تعليق أو رد', 5, state.questComment),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: done / 3,
              minHeight: 4,
              backgroundColor: rewardPanel2,
              valueColor: const AlwaysStoppedAnimation<Color>(
                Color(0xFFE11D48),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            state.questBonus
                ? 'كملت مهام اليوم وخديت مكافأتك  ارجع بكرة لمهام جديدة.'
                : 'أكمل الثلاثة وخود مكافأة إضافية +20 بتلة',
            style: rewardText(12.5, FontWeight.w500, rewardMuted),
          ),
          const SizedBox(height: 4),
          Text(
            'سقف الحلقات والفصول اليوم: ${state.capUsed} من 60 بتلة.',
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
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: rewardLine)),
      ),
      child: Row(
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: done ? const Color(0xFFE11D48) : rewardPanel2,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(
                color: done ? const Color(0xFFE11D48) : rewardLine,
              ),
            ),
            child: done
                ? const Center(
                    child: AnivioIcon(
                      'check',
                      size: 12,
                      color: Color(0xFFFFFFFF),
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
          Text('+$reward', style: rewardText(13, FontWeight.w700, rewardPink)),
        ],
      ),
    );
  }
}

/// A companion's transparent image. Earned: full colour. Locked:
/// the same character as a dark silhouette — shape and name are
/// known, the full look opens only when it is earned.
class CompanionImage extends StatelessWidget {
  const CompanionImage({
    super.key,
    required this.item,
    required this.earned,
    this.height = 72,
  });
  final RewardItem item;
  final bool earned;
  final double height;

  @override
  Widget build(BuildContext context) {
    final asset = item.asset;
    if (asset == null) return SizedBox(height: height);
    final image = Image.asset(asset, height: height, fit: BoxFit.contain);
    if (earned) return image;
    return Opacity(
      opacity: 0.85,
      child: ColorFiltered(
        colorFilter: const ColorFilter.mode(Color(0xFF1C1C22), BlendMode.srcIn),
        child: image,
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

/// Honest unavailable section for store/titles/leaderboard when the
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
      padding: const EdgeInsets.symmetric(vertical: 18),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: rewardLine),
          bottom: BorderSide(color: rewardLine),
        ),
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

/// Drawn sakura (five notched petals) — never the emoji.
class SakuraIcon extends StatelessWidget {
  const SakuraIcon({
    super.key,
    this.size = 16,
    this.colour = const Color(0xFFFF8FAB),
  });
  final double size;
  final Color colour;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _SakuraIconPainter(colour));
}

class _SakuraIconPainter extends CustomPainter {
  _SakuraIconPainter(this.colour);
  final Color colour;
  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;
    final paint = Paint()..color = colour;
    for (var i = 0; i < 5; i++) {
      final a = -math.pi / 2 + i * 2 * math.pi / 5;
      final tip = c + Offset(math.cos(a), math.sin(a)) * r;
      final left =
          c + Offset(math.cos(a - 0.55), math.sin(a - 0.55)) * r * 0.62;
      final right =
          c + Offset(math.cos(a + 0.55), math.sin(a + 0.55)) * r * 0.62;
      final notch = c + Offset(math.cos(a), math.sin(a)) * r * 0.78;
      canvas.drawPath(
        Path()
          ..moveTo(c.dx, c.dy)
          ..quadraticBezierTo(left.dx, left.dy, tip.dx, tip.dy)
          ..lineTo(notch.dx, notch.dy)
          ..lineTo(tip.dx, tip.dy)
          ..quadraticBezierTo(right.dx, right.dy, c.dx, c.dy),
        paint,
      );
    }
    canvas.drawCircle(c, r * 0.18, Paint()..color = const Color(0xFFFFD166));
  }

  @override
  bool shouldRepaint(_SakuraIconPainter old) => old.colour != colour;
}
