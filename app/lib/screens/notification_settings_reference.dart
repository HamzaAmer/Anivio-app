// The notification settings screen, rebuilt from the design reference.
//
// Reference: docs/design/settings/notification-settings.html ("Anivio —
// إعدادات الإشعارات"). One screen: the master switch, the six per-type
// switches, the do-not-disturb section with its two time rows, and the time
// picker sheet those rows open.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own paths,
// kept file-local because this page's set is not the shared Lucide sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the second
// line #26262e, the row rule #1e1e24, the row text #e8e5ea, the switch's off
// fill rgba(120,120,128,.34), the sheet's grab #33333c and its scrim
// rgba(0,0,0,.62).
//
// The three standing rules hold for the surfaces: flat fills, no dark outer
// shadow, no crimson glow of their own. The page's three radial gradients are
// the one exception, approved on the delete-account screen.
//
// The bottom bar is the brief's locked one, not this preview's capsule, and it
// is drawn here as this page's own markup draws its shape: 64x58 lens centred
// in its slot, 23px glyphs, 10.5/700 labels.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart'
    show Material, TimeOfDay, showTimePicker;

import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_design_system.dart';

// From the reference CSS.
Color get _line => AnivioColour.line; // #232329
Color get _line2 => anivioTone(0xFF26262E); // #26262e
Color get _rowRule => anivioTone(0xFF1E1E24); // the row's own hairline
Color get _rowInk => anivioTone(0xFFE8E5EA);
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _toggleOff => anivioTone(0x57787880); // rgba(120,120,128,.34)
Color get _grab => anivioTone(0xFF33333C);
Color get _scrim => anivioTone(0x9E000000); // rgba(0,0,0,.62)
Color get _navFaint => anivioTone(0xFF8F8B96);
const Color _white = Color(0xFFFFFFFF);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;

/// The reference's icon markup, exactly as its own ICONS table writes it.
abstract final class _Ic {
  static const back = '<path d="m9 18 6-6-6-6"/>';
  static const bell =
      '<path d="M10.268 21a2 2 0 0 0 3.464 0"/>'
      '<path d="M3.262 15.326A1 1 0 0 0 4 17h16a1 1 0 0 0 .74-1.673C19.41 '
      '13.956 18 12.499 18 8A6 6 0 0 0 6 8c0 4.499-1.411 5.956-2.738 7.326"/>';
  static const tv =
      '<rect width="20" height="15" x="2" y="7" rx="2" ry="2"/>'
      '<polyline points="17 2 12 7 7 2"/>';
  static const messagesSquare =
      '<path d="M14 9a2 2 0 0 1-2 2H6l-4 4V4a2 2 0 0 1 2-2h8a2 2 0 0 1 2 2z"/>'
      '<path d="M18 9h2a2 2 0 0 1 2 2v11l-4-4h-6a2 2 0 0 1-2-2v-1"/>';
  static const users =
      '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/>'
      '<circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/>'
      '<path d="M16 3.13a4 4 0 0 1 0 7.75"/>';
  static const download =
      '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>'
      '<polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/>';
  static const refreshCw =
      '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 2.74L21 8"/>'
      '<path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 9.75 0 0 1-6.74'
      '-2.74L3 16"/><path d="M8 16H3v5"/>';
  static const megaphone =
      '<path d="m3 11 18-5v12L3 14v-3z"/>'
      '<path d="M11.6 16.8a3 3 0 1 1-5.8-1.6"/>';
  static const moon = '<path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/>';
  static const clock =
      '<circle cx="12" cy="12" r="10"/>'
      '<polyline points="12 6 12 12 16 14"/>';
  // The bar's five glyphs, from this page's own markup.
  static const house =
      '<path d="M15 21v-8a1 1 0 0 0-1-1h-4a1 1 0 0 0-1 1v8"/>'
      '<path d="M3 10a2 2 0 0 1 .709-1.696l7-6a2 2 0 0 1 2.582 0l7 6A2 2 0 0 1 '
      '21 10v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>';
  static const calendarDays =
      '<path d="M8 2v4"/><path d="M16 2v4"/>'
      '<rect width="18" height="18" x="3" y="4" rx="2"/><path d="M3 10h18"/>'
      '<path d="M8 14h.01"/><path d="M12 14h.01"/><path d="M16 14h.01"/>'
      '<path d="M8 18h.01"/><path d="M12 18h.01"/>';
  static const libraryBig =
      '<rect width="18" height="18" x="3" y="3" rx="2"/>'
      '<path d="M7 3v18"/><path d="M3 7.5h4"/><path d="M3 12h4"/>'
      '<path d="M3 16.5h4"/>';
  static const ellipsis =
      '<circle cx="12" cy="12" r="1" fill="currentColor"/>'
      '<circle cx="19" cy="12" r="1" fill="currentColor"/>'
      '<circle cx="5" cy="12" r="1" fill="currentColor"/>';
}

/// One per-type switch, exactly as the reference's state table lists it.
class _Type {
  const _Type(this.icon, this.label, this.on);
  final String icon;
  final String label;
  final bool on;
}

/// The notification settings screen.
class ReferenceNotificationSettingsScreen extends StatefulWidget {
  const ReferenceNotificationSettingsScreen({super.key, this.onBack});

  /// Called by the round back button; the shell pops the route.
  final VoidCallback? onBack;

  @override
  State<ReferenceNotificationSettingsScreen> createState() =>
      _ReferenceNotificationSettingsScreenState();
}

class _ReferenceNotificationSettingsScreenState
    extends State<ReferenceNotificationSettingsScreen> {
  bool _master = true;
  bool _dnd = false;
  String _start = '23:00';
  String _end = '07:00';
  // ignore: prefer_final_fields — the sheet writes them once it is saved.
  String? _editing; // 'start', 'end' or null

  final List<_Type> _types = [
    _Type(_Ic.tv, 'حلقات جديدة لأعمال أتابعها', true),
    _Type(_Ic.messagesSquare, 'ردود وإعجاب في المجتمع', true),
    _Type(_Ic.users, 'دعوات المشاهدة مع الأصدقاء', true),
    _Type(_Ic.download, 'اكتمال التنزيل', true),
    _Type(_Ic.refreshCw, 'اكتمال المزامنة', true),
    _Type(_Ic.megaphone, 'أخبار وتحديثات التطبيق', false),
  ];

  /// The value the platform's own time input prints: 12-hour with PM/AM.
  String _twelveHour(String v) {
    final parts = v.split(':');
    final h = int.parse(parts[0]);
    final suffix = h < 12 ? 'AM' : 'PM';
    var h12 = h % 12;
    if (h12 == 0) h12 = 12;
    return '$h12:${parts[1]} $suffix';
  }

  /// The reference's fmtTime: 12-hour clock with an Arabic meridiem.
  String _fmt(String v) {
    final parts = v.split(':');
    final h = int.parse(parts[0]);
    final suffix = h < 12 ? 'ص' : 'م';
    var h12 = h % 12;
    if (h12 == 0) h12 = 12;
    return '$h12:${parts[1]} $suffix';
  }

  void _flip(int i) {
    final t = _types[i];
    setState(() => _types[i] = _Type(t.icon, t.label, !t.on));
  }

  void _openSheet(String which) {
    if (!_dnd) return;
    setState(() => _editing = which);
  }

  void _closeSheet() => setState(() => _editing = null);

  /// The reference's `<input type=time>` is the platform's own input; this is
  /// the platform picker standing in for it.
  Future<void> _pickTime(bool isStart) async {
    final current = isStart ? _start : _end;
    final parts = current.split(':');
    final picked = await showTimePicker(
      context: context,
      // The picker is a dialog route on the shell Navigator, under the
      // capsule; the gate hides the chrome while it is up, like a sheet.
      builder: (context, child) =>
          AnivioSheetChromeGate(child: child ?? const SizedBox.shrink()),
      initialTime: TimeOfDay(
        hour: int.parse(parts[0]),
        minute: int.parse(parts[1]),
      ),
    );
    if (picked == null || !mounted) return;
    final v =
        '${picked.hour.toString().padLeft(2, '0')}:'
        '${picked.minute.toString().padLeft(2, '0')}';
    setState(() => isStart ? _start = v : _end = v);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            // The reference's three radial gradients, as on the screens before
            // this one.
            const Positioned.fill(child: _PageGlow()),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: SingleChildScrollView(
                  // .screen: padding 6px 18px 124px.
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 172),
                  child: _body(),
                ),
              ),
            ),
            if (_editing != null)
              Positioned.fill(child: AnivioSheetChromeGate(child: _sheet())),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(
          title: 'إعدادات الإشعارات',
          sub: 'تحكّم في التنبيهات اللي توصلك',
          onBack: widget.onBack ?? () {},
        ),
        _menu([
          _row(
            icon: _Ic.bell,
            label: 'الإشعارات',
            trailing: _toggle(
              _master,
              () => setState(() => _master = !_master),
            ),
            onTap: () => setState(() => _master = !_master),
            last: true,
          ),
        ]),
        _dimmed(
          _menu([
            for (var i = 0; i < _types.length; i++)
              _row(
                icon: _types[i].icon,
                label: _types[i].label,
                trailing: _toggle(_types[i].on, () => _flip(i)),
                onTap: () => _flip(i),
                last: i == _types.length - 1,
              ),
          ]),
        ),
        _dimmed(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _secHead('عدم الإزعاج'),
              _menu(top: 0, [
                _row(
                  icon: _Ic.moon,
                  label: 'تفعيل عدم الإزعاج',
                  trailing: _toggle(_dnd, () => setState(() => _dnd = !_dnd)),
                  onTap: () => setState(() => _dnd = !_dnd),
                ),
                _row(
                  icon: _Ic.clock,
                  label: 'يبدأ',
                  trailing: _timeVal(_fmt(_start)),
                  off: !_dnd,
                  onTap: () => _openSheet('start'),
                ),
                _row(
                  icon: _Ic.clock,
                  label: 'ينتهي',
                  trailing: _timeVal(_fmt(_end)),
                  off: !_dnd,
                  onTap: () => _openSheet('end'),
                  last: true,
                ),
              ]),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- builders --

  /// .app-head: the round back button, the name and its line.
  Widget _appHead({
    required String title,
    required String sub,
    required VoidCallback onBack,
  }) {
    // .app-head's 12px bottom margin collapses with .menu's 12px top margin
    // in the reference, so only the menu's own margin draws that gap.
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 4, 0, 0),
      child: Row(
        children: [
          GestureDetector(
            onTap: onBack,
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AnivioColour.panel2,
                shape: BoxShape.circle,
                border: Border.all(color: _line2),
              ),
              child: _RefIcon(_Ic.back, size: 20, color: _ink),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: _ink,
                  ),
                ),
                Text(
                  sub,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    height: 16 / 13,
                    color: _muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// .menu: the panel the rows sit in.
  Widget _menu(List<Widget> children, {double top = 12}) {
    return Container(
      margin: EdgeInsets.only(top: top),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AnivioColour.panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// .dim: the panels the master switch turns down as a whole.
  Widget _dimmed(Widget child) {
    return Opacity(
      opacity: _master ? 1 : 0.42,
      child: IgnorePointer(ignoring: !_master, child: child),
    );
  }

  /// .sec-head: a section title above its panel.
  Widget _secHead(String title) {
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 16, 0, 10),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(
          title,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 19,
            fontWeight: FontWeight.w900,
            height: 23 / 19,
            color: _ink,
          ),
        ),
      ),
    );
  }

  /// .menu .row: a 21px icon, its bold line and whatever trails it.
  Widget _row({
    required String icon,
    required String label,
    Widget? trailing,
    bool last = false,
    bool off = false,
    VoidCallback? onTap,
  }) {
    final content = Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _rowRule)),
      ),
      child: Row(
        children: [
          _RefIcon(icon, size: 21, color: _accent2),
          const SizedBox(width: 13),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 15,
                fontWeight: FontWeight.w800,
                height: 18 / 15,
                color: _rowInk,
              ),
            ),
          ),
          const SizedBox(width: 13),
          ?trailing,
        ],
      ),
    );
    final tappable = GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: content,
    );
    return off ? Opacity(opacity: 0.42, child: tappable) : tappable;
  }

  /// .time-val: the quiet pill that carries the row's time.
  Widget _timeVal(String text) {
    final parts = text.split(' ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      decoration: BoxDecoration(
        color: AnivioColour.panel2,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _line2),
      ),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: parts.first,
              style: const TextStyle(
                fontFamily: AnivioType.latinFace,
                fontWeight: FontWeight.w700,
                height: 1.2,
              ),
            ),
            TextSpan(text: ' ${parts.last}'),
          ],
        ),
        textDirection: TextDirection.rtl,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13.5,
          fontWeight: FontWeight.w800,
          height: 1.2,
          color: _ink,
        ),
      ),
    );
  }

  /// .toggle: 51x31 with a 27 knob that crosses to the other side when on.
  Widget _toggle(bool on, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 51,
        height: 31,
        decoration: BoxDecoration(
          color: on ? _accent : _toggleOff,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Stack(
          children: [
            AnimatedPositionedDirectional(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
              start: on ? 22 : 2,
              top: 2,
              child: Container(
                width: 27,
                height: 27,
                decoration: BoxDecoration(
                  color: _white,
                  shape: BoxShape.circle,
                  border: Border.all(color: anivioKnobRim),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// .sheet: the time picker the two do-not-disturb rows open.
  Widget _sheet() {
    final isStart = _editing == 'start';
    final value = isStart ? _start : _end;
    return AnivioSheetLayer(
      onDismiss: _closeSheet,
      scrimColor: _scrim,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          20,
          10,
          20,
          20 + MediaQuery.paddingOf(context).bottom,
        ),
        decoration: BoxDecoration(
          color: AnivioColour.panel,
          border: Border(top: BorderSide(color: _line)),
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AnivioRadius.sheet),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 5,
                margin: const EdgeInsets.fromLTRB(0, 2, 0, 14),
                decoration: BoxDecoration(
                  color: _grab,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Text(
              isStart ? 'وقت بداية عدم الإزعاج' : 'وقت نهاية عدم الإزعاج',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 18,
                fontWeight: FontWeight.w900,
                height: 21 / 18,
                color: _ink,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              isStart
                  ? 'من هذا الوقت تتوقف التنبيهات حتى وقت النهاية.'
                  : 'من هذا الوقت ترجع التنبيهات تشتغل من جديد.',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                height: 1.7,
                color: _muted,
              ),
            ),
            const SizedBox(height: 16),
            // .sheet input[type=time]: the value in the number face. The
            // reference leans on the platform's own time input, so this
            // opens the platform picker.
            GestureDetector(
              onTap: () => _pickTime(isStart),
              behavior: HitTestBehavior.opaque,
              child: Container(
                height: 60,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: AnivioColour.panel2,
                  borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                  border: Border.all(color: _line2),
                ),
                // The input is direction:ltr in the reference, so its own
                // clock sits at the right edge.
                child: Row(
                  textDirection: TextDirection.ltr,
                  children: [
                    Expanded(
                      child: Center(
                        child: Text(
                          _twelveHour(value),
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontFamily: AnivioType.latinFace,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                          ),
                        ),
                      ),
                    ),
                    _RefIcon(_Ic.clock, size: 20, color: _ink),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: _closeSheet,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 50),
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 13,
                      ),
                      decoration: BoxDecoration(
                        color: _accent,
                        borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                      ),
                      child: Text(
                        'حفظ',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: _white,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: _closeSheet,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 50),
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 13,
                    ),
                    decoration: BoxDecoration(
                      color: AnivioColour.panel2,
                      borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                      border: Border.all(color: _line2),
                    ),
                    child: Text(
                      'إلغاء',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 15,
                        fontWeight: FontWeight.w900,
                        color: _ink,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One icon from the reference's own path table.
class _RefIcon extends StatelessWidget {
  const _RefIcon(this.inner, {required this.size, required this.color});

  final String inner;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" '
      'stroke="currentColor" stroke-width="2" stroke-linecap="round" '
      'stroke-linejoin="round">$inner</svg>',
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

/// One CSS radial gradient over the given area: an ellipse of the given radii
/// at the given fraction, fading out at [stop].
void _paintGlow(
  Canvas canvas,
  Size s,
  double cx,
  double cy,
  double rx,
  double ry,
  Color colour,
  double stop,
) {
  final sy = ry / rx;
  final centre = Offset(cx * s.width, cy * s.height / sy);
  final matrix = Matrix4.diagonal3Values(1, sy, 1).storage;
  final paint = Paint()
    ..shader = ui.Gradient.radial(
      centre,
      rx,
      [colour, colour.withValues(alpha: 0)],
      [0, stop],
      TileMode.clamp,
      matrix,
    );
  canvas.drawRect(Offset.zero & Size(s.width, s.height * sy), paint);
}

/// The reference's page glow: three elliptical radial gradients over the base
/// colour, at the sizes and alphas its own `.phone` rule states.
class _PageGlow extends StatelessWidget {
  const _PageGlow();

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(painter: _PageGlowPainter());
}

class _PageGlowPainter extends CustomPainter {
  const _PageGlowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    _paintGlow(
      canvas,
      size,
      0.92,
      -0.04,
      430,
      300,
      _accent.withValues(alpha: .26),
      .64,
    );
    canvas.restore();
    canvas.save();
    _paintGlow(
      canvas,
      size,
      -0.14,
      0.46,
      360,
      330,
      _accent.withValues(alpha: .12),
      .64,
    );
    canvas.restore();
    canvas.save();
    _paintGlow(
      canvas,
      size,
      1.08,
      0.98,
      440,
      360,
      _accent2.withValues(alpha: .15),
      .64,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PageGlowPainter old) => false;
}
