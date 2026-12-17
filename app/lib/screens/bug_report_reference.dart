// Bug report («الإبلاغ عن خطأ»), reached from المزيد only. Built from the approved design system exactly: the settings
// screens' head panel and menu surfaces (#141418 / #26262e, radius 22),
// Thmanyah, crimson accent, the Apple switch, and the capsule bar stays
// shell chrome over it (lens on المزيد).
//
// Delivery is honest: only a server-confirmed insert says «وصل بلاغك».
// Offline, signed out, or migration 0008 not applied yet queues the
// report on the device and says it has not been sent.
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField;

import '../data/app_state.dart' show supabase;
import '../data/bug_report.dart';
import '../design/anivio_design_system.dart' show AnivioAppleSwitch;
import '../design/anivio_icons.dart';
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _fieldFill => anivioTone(0xFF0C0C0F);
Color get _rowInk => anivioTone(0xFFE8E5EA);

class ReferenceBugReportScreen extends StatefulWidget {
  const ReferenceBugReportScreen({
    super.key,
    this.onBack,
    this.screenContext,
    this.service,
  });

  final VoidCallback? onBack;

  /// Where the report was opened from, for the consented tech context.
  final String? screenContext;

  /// Delivery; null uses the real Supabase sink. Tests inject a fake.
  final BugReportService? service;

  @override
  State<ReferenceBugReportScreen> createState() =>
      _ReferenceBugReportScreenState();
}

class _ReferenceBugReportScreenState extends State<ReferenceBugReportScreen> {
  late final BugReportService _service =
      widget.service ?? BugReportService(SupabaseBugReportSink(supabase));
  final _title = TextEditingController();
  final _description = TextEditingController();
  BugCategory _category = BugCategory.playback;
  bool _consent = false;
  bool _sending = false;
  String? _error;
  BugReportOutcome? _outcome;

  @override
  void initState() {
    super.initState();
    // Retry anything queued earlier (offline / table not applied then).
    _service.flushQueue();
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_sending) return;
    final draft = BugReportDraft(
      title: _title.text,
      description: _description.text,
      category: _category,
      includeTechContext: _consent,
      screenContext: widget.screenContext,
    );
    final problem = draft.validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _error = null;
      _sending = true;
    });
    final outcome = await _service.submit(draft);
    if (!mounted) return;
    setState(() {
      _sending = false;
      _outcome = outcome;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 122),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _head(),
              if (_outcome != null) _outcomePanel() else ..._form(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _head() {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Row(
        children: [
          AnivioPressable(
            onTap: widget.onBack,
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AnivioColour.panel2,
                shape: BoxShape.circle,
                border: Border.all(color: AnivioColour.line),
              ),
              child: AnivioIcon(
                'chevron-right',
                size: 21,
                color: AnivioColour.ink,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'الإبلاغ عن خطأ',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                Text(
                  'قولنا شن صار، وبلاغك يساعدنا نصلّحوه',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    height: 16 / 13,
                    color: AnivioColour.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _form() {
    return [
      _label('الخطأ في شنو؟'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final c in BugCategory.values) _chip(c)],
      ),
      const SizedBox(height: 18),
      _label('عنوان الخطأ'),
      _field(
        controller: _title,
        hint: 'مثال: الحلقة توقّف في النص',
        maxLines: 1,
      ),
      const SizedBox(height: 14),
      _label('شن صار بالتفصيل؟'),
      _field(
        controller: _description,
        hint: 'اشرح الخطوات اللي درتها وشن طلعلك، واسم العمل والحلقة لو الخطأ في عمل معيّن',
        maxLines: 5,
      ),
      const SizedBox(height: 16),
      _consentRow(),
      if (_error != null) ...[
        const SizedBox(height: 14),
        Row(
          children: [
            AnivioIcon('circle-alert', size: 17, color: AnivioColour.accent2),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                _error!,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  height: 1.4,
                  color: AnivioColour.accent2,
                ),
              ),
            ),
          ],
        ),
      ],
      const SizedBox(height: 20),
      AnivioPressable(
        onTap: _sending ? null : _submit,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _sending
                ? AnivioColour.accent.withValues(alpha: 0.55)
                : AnivioColour.accent,
            borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_sending) ...[
                const SakuraLoading.inline(size: 24),
                const SizedBox(width: 8),
              ],
              Text(
                _sending ? 'جارٍ الإرسال…' : 'ابعت البلاغ',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  Widget _label(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: _rowInk,
        ),
      ),
    );
  }

  Widget _chip(BugCategory c) {
    final selected = c == _category;
    return AnivioPressable(
      onTap: () => setState(() => _category = c),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AnivioColour.accent : _surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AnivioColour.accent : _surfaceBorder,
          ),
        ),
        child: Text(
          c.label,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: selected ? const Color(0xFFFFFFFF) : _rowInk,
          ),
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String hint,
    required int maxLines,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        color: _fieldFill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _surfaceBorder),
      ),
      child: TextField(
        controller: controller,
        maxLines: maxLines,
        textDirection: TextDirection.rtl,
        cursorColor: AnivioColour.accent,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 14.5,
          height: 1.45,
          color: AnivioColour.ink,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14.5,
            height: 1.45,
            color: AnivioColour.faint,
          ),
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 15),
          border: InputBorder.none,
        ),
      ),
    );
  }

  /// Explicit consent: exactly what is attached, and nothing else.
  Widget _consentRow() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'أرفق معلومات تقنية بسيطة',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: _rowInk,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'إصدار التطبيق والشاشة اللي كنت فيها ونظام التشغيل بس، '
                  'عشان نعاودوا نفس الخطأ. بدون أي معرّفات للجهاز أو الحساب. '
                  'لو طفيتها، بلاغك يمشي بكلامك بس.',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    height: 1.5,
                    color: AnivioColour.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          AnivioAppleSwitch(
            value: _consent,
            onChanged: (v) => setState(() => _consent = v),
          ),
        ],
      ),
    );
  }

  Widget _outcomePanel() {
    final (icon, title, body) = switch (_outcome!) {
      BugReportOutcome.sent => (
        'circle-check',
        'وصل بلاغك، شكراً ليك',
        'بنراجعوه، ولو طلع خطأ حقيقي بيتصلّح في تحديث جاي.',
      ),
      BugReportOutcome.queued => (
        'triangle-alert',
        'بلاغك مازال ما وصلش',
        'حفظناه على جهازك، وبيتبعث بروحه أول ما ترجع تفتح صفحة الإبلاغ '
            'والاتصال يسمح. ما ضاع شي.',
      ),
      BugReportOutcome.queuedNeedsSignIn => (
        'triangle-alert',
        'بلاغك محفوظ على جهازك',
        'البلاغات تمشي من حسابك، سجّل دخولك وارجع افتح صفحة الإبلاغ '
            'وبيتبعث بروحه.',
      ),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 26, 18, 22),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Column(
        children: [
          AnivioIcon(
            icon,
            size: 44,
            color: _outcome == BugReportOutcome.sent
                ? AnivioColour.ok
                : AnivioColour.accent2,
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 19,
              fontWeight: FontWeight.w900,
              color: AnivioColour.ink,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            body,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14,
              height: 1.55,
              color: AnivioColour.muted,
            ),
          ),
          const SizedBox(height: 18),
          AnivioPressable(
            onTap: widget.onBack,
            behavior: HitTestBehavior.opaque,
            child: Container(
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AnivioColour.accent,
                borderRadius: BorderRadius.circular(AnivioShape.r_btn),
              ),
              child: Text(
                'تمام',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w900,
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
