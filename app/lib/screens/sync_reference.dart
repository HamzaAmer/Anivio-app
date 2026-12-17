// Sync, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main), <section data-screen="sync">,
// rendered at 402x874. Tokens: app/lib/design/anivio_tokens.dart. Icons:
// app/lib/design/anivio_icons.dart.
//
// The reference's phone carries `glass-off`, so the header, the three service
// cards and the closing card are the flat fallback: #141418 with a #26262e
// border at radius 22. The three standing rules hold: each service logo is one
// flat colour sampled from the reference's own render instead of its gradient,
// the cards carry no dark outer shadow, and the connect button is a flat
// crimson fill with no glow.
//
// The cards open and close; the first one is open the way the reference opens
// it. Connect/fetch/match/review/apply run through the real import service;
// a service whose build define is absent shows an honest not-configured
// state instead of a form that cannot work.
//
// Scope: the sync section only. It has no bottom navigation in the reference,
// so none is built here; the section keeps its own bottom padding.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField;

import '../data/import/import_job.dart';
import '../design/sync_app_icons.dart';
import '../data/import/import_models.dart';
import '../data/import/import_service.dart';
import '../data/import/import_store.dart' show ImportConnection;
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/sakura_loading.dart';
import 'real_data_widgets.dart';

Color get _surface => anivioTone(0xFF141418);
Color get _surfaceBorder => anivioTone(0xFF26262E);
Color get _headInk => anivioTone(0xFFF5F3F4);
Color get _noteInk => anivioTone(0xFFE6CDD4);
Color get _closingFill => anivioTone(0xFF1E1214);
Color get _closingLine => anivioTone(0x6BE11D48);

/// One importable service (Anime Cloud, Anime Slayer, Anime Witcher).
class _Service {
  const _Service(
    this.id,
    this.provider,
    this.arabic,
    this.latin,
    this.line,
    this.note,
    this.loginHint, {
    this.googleTitle,
    this.googleSteps = const [],
  });
  final String id;
  final ImportProvider provider;
  final String loginHint;
  final String arabic;
  final String latin;
  final String line;

  final String note;

  /// For accounts linked with Google: an honest heading plus the exact
  /// steps that make the same account connectable here. There is no
  /// Google button — no direct Google-token import path exists for
  /// these services, and a fake one would only fail the user.
  final String? googleTitle;
  final List<String> googleSteps;
}

List<_Service> get _services => [
  _Service(
    'cloud',
    ImportProvider.animeCloud,
    'أنمي كلاود',
    'Anime Cloud',
    'سجل المشاهدة وقائمة المفضلة',
    'سجّل دخولك بحسابك في أنمي كلاود، وبنجيب سجل مشاهدتك ونعرضه عليك للمراجعة قبل الاستيراد. حسابك من كلاود الجديد بجوجل أو Patreon؟ هذا نظام حسابات مختلف وما يرتبطش هنا بعد؛ الربط الحالي لحسابات كلاود القديم بالبريد وكلمة السر.',
    'البريد الإلكتروني',
  ),
  _Service(
    'slayer',
    ImportProvider.animeSlayer,
    'أنمي سلاير',
    'Anime Slayer',
    'الحلقات المشاهدة وتقدمك فيها',
    'سجّل دخولك بحسابك في أنمي سلاير، وبنجيب الحلقات التي شاهدتها ونعرضها عليك للمراجعة قبل الاستيراد.',
    'البريد الإلكتروني',
    googleTitle: 'حسابك في سلاير مربوط بجوجل؟',
    googleSteps: [
      'ما فيش زر جوجل هنا، لأن سلاير ما يعطيش طريقة ربط مباشرة لتطبيق ثاني — لكن حسابك نفسه يشتغل، وسجلّك وتقدمك ما يضيعوش.',
      'افتح تطبيق أنمي سلاير وسجّل دخولك بجوجل زي العادة.',
      'من إعدادات حسابك في سلاير، أضِف بريدك (نفس بريد جوجل) لو ما كانش مضاف.',
      'اطلب «نسيت كلمة السر» على نفس البريد، وعيّن كلمة سر جديدة من الرابط اللي يوصلك.',
      'ارجع هنا واربط ببريدك الإلكتروني وكلمة السر الجديدة — نفس حسابك، ونفس سجلّك.',
    ],
  ),
  _Service(
    'witcher',
    ImportProvider.animeWitcher,
    'أنمي ويتشر',
    'Anime Witcher',
    'قائمتك وآخر ما شاهدته',
    'سجّل دخولك بحسابك في أنمي ويتشر، وبنجيب قائمتك وآخر ما شاهدته ونعرضه عليك للمراجعة قبل الاستيراد.',
    'البريد الإلكتروني',
    googleTitle: 'حسابك في ويتشر مربوط بجوجل؟',
    googleSteps: [
      'ما فيش زر جوجل هنا، لأن ويتشر ما يعطيش طريقة ربط مباشرة لتطبيق ثاني — لكن حسابك نفسه يشتغل، وقائمتك وتقدمك ما يضيعوش.',
      'افتح تطبيق أنمي ويتشر وسجّل دخولك بجوجل زي العادة.',
      'من داخل ويتشر عيّن كلمة سر لحسابك (تغيير كلمة السر).',
      'ارجع هنا واربط ببريد جوجل نفسه وكلمة السر اللي عيّنتها — نفس حسابك، ونفس سجلّك.',
    ],
  ),
];

class ReferenceSyncScreen extends StatefulWidget {
  const ReferenceSyncScreen({super.key, this.onBack, this.importer, this.job});

  /// The header's button goes back to the account screen; the screen reports it.
  final VoidCallback? onBack;

  /// Import pipeline. Null uses the real service; tests inject a fake.
  final SyncImporter? importer;

  /// The background import run. Null uses the app-wide shared job, so
  /// a run started here keeps going (and stays visible on the card)
  /// when the user leaves this screen; tests inject their own.
  final ImportJob? job;

  @override
  State<ReferenceSyncScreen> createState() => _ReferenceSyncScreenState();
}

class _ReferenceSyncScreenState extends State<ReferenceSyncScreen> {
  /// The reference opens the first service and leaves the other two closed.
  final Set<String> _open = {'cloud'};

  late final SyncImporter _importer = widget.importer ?? ImportService();

  final Map<String, TextEditingController> _logins = {
    for (final s in _services) s.id: TextEditingController(),
  };
  final Map<String, TextEditingController> _passwords = {
    for (final s in _services) s.id: TextEditingController(),
  };

  /// Real connection state per service id; absent while loading.
  final Map<String, ImportConnection> _connections = {};
  final Map<String, String> _errors = {};

  /// Disconnect is the only operation still owned by this screen;
  /// fetch/match/apply belong to the background [ImportJob].
  String? _disconnectingId;

  late final ImportJob _job = widget.job ?? sharedImportJob;

  /// Whether the review sheet is open over this screen. The review
  /// itself lives in the job: closing the sheet (or leaving the
  /// screen) keeps it pending on the card until applied/discarded.
  bool _reviewOpen = false;
  ImportJobPhase _lastJobPhase = ImportJobPhase.idle;

  String? _toast;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    _lastJobPhase = _job.phase;
    _job.addListener(_onJobChanged);
    _loadConnections();
  }

  @override
  void dispose() {
    _job.removeListener(_onJobChanged);
    for (final c in [..._logins.values, ..._passwords.values]) {
      c.dispose();
    }
    _toastTimer?.cancel();
    super.dispose();
  }

  /// The job outlives this screen; while the screen is mounted it
  /// mirrors the job, auto-opens the review when matching finishes
  /// in front of the user, and surfaces completion. A review that
  /// finished while the user was elsewhere does NOT pop open on
  /// return — the card offers it.
  void _onJobChanged() {
    if (!mounted) return;
    final phase = _job.phase;
    final wasRunning =
        _lastJobPhase == ImportJobPhase.connecting ||
        _lastJobPhase == ImportJobPhase.fetching ||
        _lastJobPhase == ImportJobPhase.matching;
    if (phase == ImportJobPhase.reviewReady && wasRunning) {
      _reviewOpen = true;
    }
    // The shared store is the one source: a connect that then
    // failed to fetch still connected, and a finished apply wrote
    // new import counts — reload on those transitions so this
    // card never disagrees with account settings.
    if (phase != _lastJobPhase &&
        (phase == ImportJobPhase.fetching ||
            phase == ImportJobPhase.reviewReady ||
            phase == ImportJobPhase.error ||
            phase == ImportJobPhase.done)) {
      _loadConnections();
    }
    if (phase == ImportJobPhase.done &&
        _lastJobPhase == ImportJobPhase.applying) {
      _reviewOpen = false;
      final service = _services.where((s) => _job.isFor(s.provider));
      if (service.isNotEmpty) {
        _showToast('اكتمل الاستيراد من ${service.first.arabic}');
      }
    }
    _lastJobPhase = phase;
    setState(() {});
  }

  bool _configured(_Service s) => switch (s.provider) {
    ImportProvider.animeCloud => true,
    ImportProvider.animeSlayer => _importer.slayerConfigured,
    ImportProvider.animeWitcher => _importer.witcherConfigured,
  };

  Future<void> _loadConnections() async {
    for (final s in _services) {
      try {
        final connection = await _importer.connection(s.provider);
        if (mounted) setState(() => _connections[s.id] = connection);
      } catch (_) {
        if (mounted) {
          setState(
            () => _errors[s.id] =
                'ما قدرنا نقرأ حالة الربط على هذا الجهاز، حاول مرة ثانية.',
          );
        }
      }
    }
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(milliseconds: 3200), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  String _errorText(Object e) => e is ImportException
      ? e.message
      : 'صار خطأ وما تمّتش العملية، تأكد من اتصالك وحاول مرة ثانية.';

  /// Starts connect (when [connectFirst]) + fetch + match as a
  /// background job and returns immediately: the user can leave
  /// this screen and use the app while it runs; the card shows the
  /// progress, and the review waits on the card when it is ready.
  /// Nothing is applied until the user confirms in the review.
  void _fetchReview(_Service s, {required bool connectFirst}) {
    if (_job.reviewPending && _job.isFor(s.provider)) {
      setState(() => _reviewOpen = true);
      return;
    }
    if (_job.isRunning || _job.reviewPending) return;
    setState(() => _errors.remove(s.id));
    Future<void> Function()? connect;
    if (connectFirst) {
      final login = _logins[s.id]!.text.trim();
      final password = _passwords[s.id]!.text;
      // The password served its one login call; never keep it in
      // the field (the closure copy is dropped with the job run).
      _passwords[s.id]!.clear();
      connect = () async {
        final connection = await _importer.connect(
          s.provider,
          login: login,
          password: password,
        );
        if (mounted) setState(() => _connections[s.id] = connection);
      };
    }
    _job.start(importer: _importer, provider: s.provider, connect: connect);
  }

  Future<void> _disconnect(_Service s) async {
    // Never disconnect under a running or pending-review import.
    if (_disconnectingId != null || _job.isRunning || _job.reviewPending) {
      return;
    }
    setState(() {
      _disconnectingId = s.id;
      _errors.remove(s.id);
    });
    try {
      await _importer.disconnect(s.provider);
      _logins[s.id]!.clear();
      _passwords[s.id]!.clear();
      _job.clearFinished(s.provider);
      final connection = await _importer.connection(s.provider);
      if (mounted) {
        setState(() => _connections[s.id] = connection);
        _showToast('انقطع ربط ${s.arabic}');
      }
    } catch (e) {
      if (mounted) setState(() => _errors[s.id] = _errorText(e));
    } finally {
      if (mounted) setState(() => _disconnectingId = null);
    }
  }

  void _toggleReviewItem(int index, bool on) {
    final items = _job.reviewItems;
    final item = items[index];
    if (item.conflict) return;
    _job.updateReviewItems([
      for (var i = 0; i < items.length; i++)
        if (i != index)
          items[i]
        else if (on && item.media == null && item.suggestedMedia != null)
          item.copyWith(
            media: item.suggestedMedia,
            confidence: MatchConfidence.manual,
            confirmed: true,
          )
        else
          item.copyWith(confirmed: on && item.media != null),
    ]);
  }

  /// Applies the review as a background job too: the sheet can be
  /// closed and the screen left while it runs; the card carries
  /// the applying state and then the result.
  void _applyReview() {
    _job.applyReview();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            Positioned.fill(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 122),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _header(),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 10, 0, 20),
                      child: Text(
                        'اربط حسابك وAnivio يستورد الحلقات اللي شاهدتها وتقدمك، ويكمل معاك '
                        'من نفس النقطة — بدون ما تعيد شيء من الصفر.',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          height: 1.85,
                          color: AnivioColour.muted,
                        ),
                      ),
                    ),
                    for (var i = 0; i < _services.length; i++)
                      AnivioReveal(
                        delay: Duration(milliseconds: 60 * i),
                        builder: (context, t) => _card(_services[i], index: i),
                      ),
                    AnivioReveal(
                      delay: const Duration(milliseconds: 180),
                      builder: (context, t) => _closing(),
                    ),
                  ],
                ),
              ),
            ),
            if (_reviewOpen &&
                (_job.reviewPending || _job.phase == ImportJobPhase.applying))
              _reviewSheet(),
            PositionedDirectional(
              start: 18,
              end: 18,
              bottom: 28,
              child: IgnorePointer(
                ignoring: _toast == null,
                child: AnimatedOpacity(
                  opacity: _toast == null ? 0 : 1,
                  duration: const Duration(milliseconds: 300),
                  child: Center(child: _toastView()),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toastView() {
    if (_toast == null) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      decoration: BoxDecoration(
        color: anivioTone(0xF218181E),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: anivioTone(0x1FFFFFFF)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnivioIcon('check', size: 16, color: AnivioColour.accent2),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              _toast!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s13_5,
                fontWeight: FontWeight.w800,
                color: AnivioColour.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .app-head: the back button, the title and the line under it.
  Widget _header() {
    return Container(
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
                  size: 20,
                  color: anivioWhiteInDark,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'الحسابات والمزامنة',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: _headInk,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'جيب سجل مشاهدتك من تطبيقاتك الثانية',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    height: 1.45,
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

  /// .sync-card: the service row and, when open, its form.
  Widget _card(_Service s, {required int index}) {
    final open = _open.contains(s.id);
    return Container(
      margin: EdgeInsets.only(
        top: index == 0 ? 0 : 13,
        bottom: index == _services.length - 1 ? 0 : 13,
      ),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnivioPressable(
            onTap: () => setState(() {
              if (!_open.remove(s.id)) _open.add(s.id);
            }),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  // Official app icon (user 2026-12-15), same 48 tile.
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: Image.memory(
                      switch (s.id) {
                        'slayer' => slayerIconBytes,
                        'witcher' => witcherIconBytes,
                        _ => cloudIconBytes,
                      },
                      width: 48,
                      height: 48,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text.rich(
                          TextSpan(
                            children: [
                              TextSpan(text: s.arabic),
                              TextSpan(
                                text: '  ${s.latin}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w900,
                                  color: AnivioColour.faint,
                                ),
                              ),
                            ],
                          ),
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: _headInk,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          s.line,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w400,
                            color: AnivioColour.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Transform.rotate(
                    angle: open ? 3.14159 : 0,
                    child: AnivioIcon(
                      'chevron-down',
                      size: 24,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 17),
              child: _cardBody(s),
            ),
        ],
      ),
    );
  }

  /// Result line for a finished run, kept on the card by the job
  /// so it is still there when the user returns to this screen.
  String? _resultText(_Service s) {
    if (!_job.isFor(s.provider) || _job.phase != ImportJobPhase.done) {
      return null;
    }
    final result = _job.result;
    if (result == null) return null;
    return 'استُورد ${result.appliedTitles} عملًا (${result.appliedEpisodes} حلقة)، '
        'وتخطّينا ${result.skippedTitles} عملًا.'
        '${result.failedTitles == 0 ? '' : ' منها ${result.failedTitles} عملًا ما قدرنا نتحقق منهم توا، جرّب المزامنة مرة ثانية.'}'
        '${result.errors.isEmpty ? '' : ' أخطاء: ${result.errors.join('؛ ')}'}';
  }

  Widget _cardBody(_Service s) {
    final jobHere = _job.isFor(s.provider);
    final runningHere = jobHere && _job.isRunning;
    final reviewHere = jobHere && _job.reviewPending;
    // One run at a time across providers: while any run is going
    // (or a review waits), other cards cannot start a duplicate.
    final jobBusy = _job.isRunning || _job.reviewPending;
    final disconnecting = _disconnectingId == s.id;
    final busy = runningHere || disconnecting;
    final error =
        _errors[s.id] ??
        (jobHere && _job.phase == ImportJobPhase.error ? _job.error : null) ??
        (jobHere && _job.reviewPending ? _job.error : null);
    final result = _resultText(s);
    final connection = _connections[s.id];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.note,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 13.5,
            fontWeight: FontWeight.w400,
            height: 1.75,
            color: AnivioColour.muted,
          ),
        ),
        const SizedBox(height: 13),
        if (!_configured(s))
          const StatePanel(
            icon: 'triangle-alert',
            title: 'الاتصال مش مضبوط في هذا الإصدار',
            body: 'إعدادات ربط هذا التطبيق ناقصة في هذا البناء، فما نقدروش نربط حسابك بيه توا.',
          )
        else if (connection == null)
          const SakuraLoading(size: 48, minHeight: 110)
        else if (connection.connected) ...[
          _connectedLine(s, connection),
          const SizedBox(height: 13),
          if (reviewHere)
            _primaryButton(
              'مراجعة الاستيراد (${_job.reviewItems.length} عملًا)',
              onTap: () => setState(() => _reviewOpen = true),
            )
          else
            _primaryButton(
              runningHere
                  ? _job.label
                  : disconnecting
                  ? 'جارٍ قطع الربط…'
                  : 'مزامنة الآن',
              busy: busy,
              onTap: jobBusy || disconnecting
                  ? null
                  : () => _fetchReview(s, connectFirst: false),
            ),
          const SizedBox(height: 10),
          _secondaryButton(
            'قطع الربط',
            onTap: busy || jobBusy ? null : () => _disconnect(s),
          ),
        ] else ...[
          if (s.googleTitle != null) ...[
            _googleGuide(s),
            const SizedBox(height: 13),
          ],
          _field(s.loginHint, controller: _logins[s.id]!, enabled: !busy),
          const SizedBox(height: 10),
          _field(
            'كلمة المرور',
            controller: _passwords[s.id]!,
            password: true,
            enabled: !busy,
          ),
          const SizedBox(height: 13),
          _primaryButton(
            runningHere ? _job.label : 'ربط الحساب واستيراد التقدم',
            busy: runningHere,
            onTap: jobBusy ? null : () => _fetchReview(s, connectFirst: true),
          ),
        ],
        if (runningHere) ...[
          const SizedBox(height: 12),
          Text(
            'تقدر تطلع من الصفحة وتستخدم التطبيق، والعملية تكمل في الخلفية.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 12.5,
              height: 1.7,
              fontWeight: FontWeight.w600,
              color: AnivioColour.muted,
            ),
          ),
        ],
        if (error != null) ...[
          const SizedBox(height: 12),
          Text(
            error,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13,
              height: 1.75,
              fontWeight: FontWeight.w700,
              color: AnivioColour.accent2,
            ),
          ),
        ],
        if (result != null) ...[
          const SizedBox(height: 12),
          Text(
            result,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13,
              height: 1.75,
              fontWeight: FontWeight.w700,
              color: AnivioColour.muted,
            ),
          ),
        ],
      ],
    );
  }

  /// The Google-linked account guide: honest about why there is no
  /// Google button, exact about the route that works, in the card's
  /// own panel style. Numbered steps, no invented shortcuts.
  Widget _googleGuide(_Service s) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: rdPanel2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: rdSurfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.googleTitle!,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14,
              fontWeight: FontWeight.w900,
              height: 1.6,
              color: _headInk,
            ),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < s.googleSteps.length; i++) ...[
            if (i > 0) const SizedBox(height: 7),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AnivioColour.accent,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      height: 1,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    s.googleSteps[i],
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      height: 1.75,
                      color: AnivioColour.muted,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _connectedLine(_Service s, ImportConnection connection) {
    final last = connection.lastImportAt;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: rdPanel2,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: rdSurfaceBorder),
      ),
      child: Row(
        children: [
          AnivioIcon('circle-check', size: 20, color: AnivioColour.ok),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'مرتبط${connection.displayName == null ? '' : ' بـ ${connection.displayName}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: _headInk,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  last == null
                      ? 'لسا ما صارش استيراد'
                      : 'آخر استيراد ${relativeTimeAr(last)}'
                            '${connection.lastImportTitles == null ? '' : ' · استُورد ${connection.lastImportTitles} عملًا (${connection.lastImportEpisodes ?? 0} حلقة)'}',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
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

  /// .field: a 50px flat field at radius 16.
  Widget _field(
    String hint, {
    required TextEditingController controller,
    bool password = false,
    bool enabled = true,
  }) {
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_btn),
        border: Border.all(color: _surfaceBorder),
      ),
      child: TextField(
        controller: controller,
        enabled: enabled,
        obscureText: password,
        textAlign: TextAlign.left,
        textDirection: TextDirection.ltr,
        cursorColor: AnivioColour.accent2,
        style: TextStyle(
          fontFamily: AnivioType.latinFace,
          fontSize: 14.5,
          fontWeight: FontWeight.w400,
          color: _headInk,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14.5,
            fontWeight: FontWeight.w400,
            color: AnivioColour.faint,
          ),
          isDense: true,
          // Full-height tap area: the whole field focuses.
          contentPadding: const EdgeInsets.symmetric(vertical: 15),
          border: InputBorder.none,
        ),
      ),
    );
  }

  /// .btn.primary: the flat crimson connect button.
  Widget _primaryButton(
    String label, {
    VoidCallback? onTap,
    bool busy = false,
  }) {
    return AnivioPressable(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: onTap == null ? 0.65 : 1,
        child: Container(
          height: 50,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AnivioColour.accent,
            borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy) ...[
                const SakuraLoading.inline(size: 24),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 15,
                    fontWeight: FontWeight.w900,
                    color: anivioTone(0xFFFFFFFF),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _secondaryButton(String label, {VoidCallback? onTap}) {
    return AnivioPressable(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 50,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: rdPanel2,
          borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          border: Border.all(color: rdSurfaceBorder),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 15,
            fontWeight: FontWeight.w900,
            color: _headInk,
          ),
        ),
      ),
    );
  }

  // --- Review sheet: matched items, confirmed by the user before apply ---

  String _statusLabel(String? status) => switch (status) {
    'watching' || 'reading' => 'قيد المشاهدة',
    'completed' => 'مكتمل',
    'planned' => 'أشاهدها لاحقاً',
    'onhold' => 'موقوف مؤقتًا',
    'dropped' => 'متروك',
    _ => 'بدون حالة',
  };

  String _confidenceLabel(MatchedImportItem item) {
    if (item.conflict) return item.conflictNote ?? 'تعارض مع حالتك في Anivio';
    return switch (item.confidence) {
      MatchConfidence.idMatch => 'مطابقة مؤكدة',
      MatchConfidence.titleYearMatch => 'مطابقة بالاسم والسنة',
      MatchConfidence.fuzzySuggested => 'اقتراح يحتاج تأكيدك',
      MatchConfidence.manual => 'أكّدتها بنفسك',
      MatchConfidence.unmatched => 'ما لقينا العمل في Anivio',
      // Distinct from not-found: the lookup itself failed (rate
      // limit / network), so a later sync may still match it.
      MatchConfidence.lookupFailed =>
        'ما قدرنا نتحقق من العمل توا — جرّب المزامنة مرة ثانية',
    };
  }

  /// Human copy for the importers' warning codes; unknown warnings
  /// pass through as written. Raw codes never reach the user.
  List<String> _warningLines(List<String> warnings) {
    final lines = <String>[];
    var episodesUnresolved = 0;
    for (final warning in warnings) {
      if (warning.startsWith('episodes-unresolved')) {
        episodesUnresolved++;
      } else if (warning == 'titles-unavailable') {
        lines.add('ما قدرنا نجيب أسماء بعض الأعمال من الحساب.');
      } else if (warning == 'backup-empty') {
        lines.add('النسخة الاحتياطية ما فيهاش أعمال.');
      } else if (warning.startsWith('backup-rows-skipped')) {
        lines.add(
          'تخطّينا بعض الصفوف اللي ما قدرنا نقراها من النسخة الاحتياطية.',
        );
      } else if (!lines.contains(warning)) {
        lines.add(warning);
      }
    }
    if (episodesUnresolved > 0) {
      lines.add(
        'بعض الأعمال ($episodesUnresolved) ما قدرنا نحدد حلقاتها المشاهدة، '
        'فبينستورد بدون حلقات.',
      );
    }
    return lines;
  }

  String? _noteLabel(String? note) => switch (note) {
    null => null,
    'episodes-unresolved' => 'ما قدرنا نحدد الحلقات المشاهدة لهذا العمل',
    _ => note,
  };

  /// One-line honest summary of the review: what will import, what
  /// needs the user's eye, what was not found, and what could not
  /// even be checked.
  String _reviewSummary(List<MatchedImportItem> items) {
    final ready = items.where((i) => i.confirmed).length;
    final suggested = items
        .where((i) => i.confidence == MatchConfidence.fuzzySuggested)
        .length;
    final missing = items
        .where((i) => i.confidence == MatchConfidence.unmatched)
        .length;
    final failed = items
        .where((i) => i.confidence == MatchConfidence.lookupFailed)
        .length;
    return [
      'جاهز للاستيراد $ready',
      if (suggested > 0) 'يحتاج تأكيدك $suggested',
      if (missing > 0) 'ما لقينا $missing',
      if (failed > 0) 'تعذّر التحقق من $failed',
    ].join(' · ');
  }

  Widget _reviewSheet() {
    final s = _services.firstWhere((s) => _job.isFor(s.provider));
    final items = _job.reviewItems;
    final applying = _job.phase == ImportJobPhase.applying;
    final confirmed = items.where((i) => i.confirmed).length;
    final warnings = _warningLines(_job.warnings);
    final media = MediaQuery.of(context);
    // The sheet hides the capsule bar + Mia while open
    // (AnivioSheetChromeGate), so the sticky footer only clears the
    // home indicator; import/cancel stay reachable however long
    // the list is.
    final capsuleClearance = 16 + media.padding.bottom;
    // Taller than the old 680 cap: the sticky footer takes room,
    // and the list still needs space to show several works at once.
    final sheetHeight = media.size.height * 0.92 > 880
        ? 880.0
        : media.size.height * 0.92;
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: () => setState(() => _reviewOpen = false),
        scrimColor: anivioTone(0x9E000000),
        child: Container(
          height: sheetHeight,
          decoration: BoxDecoration(
            color: anivioTone(0xF018181E),
            border: Border(top: BorderSide(color: anivioTone(0x1AFFFFFF))),
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 42,
                        height: 5,
                        decoration: BoxDecoration(
                          color: anivioTone(0x38FFFFFF),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'مراجعة الاستيراد من ${s.arabic}',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s18,
                        fontWeight: FontWeight.w900,
                        color: _headInk,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'راجع الأعمال وفعّل اللي تبي تستورده. الاستيراد ما يمسحش تقدمك الحالي في Anivio، ومواضع الإيقاف داخل الحلقة ما تنتقلش.',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 13.5,
                        height: 1.75,
                        color: AnivioColour.muted,
                      ),
                    ),
                    if (items.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _reviewSummary(items),
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 12.5,
                          height: 1.7,
                          fontWeight: FontWeight.w800,
                          color: AnivioColour.accent2,
                        ),
                      ),
                    ],
                    if (_job.error != null && _job.reviewPending) ...[
                      const SizedBox(height: 8),
                      Text(
                        _job.error!,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 13,
                          height: 1.7,
                          fontWeight: FontWeight.w700,
                          color: AnivioColour.accent2,
                        ),
                      ),
                    ],
                    for (final warning in warnings) ...[
                      const SizedBox(height: 8),
                      Text(
                        warning,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 13,
                          height: 1.7,
                          fontWeight: FontWeight.w700,
                          color: AnivioColour.accent2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.fromLTRB(20, 14, 20, 0),
                        child: StatePanel(
                          icon: 'library',
                          title: 'لا أعمال للاستيراد',
                          body: 'حسابك ما رجّع أعمالًا نقدر نستوردها توا.',
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                        itemCount: items.length,
                        itemBuilder: (context, i) => _reviewRow(i, items[i]),
                      ),
              ),
              // Sticky footer: pinned under the list (which
              // scrolls above it); the capsule bar is hidden
              // while the sheet is open, so import/cancel are
              // always reachable and no row toggle hides
              // beneath them.
              Container(
                padding: EdgeInsets.fromLTRB(20, 12, 20, capsuleClearance),
                decoration: BoxDecoration(
                  color: anivioTone(0xF018181E),
                  border: Border(
                    top: BorderSide(color: anivioTone(0x1AFFFFFF)),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _primaryButton(
                      applying ? 'جارٍ الاستيراد…' : 'استيراد $confirmed عملًا',
                      busy: applying,
                      onTap: applying || confirmed == 0 ? null : _applyReview,
                    ),
                    const SizedBox(height: 10),
                    _secondaryButton(
                      'إلغاء',
                      onTap: applying
                          ? null
                          : () {
                              _job.discardReview();
                              setState(() => _reviewOpen = false);
                            },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _reviewRow(int index, MatchedImportItem item) {
    final imported = item.imported;
    final matched = item.media ?? item.suggestedMedia;
    final applicable = !item.conflict && matched != null;
    final meta = [
      if (imported.watchedEpisodes.isNotEmpty)
        '${imported.watchedEpisodes.length} حلقة مشاهدة',
      _statusLabel(imported.listStatus),
      if (imported.favorite) 'مفضلة',
    ].join(' · ');
    return Container(
      key: ValueKey('import-review-${imported.sourceId}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: _surface,
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _surfaceBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: SizedBox(
              width: 44,
              height: 66,
              child: CoverImage(
                matched?.cover ?? imported.cover,
                decodeWidth: 120,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  imported.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                    color: _headInk,
                  ),
                ),
                if (matched != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    matched.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontFamily: AnivioType.latinFace,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AnivioColour.muted,
                    ),
                  ),
                ],
                const SizedBox(height: 3),
                Text(
                  meta,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AnivioColour.muted,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  _confidenceLabel(item),
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 12.5,
                    height: 1.6,
                    fontWeight: FontWeight.w800,
                    color: applicable
                        ? AnivioColour.accent2
                        : AnivioColour.faint,
                  ),
                ),
                if (_noteLabel(imported.note) != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    _noteLabel(imported.note)!,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 12.5,
                      height: 1.6,
                      color: AnivioColour.faint,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Opacity(
            opacity: applicable ? 1 : 0.35,
            child: AnivioPressable(
              onTap: applicable
                  ? () => _toggleReviewItem(index, !item.confirmed)
                  : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 51,
                height: 31,
                decoration: BoxDecoration(
                  color: item.confirmed
                      ? AnivioColour.accent
                      : anivioTone(0x57787880),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: AnimatedAlign(
                    duration: const Duration(milliseconds: 200),
                    alignment: item.confirmed
                        ? AlignmentDirectional.centerEnd
                        : AlignmentDirectional.centerStart,
                    child: Container(
                      width: 27,
                      height: 27,
                      decoration: BoxDecoration(
                        color: anivioTone(0xFFFFFFFF),
                        shape: BoxShape.circle,
                        border: Border.all(color: anivioKnobRim),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// .cont-manga: the crimson-tinted card that closes the screen.
  Widget _closing() {
    return Container(
      margin: const EdgeInsets.only(top: 18),
      padding: const EdgeInsets.all(17),
      decoration: BoxDecoration(
        color: _closingFill,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _closingLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'تقدمك هنا يتحدث تلقائيًا',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: _headInk,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            'كل ما تشاهد حلقة هنا، يتحدث تقدمك تلقائيًا. ولو شاهدت في تطبيق '
            'مرتبط، اضغط «مزامنة الآن» وبنجيب تقدمك الجديد للمراجعة.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              fontWeight: FontWeight.w400,
              height: 1.75,
              color: _noteInk,
            ),
          ),
        ],
      ),
    );
  }
}
