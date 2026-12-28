/// Owner-admin controls (migration 0022): a shield button that
/// only renders when the server confirms the signed-in account is
/// admin, and the moderation sheet behind it — delete the room /
/// comment, mute the author for a chosen duration, ban, or lift.
/// No cards: hairline rows on the sheet, same as the rest of the
/// app. Normal users never see any of this.
library;

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, MaterialType;

import '../data/repositories/admin_repository.dart';
import '../design/anivio_design_system.dart' show AnivioRadius;
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/anivio_icons.dart' show AnivioIcon;
import '../design/anivio_palette.dart' show anivioLightMode, anivioTone;
import '../design/anivio_sheet.dart'
    show AnivioSheetLayer, anivioCloseSheet, anivioSheetFill;
import '../design/anivio_tokens.dart';

Color get _hairline =>
    anivioLightMode ? const Color(0x1A171216) : const Color(0x17FFFFFF);

/// Shield button, visible only to the admin account. Refreshes the
/// server status on first mount so a fresh sign-in picks it up.
class AdminShieldButton extends StatefulWidget {
  const AdminShieldButton({
    super.key,
    required this.source,
    required this.onTap,
    this.size = 36,
    this.iconSize = 17,
  });
  final AdminSource source;
  final VoidCallback onTap;
  final double size;
  final double iconSize;

  @override
  State<AdminShieldButton> createState() => _AdminShieldButtonState();
}

class _AdminShieldButtonState extends State<AdminShieldButton> {
  @override
  void initState() {
    super.initState();
    widget.source.refreshStatus();
  }

  @override
  void didUpdateWidget(AdminShieldButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source) {
      widget.source.refreshStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.source.isAdmin,
      builder: (context, admin, _) {
        if (!admin) return const SizedBox.shrink();
        return AnivioPressable(
          semanticLabel: 'إدارة',
          expandHitTarget: true,
          onTap: widget.onTap,
          child: SizedBox(
            width: widget.size,
            height: widget.size,
            child: Center(
              child: AnivioIcon(
                'mia-shield',
                size: widget.iconSize,
                color: AnivioColour.accent2,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Opens the moderation sheet for one author (+ optionally the
/// room/comment it was opened from). [onDeleted] runs after a
/// successful delete so the screen can drop the row; [onMessage]
/// receives the Arabic result line for the screen's toast.
Future<void> showAdminSheet(
  BuildContext context, {
  required AdminSource source,
  required String targetUserId,
  required String targetName,
  String? deleteKind,
  String? deleteId,
  String deleteLabel = 'حذف',
  VoidCallback? onDeleted,
  required void Function(String message) onMessage,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'إغلاق',
    barrierColor: const Color(0x00000000),
    transitionDuration: Duration.zero,
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (sheetContext, _, _) => Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle.merge(
        style: const TextStyle(decoration: TextDecoration.none),
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: AnivioSheetLayer(
            onDismiss: () => Navigator.of(sheetContext).pop(),
            scrimColor: anivioTone(0x9E000000),
            child: _AdminSheetBody(
              source: source,
              targetUserId: targetUserId,
              targetName: targetName,
              deleteKind: deleteKind,
              deleteId: deleteId,
              deleteLabel: deleteLabel,
              onDeleted: onDeleted,
              onMessage: onMessage,
            ),
          ),
        ),
      ),
    ),
  );
}

class _AdminSheetBody extends StatefulWidget {
  const _AdminSheetBody({
    required this.source,
    required this.targetUserId,
    required this.targetName,
    required this.deleteKind,
    required this.deleteId,
    required this.deleteLabel,
    required this.onDeleted,
    required this.onMessage,
  });
  final AdminSource source;
  final String targetUserId;
  final String targetName;
  final String? deleteKind;
  final String? deleteId;
  final String deleteLabel;
  final VoidCallback? onDeleted;
  final void Function(String message) onMessage;

  @override
  State<_AdminSheetBody> createState() => _AdminSheetBodyState();
}

class _AdminSheetBodyState extends State<_AdminSheetBody> {
  ModerationState? _state;
  bool _busy = false;

  /// Pending destructive confirmation: (title, body, label, run).
  ({String title, String body, String label, Future<void> Function() run})?
  _confirm;

  bool get _self =>
      widget.targetUserId.isEmpty || widget.targetUserId == widget.source.me;

  @override
  void initState() {
    super.initState();
    if (!_self) _load();
  }

  Future<void> _load() async {
    try {
      final state = await widget.source.userModeration(widget.targetUserId);
      if (mounted) setState(() => _state = state);
    } catch (_) {
      if (mounted) setState(() => _state = const ModerationState());
    }
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      widget.onMessage(done);
      await anivioCloseSheet(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _confirm = null;
      });
      widget.onMessage('ما تمّش الإجراء، حاول مرة ثانية');
    }
  }

  Future<void> _moderate(String action, String done, {int? hours}) =>
      _run(() async {
        await widget.source.moderateUser(
          widget.targetUserId,
          action,
          hours: hours,
        );
      }, done);

  Widget _row(
    String label, {
    required VoidCallback onTap,
    bool danger = false,
  }) {
    return AnivioPressable(
      semanticLabel: label,
      onTap: _busy ? null : onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _hairline)),
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s15,
              fontWeight: FontWeight.w900,
              color: danger ? AnivioColour.accent2 : AnivioColour.ink,
            ),
          ),
        ),
      ),
    );
  }

  String get _stateLine {
    final state = _state;
    if (_self) return 'حسابك أنت — صلاحيات الإدارة عندك.';
    if (state == null) return 'جارٍ جلب حالة المستخدم…';
    if (state.banned) return 'المستخدم محظور من التعليقات توا.';
    if (state.muted) {
      final until = state.mutedUntil!.toLocal();
      return 'المستخدم مكتوم لين ${until.day}/${until.month} '
          '${until.hour.toString().padLeft(2, '0')}:'
          '${until.minute.toString().padLeft(2, '0')}.';
    }
    return 'المستخدم مش مكتوم ولا محظور.';
  }

  @override
  Widget build(BuildContext context) {
    final confirm = _confirm;
    final state = _state;
    return Container(
      margin: EdgeInsets.fromLTRB(
        14,
        0,
        14,
        14 + MediaQuery.paddingOf(context).bottom,
      ),
      constraints: const BoxConstraints(maxHeight: 640),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
      decoration: BoxDecoration(
        color: anivioSheetFill(anivioTone(0xF018181E)),
        borderRadius: BorderRadius.circular(AnivioRadius.sheet),
        border: Border.all(color: anivioTone(0x1AFFFFFF)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                AnivioIcon('mia-shield', size: 20, color: AnivioColour.accent2),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'إدارة — ${widget.targetName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s18,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _stateLine,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s13_5,
                height: 1.7,
                color: AnivioColour.muted,
              ),
            ),
            const SizedBox(height: 10),
            if (confirm != null) ...[
              Text(
                confirm.title,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s15,
                  fontWeight: FontWeight.w900,
                  color: AnivioColour.ink,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                confirm.body,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s13_5,
                  height: 1.7,
                  color: AnivioColour.muted,
                ),
              ),
              const SizedBox(height: 8),
              _row(
                confirm.label,
                danger: true,
                onTap: () => _run(confirm.run, 'تم الإجراء'),
              ),
              _row('رجوع', onTap: () => setState(() => _confirm = null)),
            ] else ...[
              if (widget.deleteKind != null && widget.deleteId != null)
                _row(
                  widget.deleteLabel,
                  danger: true,
                  onTap: () => setState(
                    () => _confirm = (
                      title: '${widget.deleteLabel}؟',
                      body: 'بينحذف نهائياً من عند الكل.',
                      label: widget.deleteLabel,
                      run: () async {
                        await widget.source.deleteContent(
                          widget.deleteKind!,
                          widget.deleteId!,
                        );
                        widget.onDeleted?.call();
                      },
                    ),
                  ),
                ),
              if (!_self) ...[
                _row(
                  'كتم ساعة',
                  onTap: () => _moderate(
                    'mute',
                    'انكتم ${widget.targetName} ساعة',
                    hours: 1,
                  ),
                ),
                _row(
                  'كتم يوم',
                  onTap: () => _moderate(
                    'mute',
                    'انكتم ${widget.targetName} يوم',
                    hours: 24,
                  ),
                ),
                _row(
                  'كتم أسبوع',
                  onTap: () => _moderate(
                    'mute',
                    'انكتم ${widget.targetName} أسبوع',
                    hours: 24 * 7,
                  ),
                ),
                _row(
                  'كتم شهر',
                  onTap: () => _moderate(
                    'mute',
                    'انكتم ${widget.targetName} شهر',
                    hours: 24 * 30,
                  ),
                ),
                if (state?.muted == true)
                  _row(
                    'رفع الكتم',
                    onTap: () => _moderate(
                      'unmute',
                      'انرفع الكتم عن ${widget.targetName}',
                    ),
                  ),
                if (state?.banned == true)
                  _row(
                    'رفع الحظر',
                    onTap: () => _moderate(
                      'unban',
                      'انرفع الحظر عن ${widget.targetName}',
                    ),
                  )
                else
                  _row(
                    'حظر من التعليقات نهائياً',
                    danger: true,
                    onTap: () => setState(
                      () => _confirm = (
                        title: 'حظر ${widget.targetName}؟',
                        body:
                            'ما عادش يقدر يعلّق ولا ينشر ولا يفتح غرف، '
                            'لين ترفع الحظر بنفسك.',
                        label: 'حظر نهائياً',
                        run: () => widget.source.moderateUser(
                          widget.targetUserId,
                          'ban',
                        ),
                      ),
                    ),
                  ),
              ],
              _row('إغلاق', onTap: () => anivioCloseSheet(context)),
            ],
          ],
        ),
      ),
    );
  }
}
