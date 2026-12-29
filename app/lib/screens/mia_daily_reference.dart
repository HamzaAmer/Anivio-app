/// باب ميا اليومي — door, week and streak screens plus the Home
/// strip. Approved preview `anivio-mia-daily-preview`, literal
/// copy. Real Mia only ([MiaCharacter] behind the leaves), options
/// are hairline rows (no cards), chrome stays visible on these
/// routes (lens = Home) so bottom clearance is 168 like the store.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/app_state.dart' show authGateway, catalog, userTick;
import '../data/assistant_name.dart';
import '../data/auth_gateway.dart';
import '../data/mia_daily.dart';
import '../data/mia_preferences.dart' show MiaSettings;
import '../data/models.dart' show Media;
import '../data/my_list.dart' show myList;
import '../design/anivio_design_system.dart'
    show AnivioPrimaryButton, AnivioSecondaryButton;
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/anivio_tokens.dart';
import '../design/mia_character.dart';
import '../glass/native_glass.dart' show GlassCircleButton;
import 'nav_args.dart';
import 'rewards_widgets.dart'
    show
        SakuraIcon,
        rewardInk,
        rewardLine,
        rewardMuted,
        rewardPanel,
        rewardPink,
        rewardText;

const Color _crimson = Color(0xFFE11D48);
const Color _crimsonSoft = Color(0xFFFB4D6D);

Widget _head({
  required String title,
  required VoidCallback? onBack,
  Widget? trailing,
}) {
  return Padding(
    padding: const EdgeInsets.only(top: 8, bottom: 16),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.center,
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
          child: Text(
            title,
            style: rewardText(23, FontWeight.w900, rewardInk, h: 1.2),
          ),
        ),
        ?trailing,
      ],
    ),
  );
}

Widget _chip(
  String label, {
  bool hot = false,
  String? icon,
  Color iconColor = const Color(0xFFF97316),
}) => Container(
  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
  decoration: BoxDecoration(
    color: hot ? _crimson.withValues(alpha: 0.16) : null,
    borderRadius: BorderRadius.circular(999),
    border: Border.all(
      color: hot ? _crimson.withValues(alpha: 0.55) : rewardLine,
    ),
  ),
  child: Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (icon != null) ...[
        // Same flame as the profile streak (no emoji); grey when
        // the streak is extinguished.
        AnivioIcon(icon, size: 14, color: iconColor),
        const SizedBox(width: 5),
      ],
      Text(
        label,
        style: rewardText(
          12.5,
          FontWeight.w700,
          hot ? _crimsonSoft : rewardMuted,
        ),
      ),
    ],
  ),
);

Widget _ghost(String label, VoidCallback? onTap) => AnivioPressable(
  onTap: onTap,
  behavior: HitTestBehavior.opaque,
  child: Padding(
    padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
    child: Text(
      label,
      textAlign: TextAlign.center,
      style: rewardText(14, FontWeight.w700, rewardMuted),
    ),
  ),
);

/// Small strip on Home under the greeting — the door's entry point.
class MiaDailyHomeStrip extends StatelessWidget {
  const MiaDailyHomeStrip({super.key, required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final spec = miaDoorSpecForDate(DateTime.now());
    return ValueListenableBuilder<String>(
      valueListenable: assistantName,
      builder: (context, name, _) => ValueListenableBuilder<String>(
        valueListenable: miaDailyLocalStatus,
        builder: (context, status, _) {
          final (sub, dot) = switch (status) {
            'completed' => ('انفتح باب اليوم  باب بكرة مع نص الليل', false),
            'skipped' => ('الباب يستنى فيك  سلسلتك محمية اليوم', false),
            _ => (
              '${spec.displayTitle} · +${spec.petals} بتلات',
              status == 'unopened',
            ),
          };
          return AnivioPressable(
            key: const ValueKey('miaDailyStrip'),
            onTap: onTap,
            behavior: HitTestBehavior.opaque,
            semanticLabel: 'باب $name اليومي',
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: rewardLine)),
              ),
              child: Row(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _crimson.withValues(alpha: 0.45),
                          ),
                        ),
                        child: const SakuraIcon(size: 19),
                      ),
                      if (dot)
                        PositionedDirectional(
                          top: -1,
                          end: -1,
                          child: Container(
                            width: 10,
                            height: 10,
                            decoration: const BoxDecoration(
                              color: _crimson,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'باب \u2068$name\u2069 اليومي',
                          style: rewardText(15, FontWeight.w900, rewardInk),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          sub,
                          style: rewardText(12.5, FontWeight.w500, rewardMuted),
                        ),
                      ],
                    ),
                  ),
                  AnivioIcon('chevron-left', size: 18, color: rewardMuted),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Petal burst on answer/completion. Reduced motion: static .
class _PetalBurst extends StatefulWidget {
  const _PetalBurst({required this.burstKey});
  final int burstKey;
  @override
  State<_PetalBurst> createState() => _PetalBurstState();
}

class _PetalBurstState extends State<_PetalBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didUpdateWidget(_PetalBurst old) {
    super.didUpdateWidget(old);
    if (old.burstKey != widget.burstKey && widget.burstKey > 0) {
      if (MediaQuery.disableAnimationsOf(context)) return;
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.burstKey == 0) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_c.value);
        return SizedBox(
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              for (var i = 0; i < 7; i++)
                Transform.translate(
                  offset: Offset(
                    math.cos(i * 0.9) * 90 * t,
                    -math.sin(i * 0.9).abs() * 26 * t + 14 * t,
                  ),
                  child: Opacity(
                    opacity: (1 - t).clamp(0.0, 1.0),
                    child: SakuraIcon(size: 13 + (i % 3) * 4),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

enum _DoorPhase { closed, skipped, open, done }

class ReferenceMiaDailyScreen extends StatefulWidget {
  const ReferenceMiaDailyScreen({
    super.key,
    this.onBack,
    this.onOpenWeek,
    this.onOpenStreak,
    this.onExplore,
    this.onOpenPlayer,
    this.onOpenReader,
    this.onOpenDetails,
    this.auth,
    this.nowOverride,
  });
  final VoidCallback? onBack;
  final VoidCallback? onOpenWeek;
  final VoidCallback? onOpenStreak;
  final VoidCallback? onExplore;
  final void Function(PlayerArgs)? onOpenPlayer;
  final void Function(ReaderArgs)? onOpenReader;
  final void Function(DetailsArgs)? onOpenDetails;
  final AuthGateway? auth;

  /// Test seam: fixes "today" so weekday content is deterministic.
  final DateTime? nowOverride;

  @override
  State<ReferenceMiaDailyScreen> createState() =>
      _ReferenceMiaDailyScreenState();
}

class _ReferenceMiaDailyScreenState extends State<ReferenceMiaDailyScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _door = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1150),
  );
  _DoorPhase _phase = _DoorPhase.closed;
  bool _contentVisible = false;
  bool _revealed = false;
  bool _busy = false;
  int? _selected;
  int? _earned;
  int _burst = 0;
  String? _errorLine;
  bool _useLibrary = true;
  Timer? _riseTimer;

  DateTime get _now => widget.nowOverride ?? DateTime.now();
  MiaDoorSpec get _spec => miaDoorSpecForDate(_now);
  AuthGateway get _auth => widget.auth ?? authGateway;

  MiaDoorContent get _content {
    final snapshot = catalog.value.snapshot;
    final works = <Media>[...?snapshot?.trending, ...?snapshot?.popular];
    return buildDoorContent(
      spec: _spec,
      date: _now,
      entries: myList.entries,
      lastUnitOf: miaDoorLastUnit,
      catalog: works,
      favoriteGenres: miaDoorFavoriteGenres(),
      useLibrary: _useLibrary,
    );
  }

  @override
  void initState() {
    super.initState();
    _syncFromStatus(miaDailyLocalStatus.value);
    miaDailyState.addListener(_onServerState);
    userTick.addListener(_onUserTick);
    unawaited(MiaDailyRepository.instance.load());
    unawaited(
      MiaSettings.load().then((s) {
        if (mounted && s.useLibrary != _useLibrary) {
          setState(() => _useLibrary = s.useLibrary);
        }
      }),
    );
  }

  @override
  void dispose() {
    _riseTimer?.cancel();
    _door.dispose();
    miaDailyState.removeListener(_onServerState);
    userTick.removeListener(_onUserTick);
    super.dispose();
  }

  void _onUserTick() {
    // Account switch: reload this account's door, never show the
    // previous account's status.
    setState(() {
      _phase = _DoorPhase.closed;
      _selected = null;
      _earned = null;
      _contentVisible = false;
      _revealed = false;
    });
    _door.value = 0;
    unawaited(MiaDailyRepository.instance.load(force: true));
  }

  void _onServerState() {
    final state = miaDailyState.value;
    if (state == null || !mounted) return;
    if (state.status == 'completed' && _phase != _DoorPhase.done) {
      setState(() {
        _phase = _DoorPhase.done;
        _contentVisible = true;
        _revealed = true;
      });
      _door.value = 1;
    } else if (state.status == 'skipped' && _phase == _DoorPhase.closed) {
      setState(() => _phase = _DoorPhase.skipped);
    }
  }

  void _syncFromStatus(String status) {
    if (status == 'completed') {
      _phase = _DoorPhase.done;
      _contentVisible = true;
      _revealed = true;
      _door.value = 1;
    } else if (status == 'skipped') {
      _phase = _DoorPhase.skipped;
    }
  }

  bool get _reduced => MediaQuery.disableAnimationsOf(context);

  void _openDoor() {
    setState(() {
      _phase = _DoorPhase.open;
      _errorLine = null;
    });
    if (_reduced) {
      _door.value = 1;
      setState(() => _contentVisible = true);
      return;
    }
    unawaited(_door.forward(from: 0));
    _riseTimer?.cancel();
    _riseTimer = Timer(const Duration(milliseconds: 750), () {
      if (mounted) setState(() => _contentVisible = true);
    });
  }

  Future<void> _skip() async {
    setState(() => _phase = _DoorPhase.skipped);
    await MiaDailyRepository.instance.skip();
  }

  Future<void> _complete({String choice = ''}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errorLine = null;
    });
    final earned = await MiaDailyRepository.instance.complete(
      choice: choice,
      work: _content.workRef,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (earned == null) {
        _errorLine = 'ما قدرناش نحسبوا بتلات اليوم من الخادم توا — اختيارك محفوظ عندك، وحاول مرة ثانية.';
      } else {
        _earned = earned;
        _phase = _DoorPhase.done;
        _burst++;
      }
    });
  }

  void _choose(int index) {
    if (_selected != null || _phase == _DoorPhase.done || _busy) return;
    setState(() {
      _selected = index;
      _burst++;
    });
    unawaited(_complete(choice: _content.options[index]));
  }

  String get _line {
    final name = _auth.cachedDisplayName;
    return switch (_phase) {
      _DoorPhase.closed =>
        '${miaDoorGreeting(_now)}${name == null || name.isEmpty ? '' : ' $name'} \nجهزت لك سؤال اليوم من عمل تتابعه. جاهز تفتح الباب؟',
      _DoorPhase.skipped =>
        'تمام، الباب يستنى \nسلسلتك محمية اليوم، وباب بكرة يفتح في وقته',
      _DoorPhase.open ||
      _DoorPhase.done => 'انفتح الباب \nسؤال اليوم جاهز — جاوب وخد بتلاتك',
    };
  }

  @override
  Widget build(BuildContext context) {
    final spec = _spec;
    final content = _content;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 168),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<String>(
                valueListenable: assistantName,
                builder: (context, name, _) => _head(
                  title: 'باب \u2068$name\u2069 اليومي',
                  onBack: widget.onBack,
                  trailing: ValueListenableBuilder<MiaDailyServerState?>(
                    valueListenable: miaDailyState,
                    builder: (context, state, _) => state == null
                        ? const SizedBox.shrink()
                        : _chip(
                            '${state.streakDays} أيام',
                            hot: true,
                            icon: 'flame',
                            // Door streak is derived server-side
                            // ending today/yesterday, so >0 is lit
                            // and 0 is extinguished (grey). (The
                            // login streak's streakLit lives on
                            // RewardsState — a different streak.)
                            iconColor: state.streakDays > 0
                                ? const Color(0xFFF97316)
                                : AnivioColour.faint,
                          ),
                  ),
                ),
              ),
              _doorArt(spec),
              const SizedBox(height: 18),
              Text(
                _line,
                textAlign: TextAlign.center,
                style: rewardText(16, FontWeight.w700, rewardInk, h: 1.55),
              ),
              const SizedBox(height: 18),
              if (_phase == _DoorPhase.closed) ...[
                AnivioPrimaryButton(label: 'افتح باب اليوم', onTap: _openDoor),
                _ghost(
                  'مش اليوم — تخطّي بلا ما تنكسر السلسلة',
                  () => unawaited(_skip()),
                ),
              ] else if (_phase == _DoorPhase.skipped) ...[
                AnivioPrimaryButton(
                  label: 'غيّرت رأيي — افتح الباب',
                  onTap: _openDoor,
                ),
              ],
              if (_contentVisible &&
                  (_phase == _DoorPhase.open || _phase == _DoorPhase.done))
                _contentArea(spec, content),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _ghost('أسبوع الباب', widget.onOpenWeek),
                  const SizedBox(width: 18),
                  _ghost('سلسلة الباب', widget.onOpenStreak),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _doorArt(MiaDoorSpec spec) {
    return Column(
      children: [
        _chip(' ${spec.weekdayName} — باب جديد يستنى فيك', hot: true),
        const SizedBox(height: 14),
        Center(
          child: SizedBox(
            width: 240,
            height: 300,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Mia herself behind the leaves — the real character,
                // never an image or circle substitute.
                Positioned(
                  bottom: 18,
                  child: MiaCharacter(
                    size: 150,
                    state: _phase == _DoorPhase.done
                        ? MiaCharacterState.success
                        : MiaCharacterState.idle,
                  ),
                ),
                AnimatedBuilder(
                  animation: _door,
                  builder: (context, _) {
                    final t = Curves.easeInOutCubic.transform(_door.value);
                    final angle = t * 102 * math.pi / 180;
                    return Row(
                      children: [
                        Expanded(child: _leaf(angle: angle, isRight: true)),
                        Expanded(child: _leaf(angle: -angle, isRight: false)),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _leaf({required double angle, required bool isRight}) {
    // In RTL the first leaf is the right one; its hinge is the
    // right edge, the other leaf hinges on the left edge.
    final matrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0012)
      ..rotateY(angle);
    return Transform(
      transform: matrix,
      alignment: isRight ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        height: 300,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              const Color(0xFF2A0E18),
              const Color(0xFF170812),
              rewardPanel,
            ],
          ),
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(isRight ? 120 : 0),
            topLeft: Radius.circular(isRight ? 0 : 120),
          ),
          border: Border.all(color: _crimson.withValues(alpha: 0.5)),
          boxShadow: [
            BoxShadow(color: _crimson.withValues(alpha: 0.25), blurRadius: 18),
          ],
        ),
        child: Stack(
          children: [
            // Glowing seam at the meeting edge.
            PositionedDirectional(
              start: isRight ? null : 0,
              end: isRight ? 0 : null,
              top: 30,
              bottom: 10,
              child: Container(
                width: 2,
                decoration: BoxDecoration(
                  color: _crimsonSoft.withValues(alpha: 0.85),
                  boxShadow: [
                    BoxShadow(
                      color: _crimson.withValues(alpha: 0.8),
                      blurRadius: 10,
                    ),
                  ],
                ),
              ),
            ),
            // Knob near the seam.
            PositionedDirectional(
              start: isRight ? null : 12,
              end: isRight ? 12 : null,
              top: 150,
              child: Container(
                width: 14,
                height: 14,
                decoration: BoxDecoration(
                  color: const Color(0xFFF5C451),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFF5C451).withValues(alpha: 0.7),
                      blurRadius: 8,
                    ),
                  ],
                ),
              ),
            ),
            const Positioned(
              top: 46,
              left: 0,
              right: 0,
              child: SakuraIcon(size: 20),
            ),
          ],
        ),
      ),
    );
  }

  Widget _contentArea(MiaDoorSpec spec, MiaDoorContent content) {
    final done = _phase == _DoorPhase.done;
    return AnimatedOpacity(
      opacity: _contentVisible ? 1 : 0,
      duration: _reduced ? Duration.zero : const Duration(milliseconds: 450),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _chip(spec.displayTitle, hot: true),
              _chip('+${spec.petals} بتلات'),
              _chip(spec.durationLabel),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            spec.displayDescription,
            textAlign: TextAlign.center,
            style: rewardText(13.5, FontWeight.w500, rewardMuted, h: 1.55),
          ),
          const SizedBox(height: 16),
          _PetalBurst(burstKey: _burst),
          if (content.isEmpty) ...[
            Center(child: MiaCharacter(size: 84)),
            const SizedBox(height: 10),
            Text(
              content.emptyReason!,
              textAlign: TextAlign.center,
              style: rewardText(15, FontWeight.w700, rewardInk, h: 1.55),
            ),
            const SizedBox(height: 16),
            AnivioPrimaryButton(
              label: 'استكشف الأعمال',
              onTap: widget.onExplore,
            ),
          ] else if (spec.kind == MiaDoorKind.pick && !_revealed && !done) ...[
            ValueListenableBuilder<String>(
              valueListenable: assistantName,
              builder: (context, name, _) => Text(
                '\u2068$name\u2069 اختارت لك عمل على ذوقك ',
                textAlign: TextAlign.center,
                style: rewardText(15, FontWeight.w700, rewardInk),
              ),
            ),
            const SizedBox(height: 16),
            AnivioPrimaryButton(
              label: spec.displayCta,
              onTap: _busy
                  ? null
                  : () {
                      setState(() => _revealed = true);
                      unawaited(_complete());
                    },
            ),
          ] else ...[
            if (content.question != null)
              Text(
                content.question!,
                textAlign: TextAlign.center,
                style: rewardText(17, FontWeight.w900, rewardInk, h: 1.5),
              ),
            if (content.bodyLine != null)
              Text(
                content.bodyLine!,
                textAlign: TextAlign.center,
                style: rewardText(
                  spec.kind == MiaDoorKind.pick ? 19 : 16,
                  FontWeight.w900,
                  rewardInk,
                  h: 1.5,
                ),
              ),
            if (content.whyLine != null) ...[
              const SizedBox(height: 8),
              Text(
                content.whyLine!,
                textAlign: TextAlign.center,
                style: rewardText(13.5, FontWeight.w500, rewardMuted, h: 1.55),
              ),
            ],
            if (content.hasOptions) ...[
              const SizedBox(height: 8),
              for (var i = 0; i < content.options.length; i++)
                _optionRow(content, i),
              if (_selected != null &&
                  _selected! < content.reactions.length) ...[
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    MiaCharacter(size: 40, semanticLabel: null),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        content.reactions[_selected!],
                        style: rewardText(
                          14,
                          FontWeight.w700,
                          _crimsonSoft,
                          h: 1.45,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ] else if (!done) ...[
              // Direct go option (Hamza): a challenge/watch/chapter
              // door takes him straight to the episode/chapter —
              // he never searches for it himself. Complete stays
              // below for claiming after he does it.
              if (_proceedLabel(spec, content) != null) ...[
                const SizedBox(height: 16),
                AnivioPrimaryButton(
                  key: const ValueKey('miaDoorGo'),
                  label: _proceedLabel(spec, content)!,
                  onTap: () => _proceed(spec, content),
                ),
                const SizedBox(height: 10),
                AnivioSecondaryButton(
                  label: _busy ? 'لحظة…' : spec.displayCta,
                  onTap: _busy ? null : () => unawaited(_complete()),
                ),
              ] else ...[
                const SizedBox(height: 16),
                AnivioPrimaryButton(
                  label: _busy ? 'لحظة…' : spec.displayCta,
                  onTap: _busy ? null : () => unawaited(_complete()),
                ),
              ],
            ],
          ],
          if (_errorLine != null) ...[
            const SizedBox(height: 14),
            Text(
              _errorLine!,
              textAlign: TextAlign.center,
              style: rewardText(13.5, FontWeight.w700, _crimsonSoft, h: 1.5),
            ),
            _ghost(
              'حاول مرة ثانية',
              _busy
                  ? null
                  : () => unawaited(
                      _complete(
                        choice: _selected == null
                            ? ''
                            : content.options[_selected!],
                      ),
                    ),
            ),
          ],
          if (done) _rewardStrip(spec, content),
        ],
      ),
    );
  }

  Widget _optionRow(MiaDoorContent content, int index) {
    final selected = _selected == index;
    final locked = _selected != null || _phase == _DoorPhase.done;
    final dimmed = locked && !selected;
    return Opacity(
      opacity: dimmed ? 0.42 : 1,
      child: AnivioPressable(
        onTap: locked ? null : () => _choose(index),
        behavior: HitTestBehavior.opaque,
        semanticLabel: content.options[index],
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 4),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: rewardLine)),
          ),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? _crimson : null,
                  border: Border.all(
                    color: selected ? _crimson : rewardMuted,
                    width: 1.6,
                  ),
                ),
                child: selected
                    ? AnivioIcon(
                        'check',
                        size: 14,
                        color: const Color(0xFFFFFFFF),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  content.options[index],
                  style: rewardText(
                    15.5,
                    selected ? FontWeight.w900 : FontWeight.w600,
                    selected ? _crimsonSoft : rewardInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rewardStrip(MiaDoorSpec spec, MiaDoorContent content) {
    final state = miaDailyState.value;
    final earned = _earned ?? state?.petalsToday;
    final line = earned == null
        ? 'كملت باب اليوم  باب بكرة يفتح مع نص الليل.'
        : '+$earned بتلات ساكورا — وسلسلة الباب ولّت ${state?.streakDays ?? 0} أيام. باب بكرة يفتح مع نص الليل.';
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: rewardLine),
                bottom: BorderSide(color: rewardLine),
              ),
            ),
            child: Text(
              line,
              textAlign: TextAlign.center,
              style: rewardText(14.5, FontWeight.w800, rewardInk, h: 1.55),
            ),
          ),
          if (_proceedLabel(spec, content) != null) ...[
            const SizedBox(height: 12),
            AnivioPrimaryButton(
              label: _proceedLabel(spec, content)!,
              onTap: () => _proceed(spec, content),
            ),
          ],
          _ghost('شوف سلسلتك', widget.onOpenStreak),
        ],
      ),
    );
  }

  String? _proceedLabel(MiaDoorSpec spec, MiaDoorContent content) {
    return switch (spec.kind) {
      MiaDoorKind.watchNight when content.work != null =>
        'ابدأ الحلقة ${content.nextUnit ?? 1}',
      MiaDoorKind.chapter when content.work != null =>
        'اقرأ الفصل ${content.nextUnit ?? 1}',
      MiaDoorKind.pick when content.media != null => 'جرّب أول حلقة',
      MiaDoorKind.challenge when content.work != null =>
        content.work!.manga
            ? 'اقرأ الفصل ${content.nextUnit ?? 1}'
            : 'ابدأ الحلقة ${content.nextUnit ?? 1}',
      MiaDoorKind.challenge when content.work == null => 'استكشف الأعمال',
      _ => null,
    };
  }

  void _proceed(MiaDoorSpec spec, MiaDoorContent content) {
    switch (spec.kind) {
      case MiaDoorKind.watchNight:
        final work = content.work!;
        widget.onOpenPlayer?.call(
          PlayerArgs(
            mediaId: work.id,
            title: work.title,
            episode: content.nextUnit ?? 1,
            cover: work.cover,
          ),
        );
      case MiaDoorKind.chapter:
        final work = content.work!;
        widget.onOpenReader?.call(
          ReaderArgs(
            mediaId: work.id,
            title: work.title,
            chapter: content.nextUnit ?? 1,
            cover: work.cover,
          ),
        );
      case MiaDoorKind.pick:
        final media = content.media!;
        widget.onOpenPlayer?.call(
          PlayerArgs(
            mediaId: media.id,
            title: media.name,
            episode: 1,
            cover: media.cover,
          ),
        );
      case MiaDoorKind.challenge:
        final work = content.work;
        if (work == null) {
          widget.onExplore?.call();
        } else if (work.manga) {
          widget.onOpenReader?.call(
            ReaderArgs(
              mediaId: work.id,
              title: work.title,
              chapter: content.nextUnit ?? 1,
              cover: work.cover,
            ),
          );
        } else {
          widget.onOpenPlayer?.call(
            PlayerArgs(
              mediaId: work.id,
              title: work.title,
              episode: content.nextUnit ?? 1,
              cover: work.cover,
            ),
          );
        }
      default:
        break;
    }
  }
}

/// أسبوع الباب — the seven doors, today marked, tap previews a day.
class ReferenceMiaWeekScreen extends StatefulWidget {
  const ReferenceMiaWeekScreen({
    super.key,
    this.onBack,
    this.onOpenDoor,
    this.nowOverride,
  });
  final VoidCallback? onBack;
  final VoidCallback? onOpenDoor;
  final DateTime? nowOverride;
  @override
  State<ReferenceMiaWeekScreen> createState() => _ReferenceMiaWeekScreenState();
}

class _ReferenceMiaWeekScreenState extends State<ReferenceMiaWeekScreen> {
  late int _selectedWeekday = (widget.nowOverride ?? DateTime.now()).weekday;

  @override
  Widget build(BuildContext context) {
    final today = (widget.nowOverride ?? DateTime.now()).weekday;
    final selected = miaDoorSpecForWeekday(_selectedWeekday);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 168),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _head(
                title: 'أسبوع الباب',
                onBack: widget.onBack,
                trailing: _chip('كل يوم شكل', hot: true),
              ),
              Text(
                'سبعة أبواب، سبعة مزاجات',
                style: rewardText(21, FontWeight.w900, rewardInk, h: 1.3),
              ),
              const SizedBox(height: 4),
              Text(
                'المس أي يوم وشوف شن وراه',
                style: rewardText(13.5, FontWeight.w500, rewardMuted),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  for (final spec in miaDoorWeekSpecs)
                    Expanded(child: _dayCell(spec, today)),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                '${selected.weekdayName} — ${selected.title}',
                style: rewardText(18, FontWeight.w900, rewardInk),
              ),
              const SizedBox(height: 8),
              Text(
                selected.displayDescription,
                style: rewardText(14, FontWeight.w500, rewardMuted, h: 1.6),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _chip('+${selected.petals} بتلات', hot: true),
                  _chip(selected.durationLabel),
                  _chip(selected.displayCta),
                ],
              ),
              if (_selectedWeekday == today) ...[
                const SizedBox(height: 20),
                AnivioPrimaryButton(
                  label: 'افتح باب اليوم',
                  onTap: widget.onOpenDoor,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _dayCell(MiaDoorSpec spec, int today) {
    final isToday = spec.weekday == today;
    final isSelected = spec.weekday == _selectedWeekday;
    return AnivioPressable(
      onTap: () => setState(() => _selectedWeekday = spec.weekday),
      behavior: HitTestBehavior.opaque,
      semanticLabel: '${spec.weekdayName} ${spec.displayTitle}',
      child: Column(
        children: [
          Container(
            width: 42,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(21),
                bottom: Radius.circular(8),
              ),
              border: Border.all(
                color: isToday
                    ? _crimson
                    : isSelected
                    ? _crimson.withValues(alpha: 0.55)
                    : rewardLine,
                width: isToday ? 2 : 1,
              ),
            ),
            child: const SakuraIcon(size: 17),
          ),
          const SizedBox(height: 6),
          Text(
            spec.weekdayName.replaceFirst('ال', ''),
            style: rewardText(
              11,
              isToday || isSelected ? FontWeight.w900 : FontWeight.w600,
              isToday || isSelected ? _crimsonSoft : rewardMuted,
            ),
          ),
          if (isToday)
            Text('اليوم', style: rewardText(10, FontWeight.w800, _crimsonSoft)),
        ],
      ),
    );
  }
}

/// سلسلة الباب — streak, protected rest, title progress, reminder
/// toggle and tomorrow's locked door with a live countdown.
class ReferenceMiaStreakScreen extends StatefulWidget {
  const ReferenceMiaStreakScreen({super.key, this.onBack, this.nowOverride});
  final VoidCallback? onBack;
  final DateTime? nowOverride;
  @override
  State<ReferenceMiaStreakScreen> createState() =>
      _ReferenceMiaStreakScreenState();
}

class _ReferenceMiaStreakScreenState extends State<ReferenceMiaStreakScreen> {
  Timer? _tick;
  bool _reminderOn = true;
  (int, int) _reminderTime = (9, 0);

  DateTime get _now => widget.nowOverride ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    unawaited(MiaDailyRepository.instance.load());
    unawaited(() async {
      final on = await MiaDailyRepository.instance.reminderOn();
      final time = await MiaDailyRepository.instance.reminderTime();
      if (mounted) {
        setState(() {
          _reminderOn = on;
          _reminderTime = time;
        });
      }
    }());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.nowOverride == null) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: ValueListenableBuilder<MiaDailyServerState?>(
          valueListenable: miaDailyState,
          builder: (context, state, _) {
            final streak = state?.streakDays;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 168),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _head(
                    title: 'سلسلة الباب',
                    onBack: widget.onBack,
                    trailing: state == null
                        ? null
                        : _chip(' ${state.balance} بتلة', hot: true),
                  ),
                  if (state == null) ...[
                    Center(child: MiaCharacter(size: 96)),
                    const SizedBox(height: 12),
                    Text(
                      'سلسلة بابك محفوظة في حسابك، بس ما قدرناش نوصلوا للخادم توا — ما فيش أرقام تنعرض من راسنا ',
                      textAlign: TextAlign.center,
                      style: rewardText(
                        14.5,
                        FontWeight.w700,
                        rewardInk,
                        h: 1.55,
                      ),
                    ),
                    _ghost(
                      'حاول مرة ثانية',
                      () => unawaited(
                        MiaDailyRepository.instance.load(force: true),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ] else ...[
                    Text(
                      '$streak أيام',
                      textAlign: TextAlign.center,
                      style: rewardText(40, FontWeight.w900, rewardInk),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      streak == 7
                          ? 'أسبوع كامل من الأبواب المفتوحة '
                          : streak == 0
                          ? 'افتح باب اليوم وتبدأ سلسلتك '
                          : 'من الأبواب المفتوحة ورا بعض ',
                      textAlign: TextAlign.center,
                      style: rewardText(14, FontWeight.w600, rewardMuted),
                    ),
                    const SizedBox(height: 22),
                    _weekDots(state),
                    const SizedBox(height: 22),
                  ],
                  _row(
                    'mia-shield',
                    'يوم راحة محمي',
                    'تخطّي يوم في الأسبوع بلا ما تنكسر السلسلة',
                    state == null
                        ? '—'
                        : state.restAvailable
                        ? 'جاهز'
                        : 'استُعمل',
                  ),
                  ValueListenableBuilder<String>(
                    valueListenable: assistantName,
                    builder: (context, name, _) => _row(
                      'medal',
                      'لقب «فاتح أبواب الفجر» عند 14',
                      'افتح باب \u2068$name\u2069 14 يوم ويقعد اللقب عندك',
                      state == null
                          ? '—'
                          : '${state.totalDoorDays.clamp(0, 14)}/14',
                    ),
                  ),
                  _row(
                    'sakura',
                    'بتلاتك تتصرف في المتجر',
                    'أغلب الأيام +5، السبت +10 والثلاثاء +8',
                    '+5/يوم',
                  ),
                  _reminderRow(),
                  const SizedBox(height: 20),
                  _tomorrowSection(),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _weekDots(MiaDailyServerState state) {
    final today = _now.weekday;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final spec in miaDoorWeekSpecs)
          Column(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: spec.weekday == today
                        ? _crimson
                        : state.week[spec.weekday] == 'skipped'
                        ? _crimsonSoft.withValues(alpha: 0.6)
                        : rewardLine,
                    width: spec.weekday == today ? 2 : 1.2,
                  ),
                ),
                child: switch (state.week[spec.weekday]) {
                  'completed' => SakuraIcon(size: 15),
                  'skipped' => AnivioIcon(
                    'mia-shield',
                    size: 15,
                    color: rewardMuted,
                  ),
                  _ => Text(
                    '·',
                    style: TextStyle(fontSize: 15, color: rewardMuted),
                  ),
                },
              ),
              const SizedBox(height: 5),
              Text(
                spec.weekdayName.replaceFirst('ال', ''),
                style: rewardText(10.5, FontWeight.w600, rewardMuted),
              ),
            ],
          ),
      ],
    );
  }

  Widget _row(String icon, String title, String sub, String trailing) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: rewardLine)),
      ),
      child: Row(
        children: [
          icon == 'sakura'
              ? const SakuraIcon(size: 20)
              : AnivioIcon(icon, size: 19, color: rewardPink),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: rewardText(15, FontWeight.w800, rewardInk)),
                const SizedBox(height: 2),
                Text(
                  sub,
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
          const SizedBox(width: 10),
          _chip(trailing, hot: true),
        ],
      ),
    );
  }

  Widget _reminderRow() {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: rewardLine)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const AnivioIcon('bell', size: 19, color: Color(0xFFFB7185)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ذكّرني لما يفتح الباب',
                      style: rewardText(15, FontWeight.w800, rewardInk),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'تذكير واحد في اليوم، في الوقت اللي تختاره',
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
              AnivioPressable(
                key: const ValueKey('miaDoorReminderToggle'),
                onTap: () {
                  final next = !_reminderOn;
                  setState(() => _reminderOn = next);
                  unawaited(MiaDailyRepository.instance.setReminder(on: next));
                },
                behavior: HitTestBehavior.opaque,
                semanticLabel: 'ذكّرني لما يفتح الباب',
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  width: 52,
                  height: 30,
                  padding: const EdgeInsets.all(3),
                  alignment: _reminderOn
                      ? AlignmentDirectional.centerEnd
                      : AlignmentDirectional.centerStart,
                  decoration: BoxDecoration(
                    color: _reminderOn ? _crimson : rewardLine,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: const BoxDecoration(
                      color: Color(0xFFFFFFFF),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_reminderOn) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (h, m) in const [(8, 0), (9, 0), (12, 0), (20, 0)])
                  AnivioPressable(
                    onTap: () {
                      setState(() => _reminderTime = (h, m));
                      unawaited(
                        MiaDailyRepository.instance.setReminder(
                          hour: h,
                          minute: m,
                        ),
                      );
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _chip(
                      '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}',
                      hot: _reminderTime == (h, m),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'لو إشعارات Anivio مطفية من إعدادات الجهاز، التذكير ما يوصلش.',
              style: rewardText(11.5, FontWeight.w500, rewardMuted),
            ),
          ],
        ],
      ),
    );
  }

  Widget _tomorrowSection() {
    final tomorrow = miaDoorSpecForDate(_now.add(const Duration(days: 1)));
    final left = formatCountdown(untilLocalMidnight(_now));
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 4),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: rewardLine),
          bottom: BorderSide(color: rewardLine),
        ),
      ),
      child: Column(
        children: [
          const AnivioIcon('lock', size: 22, color: Color(0xFFFB7185)),
          const SizedBox(height: 8),
          Text(
            'باب بكرة مقفل… لتوّا',
            style: rewardText(16, FontWeight.w900, rewardInk),
          ),
          const SizedBox(height: 4),
          ValueListenableBuilder<String>(
            valueListenable: assistantName,
            builder: (context, name, _) => Text(
              '\u2068$name\u2069 تجهز فيه من أعمالك. يفتح مع نص الليل. (${tomorrow.displayTitle})',
              textAlign: TextAlign.center,
              style: rewardText(13, FontWeight.w500, rewardMuted, h: 1.5),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            left,
            style: TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: _crimsonSoft,
            ),
          ),
        ],
      ),
    );
  }
}
