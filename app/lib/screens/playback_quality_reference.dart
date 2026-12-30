// The playback and quality settings screen, rebuilt from the design reference.
//
// Reference: docs/design/settings/playback-quality.html ("Anivio — التشغيل
// والجودة"). One screen: the default quality segment, the default speed
// segment, five switches, the subtitle size segment with its live preview, and
// the manager-free menu panels they sit in.
// Tokens: app/lib/design/anivio_tokens.dart. Icons: the reference's own paths,
// kept file-local because this page's set is not the shared Lucide sheet.
//
// Values this file's CSS states that the token file does not carry are marked
// "from the reference CSS" below and listed in the closeout report: the panel
// and row fill #141418, the line #26262e, the row rule rgba(255,255,255,.08),
// the row text #e8e5ea, the toggle's off fill rgba(120,120,128,.34), the
// segment's track rgba(0,0,0,.34) and its line rgba(255,255,255,.12), the
// preview's own two gradients over #17171c to #0a0a0d, its play disc and the
// caption chip's rgba(0,0,0,.82).
//
// The three standing rules hold for the surfaces: flat fills, no dark outer
// shadow, no crimson glow of their own. Two exceptions, both his: the page's
// three radial gradients, which he approved on the delete-account screen, and
// the subtitle preview's gradient, which is the reference's picture of a video
// frame rather than a surface.
//
// The bottom bar is the brief's locked one, not this preview's capsule, and it
// is drawn here exactly as the two screens before it draw it: the shell hides
// its own bar over a pushed route, so the screen carries it.
import 'dart:ui' as ui;

import '../design/anivio_design_system.dart' show AnivioAppleSwitch;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../design/anivio_tokens.dart';
import '../design/anivio_palette.dart';
import '../data/prefs.dart' show Prefs;
import '../data/subtitle_addons/subtitle_addons.dart' show SubtitleAddonEngine;
import '../glass/glass_segmented.dart' show GlassSegmented;
import '../player/external_player.dart'
    show
        ExternalPlayerChoice,
        ExternalPlayerChoiceName,
        externalChoiceForPlatform,
        externalPlayersFor;
import 'subtitle_addons_section.dart';

// From the reference CSS.
Color get _rowRule => anivioTone(0x14FFFFFF); // rgba(255,255,255,.08)
Color get _rowInk => anivioTone(0xFFE8E5EA);
const Color _accent = AnivioColour.accent;
Color get _accent2 => AnivioColour.accent2;
Color get _previewTop => anivioTone(0xFF17171C); // the preview's own gradient
Color get _previewBottom => anivioTone(0xFF0A0A0D);
Color get _playDisc => anivioTone(0x1AFFFFFF); // rgba(255,255,255,.10)
Color get _playLine => anivioTone(0x38FFFFFF); // rgba(255,255,255,.22)
Color get _captionChip => anivioTone(0xD1000000); // rgba(0,0,0,.82)
const Color _white = Color(0xFFFFFFFF);
Color get _ink => AnivioColour.ink;
Color get _muted => AnivioColour.muted;
Color get _faint => AnivioColour.faint;

/// The reference's icon markup, exactly as its own ICONS table writes it.
abstract final class _Ic {
  static const back = '<path d="m9 18 6-6-6-6"/>';
  static const monitorPlay =
      '<path d="M10 7.75a.75.75 0 0 1 1.14-.64l3.67 2.25a.75.75 0 0 1 0 1.28l-3.67 '
      '2.25A.75.75 0 0 1 10 12.25z"/><path d="M12 17v4"/><path d="M8 21h8"/>'
      '<rect x="2" y="3" width="20" height="14" rx="2"/>';
  static const gauge =
      '<path d="m12 14 4-4"/><path d="M3.34 19a10 10 0 1 1 17.32 0"/>';
  static const fastForward =
      '<path d="M13 19l9-7-9-7v14z"/><path d="M2 19l9-7-9-7v14z"/>';
  static const skipForward =
      '<path d="M5 4l10 8-10 8V4z"/><path d="M19 5v14"/>';
  static const history =
      '<path d="M3 12a9 9 0 1 0 9-9 9.75 9.75 0 0 0-6.74 '
      '2.74L3 8"/><path d="M3 3v5h5"/><path d="M12 7v5l4 2"/>';
  static const leaf =
      '<path d="M11 20A7 7 0 0 1 9.8 6.1C15.5 5 17 4.48 19 '
      '2c1 2 2 4.18 2 8 0 5.5-4.78 10-10 10Z"/>'
      '<path d="M2 21c0-3 1.85-5.36 5.08-6C9.5 14.52 12 13 13 12"/>';
  static const captions =
      '<rect width="18" height="14" x="3" y="5" rx="2"/>'
      '<path d="M7 15h4M15 15h2M7 11h2M13 11h4"/>';
  static const type =
      '<polyline points="4 7 4 4 20 4 20 7"/><path d="M9 20h6"/>'
      '<path d="M12 4v16"/>';
  static const play = '<path d="M6 3l14 9-14 9z"/>';
  // The bar's five glyphs, from this page's own reference markup.
}

/// The reference's qualities, speeds and subtitle sizes, in its own order.
const List<(String, String)> _qualities = [
  ('auto', 'تلقائي'),
  ('480p', '480p'),
  ('720p', '720p'),
  ('1080p', '1080p'),
];
const List<String> _speeds = ['0.75', '1', '1.25', '1.5', '2'];
const List<(String, String, double)> _subSizes = [
  ('small', 'صغير', 13),
  ('medium', 'متوسط', 16),
  ('large', 'كبير', 20),
];

class ReferencePlaybackQualityScreen extends StatefulWidget {
  const ReferencePlaybackQualityScreen({
    super.key,
    this.onBack,
    this.subtitleEngine,
  });

  /// The way out of the screen.
  final VoidCallback? onBack;

  /// Injectable for tests; the addons section uses the shared
  /// engine when null.
  final SubtitleAddonEngine? subtitleEngine;

  @override
  State<ReferencePlaybackQualityScreen> createState() =>
      _ReferencePlaybackQualityScreenState();
}

class _ReferencePlaybackQualityScreenState
    extends State<ReferencePlaybackQualityScreen> {
  /// Persisted values (Prefs), read by the player on open.
  String _quality = Prefs.defaultQuality;
  String _speed = _speedLabel(Prefs.defaultSpeed);
  String _subSize = Prefs.subtitleSize <= 14
      ? 'small'
      : Prefs.subtitleSize >= 18
      ? 'large'
      : 'medium';
  final Map<String, bool> _on = {
    'skipIntro': Prefs.skipIntro,
    'autoNext': Prefs.autoplayNext,
    'resume': Prefs.resumePlayback,
    'dataSaver': Prefs.dataSaver,
    'subs': Prefs.showSubtitles,
  };

  /// Player choice (approved external-player preview): internal
  /// Anivio by default; external reveals the player rows for this
  /// platform only (MX Android-only, Infuse iOS-only).
  bool _external = Prefs.externalPlayerChosen;
  ExternalPlayerChoice _externalChoice = externalChoiceForPlatform(
    ExternalPlayerChoiceName.fromStored(Prefs.externalPlayer),
    isIOS: defaultTargetPlatform == TargetPlatform.iOS,
  );

  static String _speedLabel(double v) =>
      v == v.truncateToDouble() ? '${v.toInt()}' : '$v';

  bool get _dataSaver => _on['dataSaver'] ?? false;
  bool get _subs => _on['subs'] ?? false;

  String _qualityLabel(String q) =>
      _qualities.firstWhere((e) => e.$1 == q, orElse: () => (q, q)).$2;

  String _subSizeLabel(String s) =>
      _subSizes.firstWhere((e) => e.$1 == s, orElse: () => (s, s, 16)).$2;

  double get _subSizePx => _subSizes
      .firstWhere((e) => e.$1 == _subSize, orElse: () => ('', '', 16))
      .$3;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: Stack(
          children: [
            // The reference's three radial gradients, as on the two screens
            // before this one.
            const Positioned.fill(child: _PageGlow()),
            Positioned.fill(
              child: SafeArea(
                bottom: false,
                child: SingleChildScrollView(
                  // .screen: padding 10px 18px 112px.
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 172),
                  child: _body(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _appHead(title: 'التشغيل والجودة', onBack: widget.onBack ?? () {}),
        _menu(
          top: 0,
          children: [
            _head(
              icon: _Ic.monitorPlay,
              label: 'جودة التشغيل الافتراضية',
              val: _qualityValue(),
            ),
            _seg(
              labels: [for (final q in _qualities) q.$2],
              selected: _qualities.indexWhere((q) => q.$1 == _quality),
              // Data saver caps the quality at 480p.
              disabledIndices: _dataSaver ? const {2, 3} : const {},
              onPick: (i) => setState(() {
                _quality = _qualities[i].$1;
                Prefs.setDefaultQuality(_quality);
              }),
            ),
            if (_dataSaver)
              _note(
                'وضع توفير البيانات مفعّل، فالجودة محدودة بـ 480p مهما كان '
                'اختيارك. طفّيه من تحت عشان ترجع لاختيارك.',
              )
            else
              const SizedBox(height: 12),
          ],
        ),
        // Approved preview anivio-external-player-preview: the
        // «المشغّل» section directly under quality. Internal is the
        // default; external reveals this platform's player rows.
        _menu(
          children: [
            _head(
              icon: _Ic.monitorPlay,
              label: 'المشغّل',
              val: _val(_external ? 'خارجي' : 'داخلي'),
            ),
            _seg(
              labels: const ['داخلي Anivio', 'خارجي'],
              selected: _external ? 1 : 0,
              onPick: (i) => setState(() {
                _external = i == 1;
                Prefs.setPlayerMode(_external ? 'external' : 'internal');
              }),
            ),
            _note(
              _external
                  ? 'الحلقة تفتح في مشغّل خارجي من اختيارك.'
                  : 'المشغّل الأساسي داخل التطبيق، بالترجمة والتقدّم والتخطي.',
            ),
            if (_external) ...[
              for (final choice in externalPlayersFor(
                isIOS: defaultTargetPlatform == TargetPlatform.iOS,
              ))
                _playerRow(choice),
              _note(
                'المشغّل الخارجي يخفف على الهواتف القديمة والذاكرة '
                'الضعيفة. الترجمة العربية تنبعت مع الحلقة، ولو المشغّل '
                'مش مثبّت نقترحوا تثبيته. بعض المشغّلات ما ترجّعش موضع '
                'التوقف، فالتقدّم ممكن ما يتسجلش بدقة.',
              ),
            ],
          ],
        ),
        _menu(
          children: [
            _head(
              icon: _Ic.gauge,
              label: 'سرعة التشغيل الافتراضية',
              val: _val('$_speed×'),
            ),
            _seg(
              labels: [for (final s in _speeds) '$s×'],
              selected: _speeds.indexOf(_speed),
              onPick: (i) => setState(() {
                _speed = _speeds[i];
                Prefs.setDefaultSpeed(double.parse(_speed));
              }),
            ),
            const SizedBox(height: 12),
          ],
        ),
        _menu(
          children: [
            _toggleRow('fastForward', 'تخطي المقدمة تلقائيًا', 'skipIntro'),
            _toggleRow(
              'skipForward',
              'التشغيل التلقائي للحلقة التالية',
              'autoNext',
            ),
            _toggleRow('history', 'استئناف من حيث توقفت', 'resume'),
            _toggleRow('leaf', 'وضع توفير البيانات', 'dataSaver'),
          ],
        ),
        _menu(
          children: [
            _toggleRow('captions', 'إظهار الترجمة', 'subs'),
            _head(
              icon: _Ic.type,
              label: 'حجم خط الترجمة',
              val: _val(_subs ? _subSizeLabel(_subSize) : 'الترجمة مخفية'),
            ),
            _seg(
              labels: [for (final s in _subSizes) s.$2],
              selected: _subSizes.indexWhere((s) => s.$1 == _subSize),
              enabled: _subs,
              onPick: (i) => setState(() {
                _subSize = _subSizes[i].$1;
                Prefs.setSubtitleSize(_subSizes[i].$3);
              }),
            ),
            _subPreview(),
          ],
        ),
        // Approved preview anivio-subtitle-addons-preview: the
        // إضافات الترجمة section under the existing subtitle
        // options, which stay exactly as they were.
        SubtitleAddonsSection(engine: widget.subtitleEngine),
      ],
    );
  }

  /// The quality row's value: the data saver overrides the choice.
  Widget _qualityValue() {
    if (_dataSaver) {
      return Text.rich(
        TextSpan(
          children: [
            TextSpan(text: '480p', style: _numStyle),
            const TextSpan(text: ' · توفير البيانات'),
          ],
        ),
        textDirection: TextDirection.rtl,
        style: _valStyle,
      );
    }
    if (_quality == 'auto') return _val('تلقائي');
    return _val(_qualityLabel(_quality), num: true);
  }

  // ----------------------------------------------------------------- builders --

  /// .app-head: the panel with the round back button and the name.
  Widget _appHead({required String title, required VoidCallback onBack}) {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 16),
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          GestureDetector(
            onTap: onBack,
            behavior: HitTestBehavior.opaque,
            child: Container(
              width: 44,
              height: 44,
              alignment: Alignment.center,
              child: _RefIcon(_Ic.back, size: 21, color: anivioWhiteInDark),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 22,
                fontWeight: FontWeight.w900,
                height: 1.35,
                color: _ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .menu: rows directly on the background.
  Widget _menu({double top = 16, required List<Widget> children}) {
    return Container(
      margin: EdgeInsets.only(top: top),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }

  /// .menu > button.head: the panel's own caption row, which takes no taps and
  /// carries the current value at its end.
  Widget _head({
    required String icon,
    required String label,
    required Widget val,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.fromLTRB(0, 16, 0, 6),
      child: Row(
        children: [
          _RefIcon(icon, size: 20, color: _accent2),
          // The reference's head is a 13px-gap flex row, so the value is a
          // fixed 13px away from the caption. The caption keeps the rest and
          // wraps on its own, which is what the data saver's wide value does.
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
          val,
        ],
      ),
    );
  }

  /// .menu .val: the quiet value at the end of a caption row.
  Widget _val(String text, {bool num = false}) => Text(
    text,
    textDirection: num ? TextDirection.ltr : TextDirection.rtl,
    style: num ? _valNumStyle : _valStyle,
  );

  /// .menu > button: a 20px icon, a bold line and a switch, with the
  /// hairline under every row but the last. Only the data saver keeps an
  /// explanation line, carrying its 480p in the number face.
  Widget _toggleRow(String icon, String label, String key) {
    final on = _on[key] ?? false;
    final subSpans = TextSpan(
      children: [
        const TextSpan(text: 'يحدّ الجودة بـ '),
        TextSpan(text: '480p', style: _numStyle),
        const TextSpan(text: ' عشان يقلل استهلاك النت'),
      ],
    );
    return GestureDetector(
      onTap: () => setState(() {
        _on[key] = !on;
        switch (key) {
          case 'skipIntro':
            Prefs.setSkipIntro(!on);
          case 'autoNext':
            Prefs.setAutoplayNext(!on);
          case 'resume':
            Prefs.setResumePlayback(!on);
          case 'dataSaver':
            Prefs.setDataSaver(!on);
          case 'subs':
            Prefs.setShowSubtitles(!on);
        }
      }),
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _rowRule)),
        ),
        child: Row(
          children: [
            _RefIcon(_iconPath(icon), size: 20, color: _accent2),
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
                      color: _rowInk,
                    ),
                  ),
                  if (key == 'dataSaver') ...[
                    const SizedBox(height: 2),
                    Text.rich(
                      subSpans,
                      textDirection: TextDirection.rtl,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        height: 1.55,
                        color: _muted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 13),
            _toggle(
              on,
              label,
              () => setState(() {
                _on[key] = !on;
                switch (key) {
                  case 'skipIntro':
                    Prefs.setSkipIntro(!on);
                  case 'autoNext':
                    Prefs.setAutoplayNext(!on);
                  case 'resume':
                    Prefs.setResumePlayback(!on);
                  case 'dataSaver':
                    Prefs.setDataSaver(!on);
                  case 'subs':
                    Prefs.setShowSubtitles(!on);
                }
              }),
            ),
          ],
        ),
      ),
    );
  }

  /// One external-player radio row from the approved preview: the
  /// radio at the start, name over its one-line description, the
  /// «الأفضل» tag on auto, hairline under every row. No cards.
  Widget _playerRow(ExternalPlayerChoice choice) {
    final selected = _externalChoice == choice;
    final description = switch (choice) {
      ExternalPlayerChoice.auto => 'يختار أفضل مشغّل متاح على جهازك',
      ExternalPlayerChoice.vlc => 'خفيف، آيفون وأندرويد',
      ExternalPlayerChoice.mx => 'أندرويد — خفيف على الهواتف القديمة',
      ExternalPlayerChoice.infuse => 'آيفون — أقوى دعم للترجمة',
    };
    return GestureDetector(
      key: ValueKey('externalPlayer-${choice.name}'),
      onTap: () => setState(() {
        _externalChoice = choice;
        Prefs.setExternalPlayer(choice.stored);
      }),
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 58),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _rowRule)),
        ),
        child: Row(
          children: [
            // Radio: crimson ring, filled centre when selected.
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? _accent : _faint,
                  width: 2,
                ),
              ),
              child: selected
                  ? Center(
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: _accent,
                        ),
                      ),
                    )
                  : null,
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    choice.label,
                    style: TextStyle(
                      fontFamily: choice == ExternalPlayerChoice.auto
                          ? AnivioType.arabicFace
                          : AnivioType.latinFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      height: 18 / 15,
                      color: _rowInk,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    description,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      height: 1.55,
                      color: _muted,
                    ),
                  ),
                ],
              ),
            ),
            if (choice == ExternalPlayerChoice.auto) ...[
              const SizedBox(width: 13),
              Text(
                'الأفضل',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: _accent2,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// .toggle: 51x31 with a 27 knob that crosses to the other side when on.
  Widget _toggle(bool on, String label, VoidCallback onTap) =>
      AnivioAppleSwitch(
        value: on,
        semanticLabel: label,
        onChanged: (_) => onTap(),
      );

  /// .seg: the shared segmented lens (Apple's UISegmentedControl
  /// with Liquid Glass on, drawn capsule otherwise) in the
  /// reference track's box: same margins and 50px height. The old
  /// hand-drawn pill jumped between choices with no lens, and its
  /// light-mode selected label washed out.
  Widget _seg({
    required List<String> labels,
    required int selected,
    required ValueChanged<int> onPick,
    bool enabled = true,
    Set<int> disabledIndices = const {},
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 8, 0, 4),
      child: GlassSegmented(
        labels: labels,
        selected: selected < 0 ? 0 : selected,
        onPick: onPick,
        height: 50,
        fontSize: 13.5,
        enabled: enabled,
        disabledIndices: disabledIndices,
      ),
    );
  }

  /// .glass-note: the line under a segment.
  Widget _note(String text) {
    return Padding(
      // The segment's 4px bottom margin and this 9px top margin collapse to 9
      // in the reference, so the gap here is 9 in total, not 13.
      padding: const EdgeInsets.fromLTRB(0, 5, 0, 16),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13,
          height: 1.75,
          color: _muted,
        ),
      ),
    );
  }

  /// .sub-preview: the reference's own picture of a video frame, with the
  /// caption line at the size the segment picks.
  Widget _subPreview() {
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 10, 0, 16),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AnivioShape.r_btn),
      ),
      child: AspectRatio(
        aspectRatio: 16 / 8.4,
        child: Stack(
          children: [
            // linear-gradient(160deg,#17171c,#0a0a0d 70%)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment(-0.342, -0.940),
                    end: Alignment(0.342, 0.940),
                    colors: [_previewTop, _previewBottom],
                    stops: [0, 0.7],
                  ),
                ),
              ),
            ),
            const Positioned.fill(child: CustomPaint(painter: _PreviewGlow())),
            // .pv-play: a 46px disc whose centre sits at 42% of the frame.
            LayoutBuilder(
              builder: (context, frame) => Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    top: frame.maxHeight * 0.42 - 23,
                    child: Center(
                      child: Opacity(
                        opacity: _subs ? 1 : 0.45,
                        child: Container(
                          width: 46,
                          height: 46,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: _playDisc,
                            shape: BoxShape.circle,
                            border: Border.all(color: _playLine),
                          ),
                          child: Padding(
                            padding: const EdgeInsetsDirectional.only(start: 2),
                            child: _RefIcon(_Ic.play, size: 19, color: _white),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 14,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Center(
                  child: Opacity(
                    opacity: _subs ? 1 : 0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: _captionChip,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'لن أتراجع… هذه هي قوتي الحقيقية!',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: _subSizePx,
                          fontWeight: FontWeight.w800,
                          height: 1.5,
                          color: _white,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _iconPath(String name) => switch (name) {
    'fastForward' => _Ic.fastForward,
    'skipForward' => _Ic.skipForward,
    'history' => _Ic.history,
    'leaf' => _Ic.leaf,
    'captions' => _Ic.captions,
    _ => _Ic.captions,
  };
}

/// .num inside a line: the number face, taking the size and colour around it.
const TextStyle _numStyle = TextStyle(fontFamily: AnivioType.latinFace);

/// .menu .val, in the body face and the number face.
TextStyle get _valStyle => TextStyle(
  fontFamily: AnivioType.arabicFace,
  fontSize: 13,
  fontWeight: FontWeight.w700,
  height: 16 / 13,
  color: _faint,
);
TextStyle get _valNumStyle => TextStyle(
  fontFamily: AnivioType.latinFace,
  fontSize: 13,
  fontWeight: FontWeight.w700,
  height: 16 / 13,
  color: _faint,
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
  final shader = ui.Gradient.radial(
    centre,
    rx,
    [colour, colour.withValues(alpha: 0)],
    [0.0, stop],
    TileMode.clamp,
    Matrix4.diagonal3Values(1, sy, 1).storage,
  );
  canvas.drawRect(Offset.zero & s, Paint()..shader = shader);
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
  void paint(Canvas canvas, Size s) {
    // 430px 300px at 92% -4%, rgba(225,29,72,.26)
    _paintGlow(
      canvas,
      s,
      0.92,
      -0.04,
      430,
      300,
      _accent.withValues(alpha: .26),
      .64,
    );
    // 360px 330px at -14% 46%, rgba(225,29,72,.12)
    _paintGlow(
      canvas,
      s,
      -0.14,
      0.46,
      360,
      330,
      _accent.withValues(alpha: .12),
      .64,
    );
    // 440px 360px at 108% 98%, rgba(251,113,133,.15)
    _paintGlow(
      canvas,
      s,
      1.08,
      0.98,
      440,
      360,
      _accent2.withValues(alpha: .15),
      .64,
    );
  }

  @override
  bool shouldRepaint(_PageGlowPainter old) => false;
}

/// .sub-preview's own two glows, over its linear gradient.
class _PreviewGlow extends CustomPainter {
  const _PreviewGlow();

  @override
  void paint(Canvas canvas, Size s) {
    // 340px 180px at 85% -20%, rgba(225,29,72,.38)
    _paintGlow(
      canvas,
      s,
      0.85,
      -0.20,
      340,
      180,
      _accent.withValues(alpha: .38),
      .65,
    );
    // 300px 200px at 0% 115%, rgba(251,113,133,.20)
    _paintGlow(
      canvas,
      s,
      0.0,
      1.15,
      300,
      200,
      _accent2.withValues(alpha: .20),
      .65,
    );
  }

  @override
  bool shouldRepaint(_PreviewGlow old) => false;
}
