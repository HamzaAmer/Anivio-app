// Avatar picker, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main), <section data-screen="avatar">,
// rendered at 402x874. Tokens: app/lib/design/anivio_tokens.dart. Icons:
// app/lib/design/anivio_icons.dart.
//
// The reference's phone carries `glass-off`, so the header panel and the field
// are the flat fallback, #141418 with a #26262e border. The three standing rules
// hold: no colour gradients, no dark shadow behind any surface (the reference's
// face ring glow is gone; the crimson ring itself is a border and stays), and no
// crimson glow. The selected tile's ring is drawn as a flat 3px crimson border
// rather than the reference's 3px spread shadow, which is the same shape without
// a shadow.
//
// The 22 tiles are the reference's own avatar artwork, pulled out of its
// rendered grid and stored under assets/avatar. The screen opens on the
// saved choice and persists locally plus to the account when signed in.
//
// Scope: the avatar section only. It has no bottom navigation in the reference
// (`no-nav`), so none is built; the section keeps its own bottom padding.
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputDecoration, Material, TextField;

import '../data/app_state.dart' show authGateway, profileRepo;
import '../data/auth_gateway.dart';
import '../data/history_store.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_motion.dart';
import '../design/sakura_loading.dart';
import 'real_data_widgets.dart';

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _tileRing => anivioTone(0x29FFFFFF);

/// The reference's own avatar set, in its own order.
const List<String> _faces = [
  'assets/avatar/a00.png',
  'assets/avatar/a01.png',
  'assets/avatar/a02.png',
  'assets/avatar/a03.png',
  'assets/avatar/a04.png',
  'assets/avatar/a05.png',
  'assets/avatar/a06.png',
  'assets/avatar/a07.png',
  'assets/avatar/a08.png',
  'assets/avatar/a09.png',
  'assets/avatar/a10.png',
  'assets/avatar/a11.png',
  'assets/avatar/a12.png',
  'assets/avatar/a13.png',
  'assets/avatar/a14.png',
  'assets/avatar/a15.png',
  'assets/avatar/a16.png',
  'assets/avatar/a17.png',
  'assets/avatar/a18.png',
  'assets/avatar/a19.png',
  'assets/avatar/a20.png',
  'assets/avatar/a21.png',
];

class ReferenceAvatarScreen extends StatefulWidget {
  const ReferenceAvatarScreen({
    super.key,
    this.onBack,
    this.onSave,
    this.auth,
    this.onSyncAvatar,
  });

  final VoidCallback? onBack;
  final ValueChanged<int>? onSave;

  /// Identity for the preview name. Null uses the real gateway.
  final AuthGateway? auth;

  /// Persists the choice to the account (custom URL or
  /// 'anivio-avatar:N'). Null uses the profile repository when signed
  /// in; tests inject a fake.
  final Future<void> Function(String? value)? onSyncAvatar;

  @override
  State<ReferenceAvatarScreen> createState() => _ReferenceAvatarScreenState();
}

class _ReferenceAvatarScreenState extends State<ReferenceAvatarScreen> {
  AuthGateway get _auth => widget.auth ?? authGateway;

  /// Opens on the saved choice: the stored preset, or the first face
  /// when nothing was ever chosen.
  late int _selected = (historyStore.avatarIndex ?? 0).clamp(0, 21);
  late final TextEditingController _url = TextEditingController(
    text: historyStore.avatarUrl ?? '',
  );
  String? _name;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _url.addListener(_rebuild);
    _loadName();
  }

  @override
  void dispose() {
    _url.removeListener(_rebuild);
    _url.dispose();
    super.dispose();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _loadName() async {
    if (!_auth.signedIn) return;
    final cached = _auth.cachedDisplayName;
    if (cached != null && cached != _name && mounted) {
      setState(() => _name = cached);
    }
    try {
      final user = await _auth.currentUser();
      if (mounted && user?.displayName != null) {
        setState(() => _name = user!.displayName);
        return;
      }
    } catch (_) {}
    try {
      final username = await _auth.username();
      if (mounted && _name == null) setState(() => _name = username);
    } catch (_) {}
  }

  String get _customUrl => _url.text.trim();
  bool get _hasCustom => _customUrl.isNotEmpty;
  bool get _customValid {
    final uri = Uri.tryParse(_customUrl);
    return uri != null &&
        (uri.scheme == 'https' || uri.scheme == 'http') &&
        uri.host.isNotEmpty;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_hasCustom && !_customValid) {
      setState(() => _error = 'الرابط مش صحيح — حط رابط صورة يبدأ بـ https://');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final url = _hasCustom ? _customUrl : null;
    await historyStore.setAvatar(index: _selected, url: url);
    try {
      if (widget.onSyncAvatar != null) {
        await widget.onSyncAvatar!(url ?? 'anivio-avatar:$_selected');
      } else if (_auth.signedIn) {
        await profileRepo.setAvatar(url ?? 'anivio-avatar:$_selected');
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'اتحفظت الصورة على جهازك، لكن ما تزامنتش مع حسابك — حاول مرة ثانية.';
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    widget.onSave?.call(_selected);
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
              _preview(),
              _label('رابط صورة مخصصة ', 'Custom avatar URL — اختياري'),
              _urlField(),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13,
                      height: 1.7,
                      fontWeight: FontWeight.w700,
                      color: AnivioColour.accent2,
                    ),
                  ),
                ),
              _label('اختر صورة ', 'من صور Anivio الرمزية'),
              _grid(),
              _saveButton(),
            ],
          ),
        ),
      ),
    );
  }

  /// .app-head: the back button, the title and the line under it.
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
              decoration: BoxDecoration(
                color: _surface,
                shape: BoxShape.circle,
                border: Border.all(color: _surfaceBorder),
              ),
              child: Center(
                child: AnivioIcon(
                  'chevron-right',
                  size: 21,
                  color: anivioWhiteInDark,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'صورة الملف',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                Text(
                  'اختر صورة لملفك الواحد',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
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

  /// .pf-preview: the current face and the name under it.
  Widget _preview() {
    return Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 22),
      child: Column(
        children: [
          Container(
            width: 104,
            height: 104,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: AnivioColour.accent, width: 2),
            ),
            child: ClipOval(
              child: AvatarImage(
                index: _selected,
                url: _hasCustom && _customValid ? _customUrl : null,
              ),
            ),
          ),
          const SizedBox(height: 11),
          Text(
            _auth.signedIn
                ? (_name ?? _auth.email?.split('@').first ?? 'حسابك')
                : 'ملفك على هذا الجهاز',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 19,
              fontWeight: FontWeight.w900,
              height: 1.35,
              color: AnivioColour.ink,
            ),
          ),
        ],
      ),
    );
  }

  /// .pf-label: the line over a control, with its small note.
  Widget _label(String text, String small) {
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 9, left: 2, right: 2),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(text: text),
            TextSpan(
              text: small,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AnivioColour.faint,
              ),
            ),
          ],
        ),
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 14.5,
          fontWeight: FontWeight.w900,
          height: 1.35,
          color: AnivioColour.ink,
        ),
      ),
    );
  }

  /// .field: the custom URL input, left to right.
  Widget _urlField() {
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TextField(
          controller: _url,
          cursorColor: AnivioColour.accent,
          textAlign: TextAlign.left,
          style: TextStyle(
            fontFamily: AnivioType.latinFace,
            fontSize: 14.5,
            color: AnivioColour.ink,
          ),
          decoration: InputDecoration.collapsed(
            hintText: 'https://example.com/avatar.jpg',
            hintStyle: TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 14.5,
              color: AnivioColour.faint,
            ),
          ),
        ),
      ),
    );
  }

  /// .pf-ava-grid: six columns of round faces.
  Widget _grid() {
    return Column(
      children: [
        for (var row = 0; row * 6 < _faces.length; row++) ...[
          if (row > 0) const SizedBox(height: 12),
          Row(
            children: [
              for (var col = 0; col < 6; col++) ...[
                if (col > 0) const SizedBox(width: 12),
                Expanded(
                  child: row * 6 + col < _faces.length
                      ? _tile(row * 6 + col)
                      : const SizedBox.shrink(),
                ),
              ],
            ],
          ),
        ],
      ],
    );
  }

  Widget _tile(int index) {
    final sel = index == _selected && !_hasCustom;
    return GestureDetector(
      onTap: () => setState(() {
        _selected = index;
        _url.clear();
        _error = null;
      }),
      behavior: HitTestBehavior.opaque,
      child: AspectRatio(
        aspectRatio: 1,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: sel ? AnivioColour.accent : _tileRing,
                    width: 2,
                  ),
                ),
                child: ClipOval(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: Image.asset(
                          _faces[index],
                          fit: BoxFit.cover,
                          alignment: Alignment.topCenter,
                        ),
                      ),
                      if (sel)
                        PositionedDirectional(
                          bottom: 0,
                          end: 0,
                          child: Container(
                            width: 19,
                            height: 19,
                            decoration: const BoxDecoration(
                              color: AnivioColour.accent,
                              shape: BoxShape.circle,
                            ),
                            child: Center(
                              child: AnivioIcon(
                                'check',
                                size: 11,
                                color: anivioTone(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            // .pf-ava.sel: 3px ring at 40% crimson, sitting outside the tile.
            if (sel)
              Positioned(
                left: -3,
                top: -3,
                right: -3,
                bottom: -3,
                child: IgnorePointer(
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: anivioTone(0x66E11D48),
                        width: 3,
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

  /// .pf-save: the full-width primary button.
  Widget _saveButton() {
    return Padding(
      padding: const EdgeInsets.only(top: 26),
      child: AnivioPressable(
        onTap: _saving ? null : _save,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 55),
          decoration: BoxDecoration(
            color: AnivioColour.accent,
            borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_saving) ...[
                  const SakuraLoading.inline(size: 24),
                  const SizedBox(width: 8),
                ],
                Text(
                  _saving ? 'جارٍ الحفظ…' : 'حفظ الصورة',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: anivioTone(0xFFFFFFFF),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
