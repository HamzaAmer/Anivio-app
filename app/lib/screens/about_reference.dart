// About («حول أنيفيو»), reached from المزيد. The raw transparent logo,
// the crimson-on-near-black identity and the real version. Source /
// provider names are never shown to the user. Support options moved
// to the top of Settings (owner 2026-12-20) and no longer live here.
// «الإبلاغ عن خطأ» deliberately lives OUTSIDE About, as its own row
// in المزيد (and account settings), per the owner's direction.
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material;

import '../data/bug_report.dart' show anivioAppVersion, anivioBuildNumber;
import '../design/anivio_icons.dart';
import '../design/anivio_logo.dart';
import '../design/anivio_motion.dart' show AnivioPressable;
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _rowRule => anivioTone(0x14FFFFFF);
Color get _rowInk => anivioTone(0xFFE8E5EA);

class ReferenceAboutScreen extends StatefulWidget {
  const ReferenceAboutScreen({super.key, this.onBack});

  final VoidCallback? onBack;

  @override
  State<ReferenceAboutScreen> createState() => _ReferenceAboutScreenState();
}

class _ReferenceAboutScreenState extends State<ReferenceAboutScreen> {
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
              _identityCard(),
              _menu([
                _Row(
                  'الإصدار',
                  icon: 'info',
                  value: '$anivioAppVersion ($anivioBuildNumber)',
                  valueLtr: true,
                ),
              ]),
              const SizedBox(height: 22),
              Text(
                'صنع بكل حب من حمزة',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AnivioColour.accent2,
                ),
              ),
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
                  'حول أنيفيو',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _identityCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 26, 18, 22),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Column(
        children: [
          const AnivioLogo(size: 96),
          const SizedBox(height: 14),
          Text(
            'أنيفيو',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 26,
              fontWeight: FontWeight.w900,
              height: 1.25,
              color: AnivioColour.ink,
            ),
          ),
        ],
      ),
    );
  }

  Widget _menu(List<_Row> rows) {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            AnivioPressable(
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 58),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  border: i == rows.length - 1
                      ? null
                      : Border(bottom: BorderSide(color: _rowRule)),
                ),
                child: Row(
                  children: [
                    AnivioIcon(
                      rows[i].icon,
                      size: 21,
                      color: AnivioColour.accent2,
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Text(
                        rows[i].label,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: _rowInk,
                        ),
                      ),
                    ),
                    if (rows[i].value != null)
                      Flexible(
                        child: Text(
                          rows[i].value!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: rows[i].valueLtr
                              ? TextDirection.ltr
                              : null,
                          style: TextStyle(
                            fontFamily: rows[i].valueLtr
                                ? AnivioType.latinFace
                                : AnivioType.arabicFace,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AnivioColour.muted,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Row {
  const _Row(
    this.label, {
    required this.icon,
    this.value,
    this.valueLtr = false,
  });
  final String label;
  final String icon;
  final String? value;
  final bool valueLtr;
}
