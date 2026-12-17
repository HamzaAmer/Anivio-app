// The storage screen, rebuilt from the design reference.
//
// Reference: docs/design/settings/storage.html ("Anivio — التخزين"). The page
// carries two screens: the storage summary with its usage card and its four
// rows, and the downloads manager those rows open at id=downloadsScreen, plus
// the confirm sheet and the toast both screens use.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own paths,
// kept file-local because this page's set is not the shared Lucide sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the second
// line #26262e, the row text #e8e5ea, the row rule rgba(255,255,255,.08), the
// bar's track #1c1c22 and its three fills, the legend ink #ddd9de, the switch's
// off fill rgba(120,120,128,.34), the thumb gradients, the watched chip, the
// sheet's rgba(24,24,30,.94) and the toast's #1d1d23 / #2e2e37.
//
// The three standing rules hold for the surfaces: flat fills, no dark outer
// shadow, no crimson glow of their own. The page's three radial gradients are
// the one exception, approved on the delete-account screen.
//
// The bottom bar is the brief's locked one. This preview draws a glass lens
// with a blur, which the brief's locked bar overrides, so nothing of it is
// taken.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/downloads/real_download_engine.dart';
import '../data/storage_source.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_design_system.dart';

// From the reference CSS.
Color get _line => AnivioColour.line; // #232329
Color get _line2 => anivioTone(0xFF26262E); // #26262e
Color get _rowInk => anivioTone(0xFFE8E5EA);
Color get _rowRule => anivioTone(0x14FFFFFF); // rgba(255,255,255,.08)
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _accentSoft => anivioTone(0x24E11D48); // rgba(225,29,72,.14)
Color get _accentLine => anivioTone(0x59E11D48); // rgba(225,29,72,.35)
Color get _barTrack => anivioTone(0xFF1C1C22);
Color get _barOther => anivioTone(0xFF4B4753);
Color get _legendInk => anivioTone(0xFFDDD9DE);
Color get _toggleOff => anivioTone(0x57787880); // rgba(120,120,128,.34)
Color get _sheetFill => anivioTone(0xF018181E); // rgba(24,24,30,.94)
Color get _sheetLine => anivioTone(0x1AFFFFFF); // rgba(255,255,255,.1)
Color get _grab => anivioTone(0xFF3C3C45);
Color get _toastFill => anivioTone(0xFF1D1D23);
Color get _toastLine => anivioTone(0xFF2E2E37);
Color get _scrim => anivioTone(0x99000000); // rgba(0,0,0,.6)
Color get _navFaint => anivioTone(0xFF8F8B96);
const Color _white = Color(0xFFFFFFFF);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => AnivioColour.faint;

/// The reference's icon markup, exactly as its own ICONS table writes it.
abstract final class _Ic {
  static const chevronRight = '<path d="m9 18 6-6-6-6"/>';
  static const chevronLeft = '<path d="m15 18-6-6 6-6"/>';
  static const hardDrive =
      '<path d="M22 12H2"/>'
      '<path d="M5.45 5.11 2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45'
      '-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"/>'
      '<path d="M6 16h.01M10 16h.01"/>';
  static const download =
      '<path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/>'
      '<path d="m7 10 5 5 5-5"/><path d="M12 15V3"/>';
  static const database =
      '<ellipse cx="12" cy="5" rx="9" ry="3"/>'
      '<path d="M3 5v14a9 3 0 0 0 18 0V5"/><path d="M3 12a9 3 0 0 0 18 0"/>';
  static const trash =
      '<path d="M3 6h18"/>'
      '<path d="M19 6v14a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V6"/>'
      '<path d="M8 6V4a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/>'
      '<path d="M10 11v6M14 11v6"/>';
  static const refreshCw =
      '<path d="M3 12a9 9 0 0 1 9-9 9.75 9.75 0 0 1 6.74 '
      '2.74L21 8"/><path d="M21 3v5h-5"/><path d="M21 12a9 9 0 0 1-9 9 9.75 '
      '9.75 0 0 1-6.74-2.74L3 16"/><path d="M8 16H3v5"/>';
  static const play = '<path d="m6 4 14 8-14 8z"/>';
  static const bookOpen =
      '<path d="M2 3h6a4 4 0 0 1 4 4v14a3 3 0 0 0-3-3H2z"/>'
      '<path d="M22 3h-6a4 4 0 0 0-4 4v14a3 3 0 0 1 3-3h7z"/>';
  static const check = '<path d="M20 6 9 17l-5-5"/>';
  static const alert =
      '<path d="m21.73 18-8-14a2 2 0 0 0-3.48 0l-8 14A2 2 0 0 '
      '0 4 21h16a2 2 0 0 0 1.73-3Z"/><path d="M12 9v4M12 17h.01"/>';
  // The bar's five glyphs, from this page's own markup.
  static const house =
      '<path d="m3 9 9-7 9 7v11a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>'
      '<path d="M9 22V12h6v10"/>';
  static const calendar =
      '<rect x="3" y="4" width="18" height="18" rx="2"/>'
      '<path d="M16 2v4M8 2v4M3 10h18"/>';
  static const users =
      '<path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/>'
      '<circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/>'
      '<path d="M16 3.13a4 4 0 0 1 0 7.75"/>';
  static const bookmark =
      '<path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"/>';
  static const ellipsis =
      '<circle cx="5" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="12" cy="12" r="1.6" fill="currentColor" stroke="none"/>'
      '<circle cx="19" cy="12" r="1.6" fill="currentColor" stroke="none"/>';
}

/// The reference's own seven items, in its own order, sizes in MB. Sample
/// content for the design captures only: the app has no download store, so the
/// screen starts empty and the manager shows its empty state.
final List<StorageDownload> storageSampleDownloads = [
  StorageDownload(
    id: 1,
    title: 'Solo Leveling',
    sub: 'الموسم 2 · الحلقة 12',
    size: 248,
    watched: true,
    chapter: false,
    hue: [anivioTone(0xFF7F1D3A), anivioTone(0xFF2A0A14)],
  ),
  StorageDownload(
    id: 2,
    title: 'Jujutsu Kaisen',
    sub: 'الموسم 2 · الحلقة 23',
    size: 226,
    watched: true,
    chapter: false,
    hue: [anivioTone(0xFF3B2D5C), anivioTone(0xFF14101F)],
  ),
  StorageDownload(
    id: 3,
    title: 'One Piece',
    sub: 'الحلقة 1122',
    size: 214,
    watched: false,
    chapter: false,
    hue: [anivioTone(0xFF7C4A12), anivioTone(0xFF241505)],
  ),
  StorageDownload(
    id: 4,
    title: 'Demon Slayer',
    sub: 'الموسم 4 · الحلقة 8',
    size: 198,
    watched: true,
    chapter: false,
    hue: [anivioTone(0xFF14532D), anivioTone(0xFF071A0E)],
  ),
  StorageDownload(
    id: 5,
    title: 'Chainsaw Man',
    sub: 'الحلقة 12',
    size: 176,
    watched: false,
    chapter: false,
    hue: [anivioTone(0xFF8A3324), anivioTone(0xFF260D08)],
  ),
  StorageDownload(
    id: 6,
    title: 'Solo Leveling',
    sub: 'مانهوا · الفصل 202',
    size: 96,
    watched: false,
    chapter: true,
    hue: [anivioTone(0xFF1E3A5F), anivioTone(0xFF0A1424)],
  ),
  StorageDownload(
    id: 7,
    title: 'One Piece',
    sub: 'مانغا · الفصل 1130',
    size: 71,
    watched: false,
    chapter: true,
    hue: [anivioTone(0xFF5B21B6), anivioTone(0xFF1C0B3D)],
  ),
];

/// The storage screen.
class ReferenceStorageScreen extends StatefulWidget {
  const ReferenceStorageScreen({super.key, this.onBack, this.source});

  /// Called by the storage screen's round back button; the shell pops.
  final VoidCallback? onBack;

  /// Where the numbers come from. The real source measures the app's own
  /// directories; a capture test passes its own so no disk is touched.
  final StorageSource? source;

  @override
  State<ReferenceStorageScreen> createState() => _ReferenceStorageScreenState();
}

class _ReferenceStorageScreenState extends State<ReferenceStorageScreen> {
  /// The completed downloads on the device, from the download store.
  /// The reference's seven items are sample content and never reach
  /// this list.
  List<StorageDownload> _downloads = const [];

  /// The app's own cache and data, in MB, measured from its directories.
  int _cacheMB = 0;
  int _dataMB = 0;

  bool get _autoDelete => downloadEngine.settings.autoDelete;
  bool _showDownloads = false;
  String? _sheet; // 'cache' | 'deleteAll'
  String? _toast;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// First read: the downloads the store reports, and the app's footprint.
  Future<void> _load() async {
    final downloads = await _source.downloads();
    final footprint = await _source.footprint();
    if (!mounted) return;
    setState(() {
      _downloads = downloads;
      _cacheMB = footprint.cacheMB;
      _dataMB = footprint.dataMB;
    });
  }

  StorageSource get _source => widget.source ?? const DeviceStorageSource();

  /// Measures the app's own footprint, and measures again after an action
  /// frees space.
  Future<void> _measure() async {
    final footprint = await _source.footprint();
    if (!mounted) return;
    setState(() {
      _cacheMB = footprint.cacheMB;
      _dataMB = footprint.dataMB;
    });
  }

  int get _dlTotal => _downloads.fold(0, (a, d) => a + d.size);

  /// The card's big number: Anivio's own footprint on this device.
  int get _usedMB => _dlTotal + _cacheMB + _dataMB;

  /// Everything the app stores that is neither a download nor its cache, so
  /// the three rows add up to the number above them.
  int get _otherMB => _dataMB;

  /// The reference's fmt: MB under a gigabyte, two decimals of GB above it.
  String _fmt(int mb) {
    if (mb < 1024) return '${mb.round()} MB';
    return '${_gb(mb)} GB';
  }

  /// The reference's fmtParts: the number and its unit, split.
  List<String> _fmtParts(int mb) {
    if (mb < 1024) return ['${mb.round()}', 'MB'];
    return [_gb(mb), 'GB'];
  }

  /// The reference prints a JS number, so the GB figure keeps two decimals at
  /// most and drops a trailing zero: 84, 1.7, 1.04.
  String _gb(int mb) {
    final v = (mb / 1024 * 100).round() / 100;
    return v
        .toStringAsFixed(2)
        .replaceAll(RegExp(r'0+$'), '')
        .replaceAll(RegExp(r'\.$'), '');
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _deleteItem(StorageDownload d) {
    setState(() => _downloads = _downloads.where((x) => x.id != d.id).toList());
    _source.deleteDownload(d.id);
    _showToast('حُذفت وحُرّرت ${_fmt(d.size)}');
  }

  Future<void> _clearCache() async {
    final freed = _cacheMB;
    setState(() => _cacheMB = 0);
    await _source.clearCache();
    _showToast('تم المسح وتحرير ${_fmt(freed)}');
    await _measure();
  }

  void _deleteAll() {
    final freed = _dlTotal;
    setState(() => _downloads = const []);
    _source.deleteAllDownloads();
    _showToast('حُذفت كل التنزيلات وحُرّرت ${_fmt(freed)}');
  }

  void _toggleAutoDelete() {
    downloadEngine.setAutoDelete(!_autoDelete);
    setState(() {});
    if (!_autoDelete) {
      _showToast('أُوقف الحذف التلقائي');
      return;
    }
    final watched = _downloads.where((d) => d.watched).toList();
    if (watched.isEmpty) {
      _showToast('سيُحذف كل ما تشاهده تلقائياً');
      return;
    }
    final freed = watched.fold(0, (a, d) => a + d.size);
    for (final d in watched) {
      _source.deleteDownload(d.id);
    }
    setState(() => _downloads = _downloads.where((d) => !d.watched).toList());
    _showToast('حُذفت ${watched.length} حلقات مشاهدة وحُرّرت ${_fmt(freed)}');
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    super.dispose();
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
                  // .screen: padding 10px 18px 122px.
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 172),
                  child: _showDownloads ? _downloadsBody() : _storageBody(),
                ),
              ),
            ),
            PositionedDirectional(
              start: 0,
              end: 0,
              bottom: 182 + MediaQuery.paddingOf(context).bottom,
              child: _toastPill(),
            ),
            if (_sheet != null)
              Positioned.fill(
                child: AnivioSheetChromeGate(child: _confirmSheet()),
              ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- builders --

  Widget _subHead(
    String title,
    String sub,
    VoidCallback onBack, {
    double bottom = 18,
  }) {
    return Container(
      margin: EdgeInsets.fromLTRB(0, 8, 0, bottom),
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
              child: _RefIcon(_Ic.chevronRight, size: 21, color: anivioWhiteInDark),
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
                    height: 1.2,
                    color: _ink,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    sub,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 16 / 13,
                      color: _muted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _storageBody() {
    final dl = _dlTotal;
    final parts = _fmtParts(_usedMB);
    final barParts = _barParts(dl);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _subHead(
          'التخزين',
          'مساحة Anivio على هذا الجهاز',
          widget.onBack ?? () {},
        ),
        // .card: the usage card.
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AnivioColour.panel,
            borderRadius: BorderRadius.circular(AnivioShape.r_card),
            border: Border.all(color: _line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _accentSoft,
                      borderRadius: BorderRadius.circular(AnivioRadius.button),
                      border: Border.all(color: _accentLine),
                    ),
                    child: _RefIcon(_Ic.hardDrive, size: 26, color: _accent2),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'المساحة المستخدمة',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            height: 17 / 14,
                            color: _muted,
                          ),
                        ),
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(
                                text: parts[0],
                                style: const TextStyle(
                                  fontFamily: AnivioType.latinFace,
                                  fontSize: 30,
                                  fontWeight: FontWeight.w800,
                                  height: 41.5 / 30,
                                ),
                              ),
                              TextSpan(
                                text: ' ${parts[1]}',
                                style: TextStyle(
                                  fontFamily: AnivioType.latinFace,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: _muted,
                                ),
                              ),
                            ],
                          ),
                          // Number and unit are one LTR run: the reference's
                          // bidi keeps "1.7 GB" in that order inside an RTL
                          // block, so the span pair must not mirror.
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w800,
                            height: 41.5 / 30,
                            color: _ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // .bar: the three shares, with their 2px gaps. A part with
              // nothing in it takes no width and no gap, so a fresh install
              // shows the bare track instead of stray 2px slivers.
              Container(
                height: 14,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: _barTrack,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < barParts.length; i++) ...[
                      if (i > 0) const SizedBox(width: 2),
                      barParts[i],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              // .legend
              Column(
                children: [
                  _legendRow(_accent, 'التنزيلات', _fmt(dl)),
                  const SizedBox(height: 10),
                  _legendRow(_accent2, 'الذاكرة المؤقتة', _fmt(_cacheMB)),
                  const SizedBox(height: 10),
                  _legendRow(_barOther, 'أخرى', _fmt(_otherMB)),
                ],
              ),
            ],
          ),
        ),
        // .menu: the four rows.
        Container(
          margin: const EdgeInsets.only(top: 16),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AnivioColour.panel,
            borderRadius: BorderRadius.circular(AnivioShape.r_card),
            border: Border.all(color: _line),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _menuRow(
                icon: _Ic.download,
                label: 'التنزيلات',
                sub: _downloads.isEmpty
                    ? 'لا توجد تنزيلات'
                    : '${_downloads.length} عنصر منزّل',
                val: _fmt(dl),
                chevron: true,
                onTap: () => setState(() => _showDownloads = true),
              ),
              _menuRow(
                icon: _Ic.database,
                label: 'مسح الذاكرة المؤقتة',
                sub: 'صور مؤقتة وبيانات تصفح',
                val: _fmt(_cacheMB),
                enabled: _cacheMB > 0,
                onTap: () => setState(() => _sheet = 'cache'),
              ),
              _menuRow(
                icon: _Ic.trash,
                label: 'حذف كل التنزيلات',
                sub: 'حلقات وفصول منزّلة على الجهاز',
                danger: true,
                enabled: _downloads.isNotEmpty,
                onTap: () => setState(() => _sheet = 'deleteAll'),
              ),
              _menuRow(
                icon: _Ic.refreshCw,
                label: 'الحذف التلقائي للحلقات المشاهدة',
                sub: 'تُحذف الحلقة المنزّلة بعد مشاهدتها',
                trailing: _toggle(_autoDelete, _toggleAutoDelete),
                last: true,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The bar's filled parts, in the reference's order, leaving out any part
  /// that has nothing in it.
  List<Widget> _barParts(int dl) {
    return [
      if (dl > 0)
        Expanded(
          flex: dl,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerRight,
                end: Alignment.centerLeft,
                colors: [anivioTone(0xFFBE123C), _accent],
              ),
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      if (_cacheMB > 0)
        Expanded(
          flex: _cacheMB,
          child: Container(
            decoration: BoxDecoration(
              color: _accent2,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
      if (_otherMB > 0)
        Expanded(
          flex: _otherMB,
          child: Container(
            decoration: BoxDecoration(
              color: _barOther,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ),
    ];
  }

  Widget _legendRow(Color dot, String label, String value) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            height: 17 / 14,
            color: _legendInk,
          ),
        ),
        const Spacer(),
        Text(
          value,
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontFamily: AnivioType.latinFace,
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            height: 17 / 13.5,
            color: _muted,
          ),
        ),
      ],
    );
  }

  /// .menu .mrow: the 20px icon, the two lines and whatever trails them.
  Widget _menuRow({
    required String icon,
    required String label,
    required String sub,
    String? val,
    Widget? trailing,
    bool chevron = false,
    bool danger = false,
    bool enabled = true,
    bool last = false,
    VoidCallback? onTap,
  }) {
    final content = Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: _rowRule)),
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
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    height: 18 / 15,
                    color: danger ? _accent2 : _rowInk,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  sub,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    height: 1.5,
                    color: _muted,
                  ),
                ),
              ],
            ),
          ),
          if (val != null) ...[
            const SizedBox(width: 13),
            Text(
              val,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                height: 16 / 13,
                color: _faint,
              ),
            ),
          ],
          if (chevron) ...[
            const SizedBox(width: 13),
            _RefIcon(_Ic.chevronLeft, size: 18, color: _faint),
          ],
          if (trailing != null) ...[const SizedBox(width: 13), trailing],
        ],
      ),
    );
    final tappable = GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: content,
    );
    return enabled ? tappable : Opacity(opacity: 0.38, child: tappable);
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

  Widget _downloadsBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // .dl-summary pulls itself up 6px against the head's margin, so the
        // head carries 12 here instead of 18.
        _subHead(
          'التنزيلات',
          'الحلقات والفصول المنزّلة على الجهاز',
          () => setState(() => _showDownloads = false),
          bottom: 12,
        ),
        if (_downloads.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 14),
            child: Text(
              '${_downloads.length} عنصر · ${_fmt(_dlTotal)} على الجهاز',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                height: 17 / 13.5,
                color: _muted,
              ),
            ),
          ),
        for (var i = 0; i < _downloads.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _downloadItem(_downloads[i]),
        ],
        if (_downloads.isEmpty) _emptyState(),
      ],
    );
  }

  Widget _downloadItem(StorageDownload d) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AnivioColour.panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          // .dl-thumb
          Container(
            width: 46,
            height: 58,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: d.hue,
              ),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: anivioTone(0x24FFFFFF)),
            ),
            child: _RefIcon(
              d.chapter ? _Ic.bookOpen : _Ic.play,
              size: 20,
              color: _white,
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                // .en: the content title stays English, in the Latin face, and
                // takes that face's own direction, so it starts at the left of
                // its column the way the reference's does.
                Text(
                  d.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.left,
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    height: 18 / 14.5,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      d.sub,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 15 / 12.5,
                        color: _muted,
                      ),
                    ),
                    Text(
                      _fmt(d.size),
                      textDirection: TextDirection.ltr,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 15 / 12.5,
                        color: _muted,
                      ),
                    ),
                    if (d.watched) _watchedChip(),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 13),
          // .dl-del
          GestureDetector(
            onTap: () => _deleteItem(d),
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AnivioColour.panel2,
                shape: BoxShape.circle,
                border: Border.all(color: _line2),
              ),
              child: _RefIcon(_Ic.trash, size: 18, color: _muted),
            ),
          ),
        ],
      ),
    );
  }

  Widget _watchedChip() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      decoration: BoxDecoration(
        color: _accentSoft,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: _accentLine),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _RefIcon(_Ic.check, size: 12, color: _accent2),
          const SizedBox(width: 4),
          Text(
            'مشاهدة',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 11,
              fontWeight: FontWeight.w800,
              height: 13 / 11,
              color: _accent2,
            ),
          ),
        ],
      ),
    );
  }

  /// .empty: what the manager shows with nothing downloaded.
  Widget _emptyState() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 56, 24, 56),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: AnivioColour.panel2,
              shape: BoxShape.circle,
              border: Border.all(color: _line2),
            ),
            child: _RefIcon(_Ic.download, size: 28, color: _faint),
          ),
          const SizedBox(height: 16),
          Text(
            'لا توجد تنزيلات',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 17,
              fontWeight: FontWeight.w900,
              height: 21 / 17,
              color: _ink,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'الحلقات والفصول التي تنزّلها ستظهر هنا وتشاهدها دون اتصال.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              height: 1.7,
              color: _muted,
            ),
          ),
        ],
      ),
    );
  }

  /// .sheet: the confirmation both destructive rows open.
  Widget _confirmSheet() {
    final isCache = _sheet == 'cache';
    return AnivioSheetLayer(
      onDismiss: () => setState(() => _sheet = null),
      scrimColor: _scrim,
      scrimBlur: true,
      child: Container(
        padding: EdgeInsets.fromLTRB(
          20,
          12,
          20,
          26 + MediaQuery.paddingOf(context).bottom,
        ),
        decoration: BoxDecoration(
          color: _sheetFill,
          border: Border(top: BorderSide(color: _sheetLine)),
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
                width: 44,
                height: 5,
                margin: const EdgeInsets.only(bottom: 18),
                decoration: BoxDecoration(
                  color: _grab,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            Center(
              child: Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _accentSoft,
                  shape: BoxShape.circle,
                  border: Border.all(color: _accentLine),
                ),
                child: _RefIcon(
                  isCache ? _Ic.database : _Ic.alert,
                  size: 26,
                  color: _accent2,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              isCache ? 'مسح الذاكرة المؤقتة؟' : 'حذف كل التنزيلات؟',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 18,
                fontWeight: FontWeight.w900,
                height: 22 / 18,
                color: _ink,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              isCache
                  ? 'ستُحذف الصور المؤقتة وبيانات التصفح (${_fmt(_cacheMB)}). لن '
                        'تتأثر تنزيلاتك ولا حسابك، وقد تُحمَّل الصور من جديد عند '
                        'الحاجة.'
                  : 'ستُحذف ${_downloads.length} عناصر منزّلة '
                        '(${_fmt(_dlTotal)}) نهائياً من هذا الجهاز، ولن تتمكن من '
                        'مشاهدتها دون اتصال. هذا الإجراء لا يمكن التراجع عنه.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                height: 1.75,
                color: _muted,
              ),
            ),
            const SizedBox(height: 20),
            _sheetButton(
              label: isCache ? 'مسح الذاكرة المؤقتة' : 'حذف كل التنزيلات',
              danger: true,
              onTap: () {
                final action = _sheet;
                setState(() => _sheet = null);
                if (action == 'cache') unawaited(_clearCache());
                if (action == 'deleteAll') _deleteAll();
              },
            ),
            const SizedBox(height: 10),
            _sheetButton(
              label: 'إلغاء',
              danger: false,
              onTap: () => setState(() => _sheet = null),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sheetButton({
    required String label,
    required bool danger,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        decoration: BoxDecoration(
          color: danger ? _accent : AnivioColour.panel2,
          borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          border: danger ? null : Border.all(color: _line2),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 15,
            fontWeight: FontWeight.w900,
            height: 18 / 15,
            color: danger ? _white : _ink,
          ),
        ),
      ),
    );
  }

  /// .toast: the pill above the bar that confirms the last change.
  Widget _toastPill() {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _toast == null ? 0 : 1,
        duration: const Duration(milliseconds: 300),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
              decoration: BoxDecoration(
                color: _toastFill,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: _toastLine),
              ),
              child: Text(
                _toast ?? '',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                  color: anivioWhiteInDark,
                ),
              ),
            ),
          ),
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
