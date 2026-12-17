// About («حول أنيفيو»), reached from المزيد. The raw transparent logo,
// the crimson-on-near-black identity and the real version. Source /
// provider names are never shown to the user. No links: there is no public page
// to point at yet, and a dead button is worse than none.
//
// The support section carries the owner's own copy: voluntary support,
// nothing ever locked, the core free forever. Under it, his four
// crypto deposit wallets (USDT/BTC/ETH/USDC — see
// data/support_wallets.dart, where each address was verified against
// the QR in his own screenshots): coin picker, QR, copy button, and a
// wrong-network warning, because a transfer on the wrong network is
// gone for good. No payment platform, no lock, no ask beyond this.
// «الإبلاغ عن خطأ» deliberately lives OUTSIDE About, as its own row
// in المزيد (and account settings), per the owner's direction.
import 'dart:async' show Timer;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show Material, SelectableText;

import '../data/bug_report.dart' show anivioAppVersion, anivioBuildNumber;
import '../data/support_wallets.dart';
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
  /// Which support wallet is showing; USDT first (cheapest network).
  int _wallet = 0;

  /// True briefly after a copy, so the button itself confirms it.
  bool _copied = false;
  Timer? _copiedTimer;

  @override
  void dispose() {
    _copiedTimer?.cancel();
    super.dispose();
  }

  void _pickWallet(int i) {
    if (i == _wallet) return;
    _copiedTimer?.cancel();
    setState(() {
      _wallet = i;
      _copied = false;
    });
  }

  void _copyAddress(SupportWallet wallet) {
    Clipboard.setData(ClipboardData(text: wallet.address));
    _copiedTimer?.cancel();
    setState(() => _copied = true);
    _copiedTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _copied = false);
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
              _identityCard(),
              _supportCard(),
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
                Text(
                  'شنو هو التطبيق وشنو وراه',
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
          const SizedBox(height: 6),
          Text(
            'تطبيق مجاني بالعربي أولاً للأنمي والمانغا والمانهوا: '
            'شاهد واقرأ بترجمة عربية، وتابع تقدمك ومكتبتك في مكان واحد.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14.5,
              height: 1.6,
              color: AnivioColour.muted,
            ),
          ),
        ],
      ),
    );
  }

  /// Owner's support copy, verbatim, then his crypto wallets.
  Widget _supportCard() {
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AnivioIcon('heart', size: 21, color: AnivioColour.accent2),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'دعم أنيفيو',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: _rowInk,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AnivioColour.accent_soft,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'اختياري',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AnivioColour.accent2,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Anivio وُلد من حب الأنمي، وصُنع بكل حب من حمزة ليكون بيتك '
            'العربي للمشاهدة والقراءة — مجانياً، وسيبقى مجانياً دائماً. '
            'لا قفل على ميزة، ولا باب يُغلق في وجه أحد. لكن كل حلقة '
            'تشاهدها بترجمة عربية، وكل فصل تقرأه، وكل تحسين صغير '
            'يصلك، وراءه ساعات من العمل والخوادم والتطوير المستمر. '
            'دعمك — مهما كان بسيطاً — هو ما يُبقي هذا البيت قائماً، '
            'ويجعل ميا أذكى، والتطبيق أسرع، والمكتبة أكمل. إن أحببت '
            'Anivio يوماً، فدعمك اليوم هو أجمل طريقة لتقول: كمّل، نحن '
            'معك. شكراً لأنك جزء من الحكاية.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14,
              height: 1.6,
              color: AnivioColour.muted,
            ),
          ),
          const SizedBox(height: 18),
          Container(height: 1, color: _rowRule),
          const SizedBox(height: 16),
          _cryptoSupport(),
        ],
      ),
    );
  }

  /// Coin picker + QR + address + copy + wrong-network warning for
  /// the selected wallet. The network is named at every step — on the
  /// picker panel, beside the address, and in the warning — because
  /// sending on the wrong network loses the money for good.
  Widget _cryptoSupport() {
    final wallet = anivioSupportWallets[_wallet];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'الدعم بالعملات الرقمية',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 15,
            fontWeight: FontWeight.w900,
            color: _rowInk,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'اختار العملة، وتأكد من الشبكة قبل ما تبعت.',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 13,
            height: 1.5,
            color: AnivioColour.muted,
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            for (var i = 0; i < anivioSupportWallets.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: _coinChip(i)),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
          decoration: BoxDecoration(
            color: AnivioColour.panel2,
            borderRadius: BorderRadius.circular(AnivioShape.r_row),
            border: Border.all(color: _surfaceBorder),
          ),
          child: Column(
            children: [
              // White in both appearances: a QR needs its quiet zone
              // and full contrast to scan off the screen.
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: CustomPaint(
                  size: const Size.square(176),
                  painter: _QrPainter(wallet.qrRows),
                ),
              ),
              const SizedBox(height: 14),
              Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  '${wallet.symbol} · ${wallet.network}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: _rowInk,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                // Bidi isolates keep «Tron (TRC20)» together, in
                // order, inside the Arabic sentence.
                'الشبكة: \u2066${wallet.network}\u2069 بس',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AnivioColour.accent2,
                ),
              ),
              const SizedBox(height: 12),
              Directionality(
                textDirection: TextDirection.ltr,
                child: SelectableText(
                  wallet.address,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    height: 1.55,
                    color: AnivioColour.muted,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              AnivioPressable(
                onTap: () => _copyAddress(wallet),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  height: 50,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _copied ? AnivioColour.ok : AnivioColour.accent,
                    borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnivioIcon(
                        _copied ? 'check' : 'copy',
                        size: 18,
                        color: const Color(0xFFFFFFFF),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _copied ? 'اننسخ العنوان' : 'انسخ العنوان',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: const Color(0xFFFFFFFF),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFBBF24).withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AnivioShape.r_row),
            border: Border.all(
              color: const Color(0xFFFBBF24).withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnivioIcon(
                'triangle-alert',
                size: 20,
                color: anivioTone(0xFFFBBF24),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  // Bidi isolates + non-breaking spaces: the coin and
                  // network read as single units and never split
                  // across lines in the warning that matters most.
                  'تنبيه مهم: ابعت \u2066${wallet.symbol}\u2069 عبر شبكة '
                  '\u2066${wallet.network.replaceAll(' ', '\u00A0')}\u2069 بس. الإرسال عبر شبكة غلط ممكن '
                  'يضيّع المبلغ وما يرجعش. راجع العملة والشبكة '
                  'والعنوان قبل تأكيد الإرسال.',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    height: 1.6,
                    color: _rowInk,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _coinChip(int i) {
    final wallet = anivioSupportWallets[i];
    final selected = i == _wallet;
    return AnivioPressable(
      onTap: () => _pickWallet(i),
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 46,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AnivioColour.accent : AnivioColour.panel2,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: selected ? AnivioColour.accent : _surfaceBorder,
          ),
        ),
        child: Text(
          wallet.symbol,
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontFamily: AnivioType.latinFace,
            fontSize: 14,
            fontWeight: FontWeight.w900,
            color: selected ? const Color(0xFFFFFFFF) : AnivioColour.muted,
          ),
        ),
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
                      Text(
                        rows[i].value!,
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
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Draws a wallet's QR module matrix (data/support_wallets.dart) as
/// crisp black squares. The white card around it is the quiet zone.
class _QrPainter extends CustomPainter {
  const _QrPainter(this.rows);

  final List<String> rows;

  @override
  void paint(Canvas canvas, Size size) {
    final n = rows.length;
    if (n == 0) return;
    final cell = size.width / n;
    final paint = Paint()..color = const Color(0xFF000000);
    for (var y = 0; y < n; y++) {
      final row = rows[y];
      for (var x = 0; x < row.length; x++) {
        if (row.codeUnitAt(x) == 0x31) {
          // Slight overlap so no hairline gaps appear between modules.
          canvas.drawRect(
            Rect.fromLTWH(x * cell, y * cell, cell + 0.5, cell + 0.5),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.rows != rows;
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
