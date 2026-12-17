// The downloads settings screen, rebuilt from the design reference.
//
// Reference: docs/design/settings/downloads-settings.html ("Anivio — إعدادات
// التنزيلات"). It holds two screens: the settings (the default quality, four
// switches and the row that opens the manager) and the downloads manager
// (id=dlManagerScreen) with its list and its empty state.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own paths,
// kept file-local because this page's set is not the shared Lucide sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the panel
// and row fill #141418, the line #26262e, the row rule rgba(255,255,255,.08),
// the row text #e8e5ea, the toggle's off fill rgba(120,120,128,.34), the
// segment's track rgba(0,0,0,.34) and its line rgba(255,255,255,.12), the
// download tile's line rgba(251,113,133,.35), and the tab bar's own values.
//
// The three standing rules hold for the surfaces: flat fills, no dark outer
// shadow, no crimson glow of their own. The page keeps the reference's three
// radial gradients, which he approved on the delete-account screen, so this
// screen sits in the same crimson haze.
//
// The bottom bar is the brief's locked one, not this preview's capsule, and it
// is drawn here exactly as the delete-account screen draws it: the shell hides
// its own bar over a pushed route, so the screen carries it.
//
// Real since Phase 4: settings and the manager read/write the shared
// RealDownloadEngine (persisted settings, completed downloads on disk).
// The auto-new-episodes and notify switches persist only — no
// background/push infrastructure exists yet to act on them.
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/downloads/download_engine.dart';
import '../data/downloads/real_download_engine.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';

// From the reference CSS.
Color get _panel => anivioTone(0xFF141418); // .app-head, .menu, .icon-btn
Color get _line => anivioTone(0xFF26262E); // #26262e
Color get _rowRule => anivioTone(0x14FFFFFF); // rgba(255,255,255,.08)
Color get _rowInk => anivioTone(0xFFE8E5EA);
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _accentSoft => anivioTone(0x24E11D48); // rgba(225,29,72,.14)
Color get _tileLine => anivioTone(0x59FB7185); // rgba(251,113,133,.35)
Color get _toggleOff => anivioTone(0x57787880); // rgba(120,120,128,.34)
Color get _segTrack => anivioTone(0x57000000); // rgba(0,0,0,.34)
Color get _segLine => anivioTone(0x1FFFFFFF); // rgba(255,255,255,.12)
const Color _white = Color(0xFFFFFFFF);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => AnivioColour.faint;

/// The screen the page is showing.
enum DownloadsSettingsScreen { settings, manager }

/// The reference's icon markup, exactly as its own ICONS table writes it.
abstract final class _Ic {
  static const back = '<path d="m9 18 6-6-6-6"/>';
  static const forward = '<path d="m15 18-6-6 6-6"/>';
  static const download =
      '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>'
      '<path d="m7 10 5 5 5-5"/><path d="M12 15V3"/>';
  static const clapperboard =
      '<path d="M20.2 6 3 11l-.9-2.4c-.3-1.1.3-2.2 1.3-2.5l13.5-4c1.1-.3 2.2.3 '
      '2.5 1.3Z"/><path d="m6.2 5.3 3.1 3.9"/><path d="m12.4 3.4 3.1 4"/>'
      '<path d="M3 11h18v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z"/>';
  static const wifi = '<path d="M12 20h.01"/><path d="M2 8.82a15 15 0 0 1 '
      '4.17-2.65"/><path d="M10.66 5c4.01-.36 8.14.9 11.34 3.76"/>'
      '<path d="M16.85 11.25a10 10 0 0 1 2.22 1.68"/>'
      '<path d="M5 13a10 10 0 0 1 5.24-2.76"/>'
      '<path d="M8.5 16.429a5 5 0 0 1 7 0"/>';
  static const bell =
      '<path d="M10.268 21a2 2 0 0 0 3.464 0"/><path d="M3.262 15.326A1 1 0 0 '
      '0 4 17h16a1 1 0 0 0 .74-1.673C19.41 13.956 18 12.499 18 8A6 6 0 0 0 6 '
      '8c0 4.499-1.411 5.956-2.738 7.326"/>';
  static const trash = '<path d="M3 6h18"/>'
      '<path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/>'
      '<path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>'
      '<path d="M10 11v6M14 11v6"/>';
  static const folderDown = '<path d="M12 10v6"/><path d="m15 13-3 3-3-3"/>'
      '<path d="M20 20a2 2 0 0 0 2-2V8l-7-7H6a2 2 0 0 0-2 2v3"/>'
      '<path d="M14 2v5a1 1 0 0 0 1 1h5"/><path d="M4 15v3a2 2 0 0 0 2 2h3"/>';
  // The bar's five glyphs, from this page's own reference markup.
  static const house = '<path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'
      '<path d="M9 22V12h6v10"/>';
  static const season = '<rect x="3" y="4" width="18" height="18" rx="2"/>'
      '<path d="M16 2v4M8 2v4M3 10h18"/>';
  static const community = '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/>'
      '<circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/>'
      '<path d="M16 3.13a4 4 0 0 1 0 7.75"/>';
  static const bookmark =
      '<path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/>';
  static const dots =
      '<circle cx="5" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="19" cy="12" r="1.6" fill="currentColor" stroke="none"/>';
}


/// The reference's three qualities and the note each one shows.
const Map<String, String> _qualityNotes = {
  '480p': 'حجم أصغر وتوفير للمساحة — حوالي 120MB للحلقة الواحدة تقريبًا.',
  '720p': 'توازن بين الجودة والحجم — حوالي 250MB للحلقة الواحدة تقريبًا.',
  '1080p': 'أعلى جودة متاحة — حوالي 500MB للحلقة الواحدة تقريبًا.',
};

/// One switch on the settings screen.
class _Switch {
  const _Switch(this.icon, this.label, this.sub, this.key);
  final String icon;
  final String label;
  final String sub;
  final String key;
}

const List<_Switch> _switches = [
  _Switch('wifi', 'التنزيل عبر Wi-Fi فقط', 'ما ينزّل شي على بيانات الهاتف', 'wifiOnly'),
  _Switch('download', 'تنزيل الحلقات الجديدة تلقائيًا',
      'لأعمال تتابعها، أول ما تنزل حلقة جديدة', 'autoNew'),
  _Switch('trash', 'حذف الحلقة بعد مشاهدتها',
      'تتحرر المساحة تلقائيًا بعد ما تكمّل الحلقة', 'deleteWatched'),
  _Switch('bell', 'إشعار عند اكتمال التنزيل',
      'ينبّهك أول ما تجهز الحلقة للمشاهدة بدون اتصال', 'notifyDone'),
];

class ReferenceDownloadsSettingsScreen extends StatefulWidget {
  const ReferenceDownloadsSettingsScreen({
    super.key,
    this.initialScreen = DownloadsSettingsScreen.settings,
    this.onBack,
    this.engine,
  });

  /// Test seam. Null uses the shared real engine.
  final DownloadEngine? engine;

  /// The screen it opens on. Captures set it; the flow sets it itself.
  final DownloadsSettingsScreen initialScreen;

  /// The way out of the settings screen.
  final VoidCallback? onBack;

  @override
  State<ReferenceDownloadsSettingsScreen> createState() =>
      _ReferenceDownloadsSettingsScreenState();
}

class _ReferenceDownloadsSettingsScreenState
    extends State<ReferenceDownloadsSettingsScreen> {
  late DownloadsSettingsScreen _screen = widget.initialScreen;

  late final DownloadEngine _engine = widget.engine ?? downloadEngine;

  String get _quality => _engine.settings.quality;

  bool _on(String key) => switch (key) {
    'wifiOnly' => _engine.settings.wifiOnly,
    'autoNew' => _engine.settings.autoNewEpisodes,
    'deleteWatched' => _engine.settings.autoDelete,
    'notifyDone' => _engine.settings.notifyOnComplete,
    _ => false,
  };

  void _flip(String key) {
    final next = !_on(key);
    switch (key) {
      case 'wifiOnly':
        _engine.setWifiOnly(next);
      case 'autoNew':
        _engine.setAutoNewEpisodes(next);
      case 'deleteWatched':
        _engine.setAutoDelete(next);
      case 'notifyDone':
        _engine.setNotifyOnComplete(next);
    }
  }

  List<DownloadItem> get _downloads => _engine.completed;

  int get _totalMB =>
      _downloads.fold(0.0, (a, d) => a + d.sizeMB).round();

  @override
  void initState() {
    super.initState();
    _engine.start();
    _engine.addListener(_rebuild);
  }

  @override
  void dispose() {
    _engine.removeListener(_rebuild);
    if (widget.engine != null) _engine.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  /// The reference's own size format: GB above a thousand, MB below.
  String _fmtSize(int mb) {
    if (mb <= 0) return '0 MB';
    if (mb >= 1000) return '${(mb / 100).round() / 10} GB';
    return '$mb MB';
  }

  String get _managerSub => _downloads.isEmpty
      ? 'ما فيش تنزيلات على جهازك توا'
      : '${_downloads.length} حلقات منزّلة على جهازك';

  String get _managerHeadSub => _downloads.isEmpty
      ? 'ما فيش تنزيلات على جهازك توا'
      : '${_downloads.length} حلقات · ${_fmtSize(_totalMB)} على جهازك';

  void _delete(int index) {
    _engine.deleteCompleted(_downloads[index].id);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            // The reference's three radial gradients, as on the delete-account
            // screen: he approved them in place of the flat background.
            const Positioned.fill(child: _PageGlow()),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: SingleChildScrollView(
                  // .screen: padding 10px 18px 112px.
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 172),
                  child: _screen == DownloadsSettingsScreen.settings
                      ? _settingsBody()
                      : _managerBody(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ screens --

  Widget _settingsBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(
          title: 'إعدادات التنزيلات',
          sub: 'الجودة والتنزيل التلقائي والمساحة',
          onBack: widget.onBack ?? () {},
        ),
        _menu(
          top: 0,
          children: [
            _row(
              icon: _Ic.clapperboard,
              label: 'جودة التنزيل الافتراضية',
              trailing: _val(_quality),
              // The reference marks this row aria-hidden and takes its pointer
              // events away: the segment under it is the control.
              onTap: null,
            ),
            _qualitySeg(),
            _segNote(),
          ],
        ),
        _menu(
          children: [
            for (final s in _switches)
              _row(
                icon: _iconPath(s.icon),
                label: s.label,
                sub: s.sub,
                trailing: _toggle(_on(s.key)),
                onTap: () => _flip(s.key),
              ),
          ],
        ),
        _menu(
          children: [
            _row(
              icon: _Ic.folderDown,
              label: 'مدير التنزيلات',
              sub: _managerSub,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _val(_fmtSize(_totalMB)),
                  const SizedBox(width: 8),
                  _RefIcon(_Ic.forward, size: 20, color: _faint),
                ],
              ),
              onTap: () => setState(() => _screen = DownloadsSettingsScreen.manager),
            ),
          ],
        ),
      ],
    );
  }

  Widget _managerBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(
          title: 'مدير التنزيلات',
          sub: _managerHeadSub,
          onBack: () => setState(() => _screen = DownloadsSettingsScreen.settings),
        ),
        _menu(
          top: 0,
          children: [
            if (_downloads.isEmpty)
              _empty()
            else
              for (var i = 0; i < _downloads.length; i++)
                _downloadRow(_downloads[i], i, last: i == _downloads.length - 1),
          ],
        ),
      ],
    );
  }

  // ----------------------------------------------------------------- builders --

  /// .app-head: a panel with the round back button, the name and its line.
  Widget _appHead({
    required String title,
    required String sub,
    required VoidCallback onBack,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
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
                color: _panel,
                shape: BoxShape.circle,
                border: Border.all(color: _line),
              ),
              child: _RefIcon(_Ic.back, size: 21, color: anivioWhiteInDark),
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
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: _ink,
                  ),
                ),
                // The reference stacks the name and its line with no gap.
                Text(
                  sub,
                  // The reference's computed box for this 13px line is 16px.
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

  /// .menu: the rounded panel the rows sit in.
  Widget _menu({double top = 16, required List<Widget> children}) {
    return Container(
      margin: EdgeInsets.only(top: top),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// .menu > button: a 20px icon, a bold line with its explanation, a trailing
  /// control, and the hairline under every row but the last.
  Widget _row({
    required String icon,
    required String label,
    String? sub,
    Widget? trailing,
    VoidCallback? onTap,
    bool rule = true,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          border: rule ? Border(bottom: BorderSide(color: _rowRule)) : null,
        ),
        child: Row(
          children: [
            _RefIcon(icon, size: 20, color: _accent2),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    // The reference's computed box for this 15px line is 18px.
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      height: 18 / 15,
                      color: _rowInk,
                    ),
                  ),
                  if (sub != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      sub,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        height: 1.6,
                        color: _muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  /// .menu .val: the quiet value at the end of a row, in Inter.
  Widget _val(String text) => Text(
        text,
        // .num keeps the value left to right, so "1.2 GB" never reorders.
        textDirection: TextDirection.ltr,
        style: TextStyle(
          fontFamily: AnivioType.latinFace,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          height: 16 / 13,
          color: _faint,
        ),
      );

  /// .toggle: 51x31 with a 27 knob that crosses to the other side when on.
  Widget _toggle(bool on) {
    return Container(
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
    );
  }

  /// .quality-seg: three equal choices in their own track.
  Widget _qualitySeg() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 13, 16, 4),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _segTrack,
        borderRadius: BorderRadius.circular(AnivioShape.r_btn),
        border: Border.all(color: _segLine),
      ),
      child: Row(
        children: [
          for (final q in _qualityNotes.keys)
            Expanded(
              child: GestureDetector(
                onTap: () => _engine.setQuality(q),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 44),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _quality == q ? _accent : null,
                    borderRadius: BorderRadius.circular(AnivioShape.r_thumb),
                  ),
                  child: Text(
                    q,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: _quality == q ? _white : _muted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// .seg-note: the line under the segment, which follows the chosen quality.
  Widget _segNote() {
    return Padding(
      // The segment's 4px bottom margin and this 9px top margin collapse to 9
      // in the reference, so the gap here is 9 in total, not 13.
      padding: const EdgeInsets.fromLTRB(16, 5, 16, 16),
      child: Text(
        '${_qualityNotes[_quality]} تنطبق على التنزيلات الجديدة بس.',
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13,
          height: 1.75,
          color: _muted,
        ),
      ),
    );
  }

  /// .dl-item: the tile, the title with its line of facts, and the delete dot.
  Widget _downloadRow(DownloadItem d, int index, {required bool last}) {
    return Container(
      constraints: const BoxConstraints(minHeight: 66),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _rowRule)),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _accentSoft,
              borderRadius: BorderRadius.circular(AnivioShape.r_thumb),
              border: Border.all(color: _tileLine),
            ),
            child: _RefIcon(_Ic.download, size: 20, color: _accent2),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // The reference keeps the English title LTR and right-aligned.
                Text(
                  d.title,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    height: 18 / 14.5,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text.rich(
                  TextSpan(children: [
                    TextSpan(text: d.kindLabel),
                    const TextSpan(text: ' · '),
                    if (d.quality != null)
                      TextSpan(
                        text: d.quality,
                        style: _numStyle,
                      ),
                    if (d.quality != null) const TextSpan(text: ' · '),
                    TextSpan(text: _fmtSize(d.sizeMB.round()), style: _numStyle),
                  ]),
                  textDirection: TextDirection.rtl,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: _muted,
                  ),
                ),
              ],
            ),
          ),
          // The reference labels this button with the download it removes.
          Semantics(
            button: true,
            label: 'حذف ${d.title} ${d.kindLabel}',
            child: GestureDetector(
              onTap: () => _delete(index),
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: _RefIcon(_Ic.trash, size: 19, color: _faint),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .dl-empty: what the manager says with nothing on the device.
  Widget _empty() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
      child: Column(
        children: [
          _RefIcon(_Ic.folderDown, size: 30, color: _faint),
          // The reference's icon sits inline in the block's own 25px line box,
          // which adds this much air under it before the text starts.
          const SizedBox(height: 18.5),
          Text(
            'ما فيش حلقات منزّلة.\nنزّل حلقة وتظهر هنا للمشاهدة بدون اتصال.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14,
              fontWeight: FontWeight.w700,
              height: 1.8,
              color: _muted,
            ),
          ),
        ],
      ),
    );
  }


  static String _iconPath(String name) => switch (name) {
        'wifi' => _Ic.wifi,
        'download' => _Ic.download,
        'trash' => _Ic.trash,
        'bell' => _Ic.bell,
        _ => _Ic.download,
      };
}

/// .num: Inter, left to right, inside the Arabic line.
TextStyle get _numStyle => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontWeight: FontWeight.w700,
  color: _muted,
);

/// One glyph from the reference's own markup.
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

/// The reference's page glow: three elliptical radial gradients over the base
/// colour, at the sizes and alphas its own `.phone` rule states.
class _PageGlow extends StatelessWidget {
  const _PageGlow();

  @override
  Widget build(BuildContext context) =>
      const CustomPaint(painter: _GlowPainter());
}

class _GlowPainter extends CustomPainter {
  const _GlowPainter();

  /// One CSS radial gradient: an ellipse of the given radii at the given
  /// fraction of the page, fading out at 64%. The shader is drawn in gradient
  /// space, so the centre is divided by the vertical scale before the matrix
  /// stretches the circle into the reference's ellipse.
  void _glow(Canvas canvas, Size s, double cx, double cy, double rx, double ry,
      Color colour) {
    final sy = ry / rx;
    final centre = Offset(cx * s.width, cy * s.height / sy);
    final shader = ui.Gradient.radial(
      centre,
      rx,
      [colour, colour.withValues(alpha: 0)],
      const [0.0, 0.64],
      TileMode.clamp,
      Matrix4.diagonal3Values(1, sy, 1).storage,
    );
    canvas.drawRect(Offset.zero & s, Paint()..shader = shader);
  }

  @override
  void paint(Canvas canvas, Size s) {
    // 430px 300px at 92% -4%, rgba(225,29,72,.26)
    _glow(canvas, s, 0.92, -0.04, 430, 300, _accent.withValues(alpha: .26));
    // 360px 330px at -14% 46%, rgba(225,29,72,.12)
    _glow(canvas, s, -0.14, 0.46, 360, 330, _accent.withValues(alpha: .12));
    // 440px 360px at 108% 98%, rgba(251,113,133,.15)
    _glow(canvas, s, 1.08, 0.98, 440, 360, _accent2.withValues(alpha: .15));
  }

  @override
  bool shouldRepaint(_GlowPainter old) => false;
}
