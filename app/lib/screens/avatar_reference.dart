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
// 24 generated avatars approved by Hamza 2026-12-27 ('نعتمد'), square
// face crops of four sheets under assets/avatar, plus custom image
// by URL (Pinterest
// pin links resolve to their image) and from the gallery, both
// with preview + circular crop before saving. The screen opens on the
// saved choice and persists locally plus to the account when signed in.
//
// Scope: the avatar section only. It has no bottom navigation in the reference
// (`no-nav`), so none is built; the section keeps its own bottom padding.
import 'dart:io' show File;
import 'dart:typed_data' show Uint8List;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../glass/native_glass.dart' show GlassCircleButton;

import 'package:material_ui/material_ui.dart'
    show InputDecoration, Material, TextField;

import '../data/app_state.dart' show authGateway, profileRepo, supabase;
import '../data/avatar_image_source.dart';
import '../data/avatar_smart_crop.dart';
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
  'assets/avatar/a00.webp',
  'assets/avatar/a01.webp',
  'assets/avatar/a02.webp',
  'assets/avatar/a03.webp',
  'assets/avatar/a04.webp',
  'assets/avatar/a05.webp',
  'assets/avatar/a06.webp',
  'assets/avatar/a07.webp',
  'assets/avatar/a08.webp',
  'assets/avatar/a09.webp',
  'assets/avatar/a10.webp',
  'assets/avatar/a11.webp',
  'assets/avatar/a12.webp',
  'assets/avatar/a13.webp',
  'assets/avatar/a14.webp',
  'assets/avatar/a15.webp',
  'assets/avatar/a16.webp',
  'assets/avatar/a17.webp',
  'assets/avatar/a18.webp',
  'assets/avatar/a19.webp',
  'assets/avatar/a20.webp',
  'assets/avatar/a21.webp',
  'assets/avatar/a22.webp',
  'assets/avatar/a23.webp',
];

class ReferenceAvatarScreen extends StatefulWidget {
  const ReferenceAvatarScreen({
    super.key,
    this.onBack,
    this.onSave,
    this.auth,
    this.onSyncAvatar,
    this.onPickGallery,
    this.onResolveUrl,
    this.onUploadAvatar,
  });

  final VoidCallback? onBack;
  final ValueChanged<int>? onSave;

  /// Identity for the preview name. Null uses the real gateway.
  final AuthGateway? auth;

  /// Persists the choice to the account (custom URL or
  /// 'anivio-avatar:N'). Null uses the profile repository when signed
  /// in; tests inject a fake.
  final Future<void> Function(String? value)? onSyncAvatar;

  /// Gallery pick returning image bytes; null uses image_picker.
  final Future<Uint8List?> Function()? onPickGallery;

  /// URL resolver; null uses [resolveAvatarUrl].
  final Future<ResolvedAvatarImage> Function(String url)? onResolveUrl;

  /// Cropped-PNG upload returning its public URL; null uploads to
  /// the Supabase avatars bucket when signed in.
  final Future<String> Function(Uint8List png)? onUploadAvatar;

  @override
  State<ReferenceAvatarScreen> createState() => _ReferenceAvatarScreenState();
}

class _ReferenceAvatarScreenState extends State<ReferenceAvatarScreen>
    with SingleTickerProviderStateMixin {
  AuthGateway get _auth => widget.auth ?? authGateway;

  /// Opens on the saved choice: the stored preset, or the first face
  /// when nothing was ever chosen.
  late int _selected = (historyStore.avatarIndex ?? 0).clamp(0, 23);
  late final TextEditingController _url = TextEditingController(
    text: (historyStore.avatarUrl?.startsWith('https://') ?? false)
        ? historyStore.avatarUrl!
        : '',
  );
  String? _name;
  String? _error;
  bool _saving = false;
  bool _resolving = false;

  /// Bytes awaiting crop (gallery pick or resolved URL image) and
  /// the direct URL they came from, when they came from a link.
  Uint8List? _pickedBytes;
  String? _directUrl;

  /// The approved circular crop, PNG bytes; wins on save.
  Uint8List? _croppedBytes;
  final GlobalKey _cropKey = GlobalKey();

  /// Smart framing: the picked image is shown whole first, then
  /// animated onto the subject automatically — pinch/drag is an
  /// option afterwards, never forced (Hamza, 2026-12-27).
  final TransformationController _cropTransform = TransformationController();
  late final AnimationController _frameAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  )..addListener(_applyFrameAnim);
  Matrix4? _frameFrom;
  Matrix4? _frameTo;
  double? _imgW;
  double? _imgH;
  SmartCrop? _smart;
  bool _framing = false;
  Future<void>? _framingFuture;
  int _pickSeq = 0;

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
    _frameAnim.dispose();
    _cropTransform.dispose();
    super.dispose();
  }

  void _applyFrameAnim() {
    final from = _frameFrom, to = _frameTo;
    if (from == null || to == null) return;
    final t = Curves.easeOutCubic.transform(_frameAnim.value);
    _cropTransform.value = Matrix4Tween(begin: from, end: to).lerp(t);
  }

  /// A new picked/resolved image: show it whole, analyse it, then
  /// glide onto the subject.
  void _onPicked(Uint8List bytes, String? directUrl) {
    final seq = ++_pickSeq;
    _frameAnim.stop();
    _cropTransform.value = Matrix4.identity();
    setState(() {
      _pickedBytes = bytes;
      _directUrl = directUrl;
      _croppedBytes = null;
      _imgW = null;
      _imgH = null;
      _smart = null;
      _framing = true;
    });
    _framingFuture = _analyseForFraming(bytes, seq);
  }

  Future<void> _analyseForFraming(Uint8List bytes, int seq) async {
    try {
      final descriptor = await ui.ImageDescriptor.encoded(
        await ui.ImmutableBuffer.fromUint8List(bytes),
      );
      final w = descriptor.width, h = descriptor.height;
      // Dimensions first: the crop child takes the image's real
      // aspect immediately, so a tall image is cover-sized (never
      // squeezed into the square) even while analysis runs or if
      // it fails.
      if (mounted && seq == _pickSeq) {
        setState(() {
          _imgW = w.toDouble();
          _imgH = h.toDouble();
        });
      }
      final scale = 160 / (w > h ? w : h);
      final tw = (w * scale).round().clamp(8, 160);
      final th = (h * scale).round().clamp(8, 160);
      final codec = await descriptor.instantiateCodec(
        targetWidth: tw,
        targetHeight: th,
      );
      final frame = await codec.getNextFrame();
      final rgba = await frame.image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      final crop = rgba == null
          ? SmartCrop.center
          : smartAvatarCrop(
              rgba.buffer.asUint8List(),
              frame.image.width,
              frame.image.height,
            );
      frame.image.dispose();
      codec.dispose();
      descriptor.dispose();
      if (!mounted || seq != _pickSeq) return;
      setState(() {
        _imgW = w.toDouble();
        _imgH = h.toDouble();
        _smart = crop;
        _framing = false;
      });
      // Start at cover scale (image fills the circle, no empty
      // corners — never the whole tall image shrunk inside it),
      // then glide onto the subject.
      _cropTransform.value = _coverMatrix();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && seq == _pickSeq) _animateToSmart();
      });
    } catch (_) {
      if (!mounted || seq != _pickSeq) return;
      setState(() {
        _smart = SmartCrop.center;
        _framing = false;
      });
    }
  }

  /// Child size at cover scale: the shorter side fills the 280
  /// circle, the longer side keeps the full image reachable.
  (double, double) get _childSize {
    final w = _imgW, h = _imgH;
    if (w == null || h == null) return (280, 280);
    final minSide = w < h ? w : h;
    return (280 * w / minSide, 280 * h / minSide);
  }

  Matrix4 _matrix(double k, double cx, double cy) {
    // Screen = translate(140 - k·centre) · scale(k) · child point.
    return Matrix4.translationValues(140 - k * cx, 140 - k * cy, 0)
      ..multiply(Matrix4.diagonal3Values(k, k, 1));
  }

  /// Cover scale, centred: the image always fills the circle.
  Matrix4 _coverMatrix() {
    final (cw, ch) = _childSize;
    return _matrix(1, cw / 2, ch / 2);
  }

  Matrix4 _smartMatrix() {
    final (cw, ch) = _childSize;
    final crop = _smart ?? SmartCrop.center;
    return _matrix(1 / crop.side, crop.centerX * cw, crop.centerY * ch);
  }

  void _animateToSmart() {
    _frameFrom = _cropTransform.value.clone();
    _frameTo = _smartMatrix();
    _frameAnim.forward(from: 0);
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
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }

  /// Paste a link -> resolve it (direct image, or a Pinterest pin /
  /// page link to its declared image) -> crop preview. Honest
  /// Arabic error when the link gives no readable image.
  Future<void> _previewUrl() async {
    if (_resolving || _saving) return;
    if (!_customValid) {
      setState(() => _error = 'الرابط مش صحيح — حط رابط يبدأ بـ https://');
      return;
    }
    setState(() {
      _resolving = true;
      _error = null;
    });
    try {
      final resolved = widget.onResolveUrl != null
          ? await widget.onResolveUrl!(_customUrl)
          : await resolveAvatarUrl(_customUrl);
      if (!mounted) return;
      _onPicked(resolved.bytes, resolved.directUrl);
    } on AvatarResolveException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'ما قدرناش نجيب الصورة من الرابط — حاول مرة ثانية.',
        );
      }
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  Future<void> _pickGallery() async {
    if (_resolving || _saving) return;
    setState(() => _error = null);
    try {
      Uint8List? bytes;
      if (widget.onPickGallery != null) {
        bytes = await widget.onPickGallery!();
      } else {
        final picked = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 2048,
          maxHeight: 2048,
        );
        bytes = await picked?.readAsBytes();
      }
      if (bytes == null || !mounted) return; // cancelled: no error
      if (bytes.length > avatarMaxBytes) {
        setState(
          () => _error = 'الصورة كبيرة هلبا (أكثر من 12MB) — اختر صورة أصغر.',
        );
        return;
      }
      _url.clear();
      _onPicked(bytes, null);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'ما قدرناش نفتح المعرض — تأكد من إذن الصور وحاول مرة ثانية.',
        );
      }
    }
  }

  /// Captures the circular crop exactly as previewed, 512px PNG.
  Future<void> _approveCrop() async {
    // Never capture before the auto-framing has landed: saving
    // mid-analysis/mid-glide captured the wrong region (legs only,
    // Hamza 2026-12-28).
    if (_framing) await _framingFuture;
    if (!mounted) return;
    if (_frameAnim.isAnimating && _frameTo != null) {
      _frameAnim.stop();
      _cropTransform.value = _frameTo!;
    }
    // Let the final transform actually paint before capturing it.
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final boundary =
        _cropKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    try {
      final image = await boundary.toImage(
        pixelRatio: 512 / boundary.size.width,
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('no png');
      if (mounted) {
        setState(() {
          _croppedBytes = data.buffer.asUint8List();
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'ما قدرناش نقص الصورة — حاول مرة ثانية.');
      }
    }
  }

  Future<String> _writeLocalCrop(Uint8List png) async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File('${dir.path}/avatar_custom.png');
    await file.writeAsBytes(png, flush: true);
    return 'file:${file.path}';
  }

  Future<void> _syncValue(String value) async {
    if (widget.onSyncAvatar != null) {
      await widget.onSyncAvatar!(value);
    } else if (_auth.signedIn) {
      await profileRepo.setAvatar(value);
    }
  }

  Future<void> _save() async {
    if (_saving || _resolving) return;
    // A pasted link that was never previewed resolves first, so a
    // Pinterest pin link never saves as the page URL itself.
    if (_croppedBytes == null &&
        _pickedBytes == null &&
        _hasCustom &&
        _directUrl == null) {
      await _previewUrl();
      if (!mounted || _pickedBytes == null) return;
    }
    // The smart framing is already on the subject: saving captures
    // it directly instead of forcing an approve-then-save dance.
    if (_croppedBytes == null && _pickedBytes != null) {
      await _approveCrop();
      if (!mounted) return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (_croppedBytes != null) {
        // Local first: the avatar shows everywhere on this device
        // even if the upload cannot complete yet.
        final local = await _writeLocalCrop(_croppedBytes!);
        await historyStore.setAvatar(index: _selected, url: local);
        if (_auth.signedIn || widget.onUploadAvatar != null) {
          try {
            final publicUrl = widget.onUploadAvatar != null
                ? await widget.onUploadAvatar!(_croppedBytes!)
                : await supabase.uploadAvatarPng(_croppedBytes!);
            await historyStore.setAvatar(index: _selected, url: publicUrl);
            await _syncValue(publicUrl);
          } catch (_) {
            if (mounted) {
              setState(() {
                _saving = false;
                _error = 'اتحفظت الصورة على جهازك، لكن رفعها لحسابك ما كملش — حاول مرة ثانية.';
              });
            }
            return;
          }
        }
      } else if (_directUrl != null) {
        await historyStore.setAvatar(index: _selected, url: _directUrl);
        await _syncValue(_directUrl!);
      } else if (_pickedBytes != null) {
        setState(() {
          _saving = false;
          _error = 'ما قدرناش نقص الصورة — حاول مرة ثانية.';
        });
        return;
      } else {
        await historyStore.setAvatar(index: _selected, url: null);
        await _syncValue('anivio-avatar:$_selected');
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
        color: const Color(0x00000000),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 122),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _head(),
              _preview(),
              _label(
                'رابط صورة مخصصة ',
                'رابط صورة أو منشور Pinterest — https://',
              ),
              _urlField(),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _actionButton(
                      _resolving ? 'جارٍ جلب الصورة…' : 'معاينة الرابط',
                      _resolving ? null : _previewUrl,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _actionButton('اختر من المعرض', _pickGallery),
                  ),
                ],
              ),
              if (_pickedBytes != null) _cropSection(),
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
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          GlassCircleButton(
            onTap: widget.onBack,
            symbol: 'chevron.right',
            label: 'رجوع',
            fallback: AnivioPressable(
              onTap: widget.onBack,
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Center(
                  child: AnivioIcon(
                    'chevron-right',
                    size: 21,
                    color: anivioWhiteInDark,
                  ),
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
              child: _croppedBytes != null
                  ? Image.memory(_croppedBytes!, fit: BoxFit.cover)
                  : AvatarImage(index: _selected, url: historyStore.avatarUrl),
            ),
          ),
          const SizedBox(height: 11),
          Text(
            _auth.signedIn ? (_name ?? 'حسابك') : 'ملفك على هذا الجهاز',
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
    final sel =
        index == _selected && _pickedBytes == null && _directUrl == null;
    return GestureDetector(
      onTap: () => setState(() {
        _selected = index;
        _url.clear();
        _pickedBytes = null;
        _directUrl = null;
        _croppedBytes = null;
        _imgW = null;
        _imgH = null;
        _smart = null;
        _framing = false;
        _pickSeq++;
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

  Widget _actionButton(String label, VoidCallback? onTap) {
    return AnivioPressable(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: _surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _surfaceBorder),
        ),
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14.5,
              fontWeight: FontWeight.w900,
              color: AnivioColour.ink,
            ),
          ),
        ),
      ),
    );
  }

  /// Circular crop: the whole image first, then it glides onto the
  /// subject by itself. Drag/pinch afterwards only if he wants.
  Widget _cropSection() {
    final (cw, ch) = _childSize;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _label('قص الصورة ', 'تأطير تلقائي على الشخص — عدّل بالسحب لو تبي'),
        Center(
          child: SizedBox(
            width: 280,
            height: 280,
            child: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    key: _cropKey,
                    child: ClipOval(
                      child: InteractiveViewer(
                        transformationController: _cropTransform,
                        // The child is cover-sized (280 on the short
                        // side, longer on the long side): it must
                        // overflow the 280 circle, never be clamped
                        // into it — clamping squeezed a tall
                        // Pinterest image into the square and
                        // stretched the figure (Hamza, 2026-12-28).
                        constrained: false,
                        alignment: Alignment.topLeft,
                        // Cover is the floor: the image can never
                        // shrink inside the circle or leave empty
                        // corners (Hamza, 2026-12-28).
                        minScale: 1,
                        maxScale: 6,
                        boundaryMargin: EdgeInsets.zero,
                        onInteractionStart: (_) => _frameAnim.stop(),
                        child: SizedBox(
                          width: cw,
                          height: ch,
                          child: Image.memory(
                            _pickedBytes!,
                            width: cw,
                            height: ch,
                            // Cover, never fill: aspect is sacred
                            // even before the dimensions land.
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AnivioColour.accent,
                          width: 2,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          _framing ? 'جارٍ تأطير الصورة على الشخص…' : 'اتأطرت على الشخص تلقائياً — احفظ طول، أو عدّل بالسحب والتكبير.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AnivioColour.muted,
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _actionButton(
                _croppedBytes == null ? 'اعتماد القص' : 'اعتماد قص جديد',
                _approveCrop,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _actionButton('إعادة التأطير', () {
                if (_smart != null) _animateToSmart();
              }),
            ),
          ],
        ),
        if (_croppedBytes != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              'القص جاهز — اضغط حفظ الصورة تحت.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AnivioColour.muted,
              ),
            ),
          ),
      ],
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
