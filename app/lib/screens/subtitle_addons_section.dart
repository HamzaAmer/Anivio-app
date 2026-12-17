// Settings → Player → «إضافات الترجمة», from the approved preview
// (anivio-subtitle-addons-preview) exactly: lead card with the
// Arabic-only chip, recommended addons chosen first then reviewed in
// a sheet before install, add-by-link (Stremio protocol), installed
// list in priority order with toggle/move/delete+undo, the
// auto-translate toggle, and the security note. Wording rule: Arabic
// subtitles only, no internal details ever shown.
//
// The existing subtitle options (show/size) stay above this section
// in playback_quality_reference.dart, untouched.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart'
    show
        CircularProgressIndicator,
        InputBorder,
        InputDecoration,
        Material,
        MaterialType,
        TextField,
        TextInputType;

import '../data/app_state.dart' show subtitleAddonEngine;
import '../data/subtitle_addons/subtitle_addons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';

// Preview tokens (its :root), resolved mode-aware like the rest of
// the settings screens.
Color get _panel => anivioTone(0xFF101013);
Color get _panel3 => anivioTone(0xFF1E1E24);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => anivioTone(0xFF6F6B74);
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _accentSoft => _accent.withValues(alpha: .14);
Color get _line => anivioTone(0x12FFFFFF); // rgba(255,255,255,.07)
Color get _field => anivioTone(0xFF0A0A0C);
Color get _green => anivioTone(0xFF30D158);
Color get _red => anivioTone(0xFFFF6961);
Color get _switchOff => anivioTone(0xFF39393F);
Color get _dashed => anivioTone(0xFF2C2C33);
const Color _white = Color(0xFFFFFFFF);

/// The preview's own icon paths.
abstract final class _Ic {
  static const plug =
      '<path d="M9 3v3M15 3v3M6 6h12v4a6 6 0 0 1-12 0V6z"/><path d="M12 16v5"/>';
  static const check = '<path d="m4 12.5 5 5L20 6.5"/>';
  static const plus = '<path d="M12 5v14M5 12h14"/>';
  static const list =
      '<path d="M8 6h13M8 12h13M8 18h13M3.5 6h.01M3.5 12h.01M3.5 18h.01"/>';
  static const up = '<path d="m6 14 6-6 6 6"/>';
  static const down = '<path d="m6 10 6 6 6-6"/>';
  static const trash =
      '<path d="M4 7h16M9 7V5a1 1 0 0 1 1-1h4a1 1 0 0 1 1 1v2m3 0-1 13a1 1 0 0 1-1 1H8a1 1 0 0 1-1-1L6 7"/>';
  static const shield =
      '<path d="M12 3l7 3v5c0 4.6-3 8.4-7 10-4-1.6-7-5.4-7-10V6l7-3z"/>'
      '<path d="m9 12 2 2 4-4"/>';
}

class _RefIcon extends StatelessWidget {
  const _RefIcon(
    this.inner, {
    required this.size,
    required this.color,
    this.strokeWidth = 2,
  });

  final String inner;
  final double size;
  final Color color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" '
    'stroke="currentColor" stroke-width="$strokeWidth" stroke-linecap="round" '
    'stroke-linejoin="round">$inner</svg>',
    width: size,
    height: size,
    colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
  );
}

TextStyle _t(double size, FontWeight weight, Color color, {double? height}) =>
    TextStyle(
      fontFamily: AnivioType.arabicFace,
      fontSize: size,
      fontWeight: weight,
      height: height,
      color: color,
    );

class SubtitleAddonsSection extends StatefulWidget {
  const SubtitleAddonsSection({super.key, this.engine});

  /// Injectable for tests; production uses the shared engine.
  final SubtitleAddonEngine? engine;

  @override
  State<SubtitleAddonsSection> createState() => _SubtitleAddonsSectionState();
}

class _SubtitleAddonsSectionState extends State<SubtitleAddonsSection> {
  SubtitleAddonEngine get _engine => widget.engine ?? subtitleAddonEngine;

  List<InstalledSubtitleAddon> _addons = const [];
  bool _autoTranslate = true;
  bool _loaded = false;

  final TextEditingController _url = TextEditingController();
  bool _adding = false;
  bool _urlError = false;
  String _formMsg = '';
  bool _formBad = false;
  bool _formOk = false;

  /// Recommended addon whose manifest is being fetched for review.
  String? _reviewing;

  OverlayEntry? _toastEntry;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _url.dispose();
    _toastTimer?.cancel();
    _toastEntry?.remove();
    super.dispose();
  }

  Future<void> _load() async {
    final addons = await _engine.installed();
    final auto = await _engine.store.autoTranslateEnabled();
    if (!mounted) return;
    setState(() {
      _addons = addons;
      _autoTranslate = auto;
      _loaded = true;
    });
  }

  void _setAddons(List<InstalledSubtitleAddon> next) {
    if (mounted) setState(() => _addons = next);
  }

  /// The preview's bottom pill toast, with its undo action.
  void _toast(String message, {VoidCallback? undo}) {
    _toastTimer?.cancel();
    _toastEntry?.remove();
    final entry = OverlayEntry(
      builder: (context) => Positioned(
        left: 20,
        right: 20,
        bottom: 26 + MediaQuery.paddingOf(context).bottom,
        child: Directionality(
          textDirection: TextDirection.rtl,
          child: Material(
            type: MaterialType.transparency,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  color: anivioTone(0xFF232329),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: anivioTone(0xFF34343C)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        message,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _t(13.5, FontWeight.w700, _ink),
                      ),
                    ),
                    if (undo != null) ...[
                      const SizedBox(width: 14),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _toastTimer?.cancel();
                          _toastEntry?.remove();
                          _toastEntry = null;
                          undo();
                        },
                        child: Text(
                          'تراجع',
                          style: _t(13.5, FontWeight.w800, _accent2),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _toastEntry = entry;
    Overlay.of(context).insert(entry);
    _toastTimer = Timer(Duration(milliseconds: undo != null ? 4500 : 2600), () {
      entry.remove();
      if (_toastEntry == entry) _toastEntry = null;
    });
  }

  // ---------------------------------------------------------- actions

  Future<void> _chooseRecommended(RecommendedSubtitleAddon rec) async {
    if (_reviewing != null) return;
    setState(() => _reviewing = rec.name);
    final InstalledSubtitleAddon preview;
    try {
      preview = await _engine.previewInstall(rec.manifestUrl);
    } on AddonInstallException catch (e) {
      if (mounted) _toast(e.failure.messageAr);
      return;
    } catch (_) {
      if (mounted) {
        _toast(AddonInstallFailure.unreachable.messageAr);
      }
      return;
    } finally {
      if (mounted) setState(() => _reviewing = null);
    }
    if (!mounted) return;
    final install = await _showReviewSheet(rec, preview);
    if (install != true || !mounted) return;
    try {
      _setAddons(await _engine.installPreviewed(preview));
      _toast('انضافت «${preview.name}» في آخر الأولوية');
    } on StateError {
      _toast('وصلت لحد الإضافات المسموح. احذف وحدة قبل ما تضيف جديدة.');
    }
  }

  /// Choose-before-install sheet, exactly as the preview: name,
  /// description, the Arabic-only pick row, install / cancel.
  Future<bool?> _showReviewSheet(
    RecommendedSubtitleAddon rec,
    InstalledSubtitleAddon preview,
  ) {
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'إغلاق',
      barrierColor: const Color(0x9E000000),
      transitionDuration: const Duration(milliseconds: 250),
      transitionBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (sheetContext, _, _) => Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle.merge(
          style: const TextStyle(decoration: TextDecoration.none),
          child: AnivioSheetChromeGate(
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: Padding(
                // Dialog-route sheet, outside AnivioSheetLayer: lift
                // it above the keyboard the same way the layer does.
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
                ),
                child: Align(
                alignment: Alignment.bottomCenter,
                child: AnivioSheetDrag(
                  onDismiss: () => Navigator.of(sheetContext).pop(false),
                  child: AnivioSheetKeyboardReveal(
                    child: Container(
                    width: double.infinity,
                    constraints: BoxConstraints(
                      maxHeight: (MediaQuery.sizeOf(sheetContext).height -
                              MediaQuery.viewInsetsOf(sheetContext).bottom -
                              (MediaQuery.viewInsetsOf(sheetContext).bottom > 0
                                  ? MediaQuery.viewPaddingOf(sheetContext).top +
                                      12
                                  : 0))
                          .clamp(0.0, double.infinity),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      18,
                      12,
                      18,
                      20 + MediaQuery.paddingOf(sheetContext).bottom,
                    ),
                    decoration: BoxDecoration(
                      color: anivioTone(0xFF141418),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(28),
                      ),
                      border: Border(
                        top: BorderSide(color: anivioTone(0xFF2A2A31)),
                      ),
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 40,
                            height: 5,
                            margin: const EdgeInsets.only(bottom: 16),
                            decoration: BoxDecoration(
                              color: anivioTone(0xFF3A3A42),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                        Text(
                          preview.name,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                          style: _t(19, FontWeight.w800, _ink),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(0, 5, 0, 16),
                          child: Text(
                            '${rec.descriptionAr}. راجع الإعدادات قبل التثبيت:',
                            style: _t(13, FontWeight.w400, _muted, height: 1.7),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 15,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            color: _panel,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: _line),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'لغة الترجمة',
                                      style: _t(14.5, FontWeight.w700, _ink),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      'الإضافة تجيب ترجمة عربية بس',
                                      style: _t(
                                        12,
                                        FontWeight.w400,
                                        _muted,
                                        height: 1.55,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 12),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 13,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: _accent,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  'العربية فقط',
                                  style: _t(13, FontWeight.w800, _white),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 17),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => Navigator.of(sheetContext).pop(true),
                          child: Container(
                            height: 52,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _accent,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(
                              'تثبيت الإضافة',
                              style: _t(16, FontWeight.w800, _white),
                            ),
                          ),
                        ),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => Navigator.of(sheetContext).pop(false),
                          child: Container(
                            height: 46,
                            alignment: Alignment.center,
                            child: Text(
                              'إلغاء',
                              style: _t(15, FontWeight.w700, _muted),
                            ),
                          ),
                        ),
                      ],
                    ),
                      ),
                    ),
                  ),
                ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addByUrl() async {
    if (_adding) return;
    final raw = _url.text.trim();
    final String normalized;
    try {
      normalized = SubtitleAddonClient.normalizeManifestUrl(raw);
    } on AddonInstallException {
      setState(() {
        _urlError = true;
        _formBad = true;
        _formOk = false;
        _formMsg = 'الرابط مش صحيح. الصق رابط إضافة بصيغة Stremio، زي https://…/manifest.json';
      });
      return;
    }
    if (_addons.any((a) => a.manifestUrl == normalized)) {
      setState(() {
        _urlError = true;
        _formBad = true;
        _formOk = false;
        _formMsg = 'الإضافة هذي موجودة عندك من قبل.';
      });
      return;
    }
    setState(() {
      _adding = true;
      _urlError = false;
      _formBad = false;
      _formOk = false;
      _formMsg = 'نطلب ملف الإضافة ونتأكد إنها ترجّع ترجمات…';
    });
    try {
      final preview = await _engine.previewInstall(raw);
      if (_addons.any((a) => a.id == preview.id)) {
        if (!mounted) return;
        setState(() {
          _urlError = true;
          _formBad = true;
          _formMsg = 'الإضافة هذي موجودة عندك من قبل.';
        });
        return;
      }
      _setAddons(await _engine.installPreviewed(preview));
      if (!mounted) return;
      _url.clear();
      setState(() {
        _formOk = true;
        _formMsg =
            'انضافت «${preview.name}» في آخر الأولوية. ارفعها بالأسهم لو تبيها الأولى.';
      });
      _toast('انضافت إضافة الترجمة');
    } on AddonInstallException catch (e) {
      if (!mounted) return;
      setState(() {
        _urlError = true;
        _formBad = true;
        _formMsg = e.failure.messageAr;
      });
    } on StateError {
      if (!mounted) return;
      setState(() {
        _formBad = true;
        _formMsg = 'وصلت لحد الإضافات المسموح. احذف وحدة قبل ما تضيف جديدة.';
      });
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _toggleAddon(InstalledSubtitleAddon addon) async {
    final on = !addon.enabled;
    _setAddons(await _engine.setEnabled(addon.id, on));
    _toast(on ? 'اشتغلت «${addon.name}»' : 'طفيت «${addon.name}»');
  }

  Future<void> _moveAddon(
    InstalledSubtitleAddon addon,
    int index,
    int delta,
  ) async {
    _setAddons(await _engine.move(addon.id, delta));
    _toast('«${addon.name}» ولّت الأولوية ${index + delta + 1}');
  }

  Future<void> _deleteAddon(InstalledSubtitleAddon addon, int index) async {
    _setAddons(await _engine.uninstall(addon.id));
    _toast(
      'انحذفت «${addon.name}»',
      undo: () async => _setAddons(await _engine.restore(addon, index)),
    );
  }

  Future<void> _toggleAutoTranslate() async {
    final on = !_autoTranslate;
    setState(() => _autoTranslate = on);
    await _engine.store.setAutoTranslateEnabled(on);
    _toast(
      on ? 'الترجمة الآلية للعربية مفعّلة' : 'عربي جاهز بس، بلا ترجمة آلية',
    );
  }

  // ---------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _secHead(),
        _leadCard(),
        _subHead(),
        for (final rec in SubtitleAddonEngine.recommended) _recRow(rec),
        _addByUrlCard(),
        _prioNote(),
        if (_loaded && _addons.isEmpty)
          _emptyState()
        else
          for (var i = 0; i < _addons.length; i++) _addonRow(_addons[i], i),
        _autoTranslateCard(),
        _securityCard(),
      ],
    );
  }

  Widget _secHead() => Padding(
    padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
    child: Row(
      children: [
        _RefIcon(_Ic.plug, size: 19, color: _accent2),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            'إضافات الترجمة',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _t(17, FontWeight.w800, _ink),
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
          decoration: BoxDecoration(
            color: _accent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text('جديد', style: _t(11, FontWeight.w800, _white)),
        ),
      ],
    ),
  );

  Widget _card({required Widget child, EdgeInsets? padding}) => Container(
    padding: padding,
    decoration: BoxDecoration(
      color: _panel,
      borderRadius: BorderRadius.circular(AnivioShape.r_card),
      border: Border.all(color: _line),
    ),
    child: child,
  );

  Widget _leadCard() => _card(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            children: [
              const TextSpan(
                text: 'للأعمال اللي ما عندهاش ترجمة عربية جاهزة: الإضافة تجيب ',
              ),
              TextSpan(
                text: 'ترجمة عربية بس',
                style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
              ),
              const TextSpan(text: '.'),
            ],
          ),
          style: _t(13.5, FontWeight.w400, _muted, height: 1.75),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          decoration: BoxDecoration(
            color: _field,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: _line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _RefIcon(_Ic.check, size: 13, color: _green, strokeWidth: 3),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  'ترجمة عربية',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _t(12, FontWeight.w800, _green),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _subHead() => Padding(
    padding: const EdgeInsets.fromLTRB(4, 18, 4, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'إضافات موصى بها',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _t(15, FontWeight.w800, _ink),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            'اختر الإضافة قبل ما تثبّتها',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _t(12, FontWeight.w400, _faint),
          ),
        ),
      ],
    ),
  );

  Widget _recRow(RecommendedSubtitleAddon rec) {
    final installed = _addons.any(
      (a) => a.manifestUrl == rec.manifestUrl || a.name == rec.name,
    );
    final reviewing = _reviewing == rec.name;
    return Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _accentSoft,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Text(
              rec.name.characters.first,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: _accent2,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rec.name,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: _t(15, FontWeight.w700, _ink),
                ),
                const SizedBox(height: 1),
                Text(
                  rec.descriptionAr,
                  style: _t(12.5, FontWeight.w400, _muted, height: 1.55),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _accentSoft,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _RefIcon(
                        _Ic.check,
                        size: 12,
                        color: _accent2,
                        strokeWidth: 3,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          'ترجمة عربية فقط',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _t(11.5, FontWeight.w800, _accent2),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: installed || reviewing
                ? null
                : () => _chooseRecommended(rec),
            child: Container(
              height: 40,
              constraints: const BoxConstraints(minWidth: 76),
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: installed ? _panel3 : _accent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: reviewing
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _white,
                      ),
                    )
                  : Text(
                      installed ? 'مثبّتة' : 'اختيار',
                      style: _t(
                        13.5,
                        FontWeight.w800,
                        installed ? _green : _white,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _addByUrlCard() => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: _card(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(
                  text: 'عندك رابط إضافة من عندك؟ الصقه هنا — بصيغة ',
                ),
                TextSpan(
                  text: 'Stremio',
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    color: _ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const TextSpan(text: ' — وتتثبّت بنفس القاعدة: '),
                TextSpan(
                  text: 'عربي بس',
                  style: TextStyle(color: _ink, fontWeight: FontWeight.w700),
                ),
                const TextSpan(text: '.'),
              ],
            ),
            style: _t(13.5, FontWeight.w400, _muted, height: 1.75),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Container(
                  height: 50,
                  decoration: BoxDecoration(
                    color: _field,
                    borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                    border: Border.all(
                      color: _urlError ? anivioTone(0xFFFF453A) : _line,
                    ),
                  ),
                  child: TextField(
                    controller: _url,
                    keyboardType: TextInputType.url,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.left,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) {
                      if (_urlError || _formMsg.isNotEmpty) {
                        setState(() {
                          _urlError = false;
                          _formMsg = '';
                          _formBad = false;
                          _formOk = false;
                        });
                      }
                    },
                    onSubmitted: (_) => _addByUrl(),
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 14,
                      color: _ink,
                    ),
                    decoration: InputDecoration(
                      hintText: 'https://…/manifest.json',
                      hintStyle: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 14,
                        color: _faint,
                      ),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 15,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _adding ? null : _addByUrl,
                child: Opacity(
                  opacity: _adding ? .55 : 1,
                  child: Container(
                    height: 50,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    decoration: BoxDecoration(
                      color: _accent,
                      borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_adding)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: _white,
                            ),
                          )
                        else
                          const _RefIcon(
                            _Ic.plus,
                            size: 17,
                            color: _white,
                            strokeWidth: 2.6,
                          ),
                        const SizedBox(width: 6),
                        Text(
                          _adding ? 'نفحص…' : 'إضافة',
                          style: _t(15, FontWeight.w800, _white),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (_formMsg.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 9),
              child: Text(
                _formMsg,
                style: _t(
                  12.5,
                  FontWeight.w400,
                  _formBad ? _red : (_formOk ? _green : _muted),
                  height: 1.6,
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Widget _prioNote() => Padding(
    padding: const EdgeInsets.fromLTRB(2, 16, 2, 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: _RefIcon(_Ic.list, size: 15, color: _accent2),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'الترتيب هو الأولوية: أول إضافة تلقى ترجمة عربية للحلقة هي اللي تُستعمل. حرّك بالأسهم لتغيير الترتيب.',
            style: _t(12.5, FontWeight.w400, _muted, height: 1.65),
          ),
        ),
      ],
    ),
  );

  Widget _iconBtn(
    String icon, {
    required String label,
    required VoidCallback? onTap,
    Color? color,
    double height = 32,
  }) => Opacity(
    opacity: onTap == null ? .25 : 1,
    child: Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 36,
          height: height,
          child: Center(
            child: _RefIcon(
              icon,
              size: 17,
              color: color ?? _muted,
              strokeWidth: 2.4,
            ),
          ),
        ),
      ),
    ),
  );

  Widget _switch(bool on, VoidCallback onTap) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Container(
      width: 51,
      height: 31,
      decoration: BoxDecoration(
        color: on ? _accent : _switchOff,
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
              decoration: const BoxDecoration(
                color: _white,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _addonRow(InstalledSubtitleAddon addon, int index) {
    return Opacity(
      opacity: addon.enabled ? 1 : .45,
      child: Container(
        margin: const EdgeInsets.only(bottom: 9),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _panel,
          borderRadius: BorderRadius.circular(AnivioShape.r_row),
          border: Border.all(color: _line),
        ),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _accentSoft,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                '${index + 1}',
                textDirection: TextDirection.ltr,
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: _accent2,
                ),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    addon.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: _t(15, FontWeight.w700, _ink),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    addon.manifestUrl,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 11.5,
                      color: _faint,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: addon.enabled ? _green : _faint,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        addon.enabled ? 'متصلة' : 'مطفية',
                        style: _t(11.5, FontWeight.w400, _muted),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Column(
              children: [
                _iconBtn(
                  _Ic.up,
                  label: 'رفع الأولوية',
                  onTap: index == 0 ? null : () => _moveAddon(addon, index, -1),
                ),
                _iconBtn(
                  _Ic.down,
                  label: 'خفض الأولوية',
                  onTap: index == _addons.length - 1
                      ? null
                      : () => _moveAddon(addon, index, 1),
                ),
              ],
            ),
            _iconBtn(
              _Ic.trash,
              label: 'حذف الإضافة',
              color: _red,
              height: 44,
              onTap: () => _deleteAddon(addon, index),
            ),
            const SizedBox(width: 2),
            _switch(addon.enabled, () => _toggleAddon(addon)),
          ],
        ),
      ),
    );
  }

  Widget _emptyState() => Container(
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 26),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(AnivioShape.r_row),
      border: Border.all(color: _dashed, width: 1.5),
    ),
    child: Column(
      children: [
        _RefIcon(_Ic.plug, size: 34, color: _faint, strokeWidth: 1.6),
        const SizedBox(height: 8),
        Text('ما فيش إضافات', style: _t(15, FontWeight.w700, _ink)),
        const SizedBox(height: 4),
        Text(
          // Honest-failure rule: nothing plays without Arabic
          // subtitles, so this says unavailable, not "plays raw".
          'الأعمال اللي بلا ترجمة عربية جاهزة ما حتشتغلش لين تضيف إضافة.',
          textAlign: TextAlign.center,
          style: _t(12.5, FontWeight.w400, _muted, height: 1.7),
        ),
      ],
    ),
  );

  Widget _autoTranslateCard() => Padding(
    padding: const EdgeInsets.only(top: 5),
    child: _card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'الترجمة الآلية للعربية',
                    style: _t(15.5, FontWeight.w700, _ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'لو الإضافة ما لقاتش عربي جاهز، تترجم الترجمة المتوفرة للعربي قبل العرض. جودتها متوسطة.',
                    style: _t(12.5, FontWeight.w400, _muted, height: 1.55),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _switch(_autoTranslate, _toggleAutoTranslate),
          ],
        ),
      ),
    ),
  );

  Widget _securityCard() => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: _card(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _accentSoft,
              borderRadius: BorderRadius.circular(13),
            ),
            child: _RefIcon(_Ic.shield, size: 20, color: _accent2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الإضافة ترجّع ترجمات بس',
                  style: _t(14.5, FontWeight.w800, _ink),
                ),
                const SizedBox(height: 3),
                Text(
                  'الإضافة ما تنفّذش أي كود داخل Anivio — ترجّع ملفات ترجمة فقط، والتطبيق يعرض العربية منها. الطلب يطلع من جهازك لرابط الإضافة اللي اخترته أنت، فما تضيفش إلا روابط تثق فيها.',
                  style: _t(12.5, FontWeight.w400, _muted, height: 1.75),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
