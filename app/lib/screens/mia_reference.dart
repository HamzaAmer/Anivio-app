// Mia (ميا) — Anivio's specialized assistant screen.
//
// Per the approved Mia preview: full-screen chat, back button, bottom
// writing bar, no capsule bar inside (the shell hides its chrome on
// this route), friendly concise Arabic, English work titles, no
// provider/source names anywhere. Replies, work cards, actions and
// the spoiler-guard state all come from the backend (/ai/chat); the
// model key never reaches the app.
//
// Spoiler states in UI: protected (cap chip on the answer), ask-first
// (no recorded progress → «وين وصلت؟» card, then the question is
// re-asked with that progress), per-answer reveal (warning sheet →
// confirmed reveal for that answer only), guest (limited mode banner
// + login action from the backend).
//
// Write actions: confirmation sheet first, then the backend confirm
// endpoint; the change is also applied locally (library/progress are
// on-device first) with an undo button. Opening/search need no
// confirmation (decision §22.12).
import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show InputBorder, InputDecoration, Material, TextField, TextInputAction;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../data/app_state.dart'
    show
        authGateway,
        lastEpisode,
        miaRepo,
        recordProgress,
        restoreLastEpisode,
        supabase,
        syncRepo;
import '../data/auth_gateway.dart';
import '../data/history_store.dart' show historyStore;
import '../data/reading_progress.dart' show readingProgress;
import '../data/mia_preferences.dart';
import '../data/prefs.dart' show Prefs;
import '../data/mia_conversation_store.dart';
import '../data/mia_repository.dart';
import '../data/models.dart' show Media;
import '../data/my_list.dart';
import '../design/anivio_icons.dart';
import '../design/mia_character.dart';
import '../design/mia_writing.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_text_direction.dart';
import '../design/sakura_loading.dart';
import '../glass/app_glass.dart' show liquidGlassN;
import 'nav_args.dart';

class _Msg {
  _Msg(
    this.text, {
    this.mine = false,
    this.error = false,
    this.reply,
    this.retryText,
    this.animate = false,
  });
  final String text;
  final bool mine;
  final bool error;

  /// The structured backend reply behind a Mia bubble (cards/actions).
  final MiaReply? reply;

  /// Original question, for the retry button on an error bubble.
  final String? retryText;

  /// Newest reply only: Mia writes it word by word (Sumi-e).
  /// Cleared when the writing finishes, so it never replays.
  bool animate;

  /// Writing progress (0..1) for resume after scrolling away.
  double writingProgress = 0;
}

/// One archived conversation for the history drawer, persisted
/// local-first and synced to Supabase when signed in.
class _PastConversation {
  const _PastConversation({
    required this.messages,
    required this.conversationId,
    required this.context,
    required this.cap,
    required this.capMedium,
  });
  final List<_Msg> messages;
  final String? conversationId;
  final MiaScreenContext? context;
  final num? cap;
  final String? capMedium;

  String get title {
    for (final m in messages) {
      if (m.mine) return m.text;
    }
    return 'محادثة مع ميا';
  }

  String get snippet {
    for (final m in messages.reversed) {
      if (!m.mine) return m.text;
    }
    return '';
  }
}

/// Empty-state suggestions, verbatim from the approved preview,
/// all six, with its own glyphs.
const List<(String, String)> _suggs = [
  ('mia-clock', 'لخّص لي وين وقفت'),
  ('mia-spark-single', 'رشّح لي حسب ذوقي'),
  ('mia-shield', 'اشرح لي شخصية بلا حرق'),
  ('mia-book', 'أكمل المانغا من وين وقف الأنمي'),
  ('mia-moon', 'شن نشاهد الليلة حسب وقتي؟'),
  ('mia-warn', 'من هو العملاق المدرع في Attack on Titan؟'),
];

// Preview tokens (Anivio_Mia_Preview.html :root), resolved through the
// palette so the light appearance keeps its approved counterparts.
Color get _panel => AnivioColour.panel; // #101013
Color get _panel2 => AnivioColour.panel2; // #17171C
Color get _line => AnivioColour.line; // #232329
const Color _warn = Color(0xFFF59E0B); // --warn
const Color _dangerInk = Color(0xFFFDA4AF);

TextStyle _ar(double size, FontWeight weight, Color color, {double? height}) =>
    TextStyle(
      fontFamily: AnivioType.arabicFace,
      fontSize: size,
      fontWeight: weight,
      height: height,
      color: color,
    );

class ReferenceMiaScreen extends StatefulWidget {
  const ReferenceMiaScreen({
    super.key,
    this.onBack,
    this.onOpenDetails,
    this.onOpenLogin,
    this.repo,
    this.auth,
    this.voiceInput,
  });

  final VoidCallback? onBack;
  final OpenDetails? onOpenDetails;
  final VoidCallback? onOpenLogin;

  /// Test seams. Null uses the live repository/gateway and the real
  /// on-device recogniser.
  final MiaRepository? repo;
  final AuthGateway? auth;
  final Future<String?> Function()? voiceInput;

  @override
  State<ReferenceMiaScreen> createState() => _ReferenceMiaScreenState();
}

class _ReferenceMiaScreenState extends State<ReferenceMiaScreen> {
  final TextEditingController _draft = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final stt.SpeechToText _speech = stt.SpeechToText();
  static const MethodChannel _voiceChannel = MethodChannel('anivio/voice');

  List<_Msg> _messages = const [];
  String? _conversationId;
  bool _busy = false;

  /// Questions sent while a reply is in flight: queued, never
  /// silently erased. Drained one at a time as replies land.
  final List<
    ({
      String text,
      MiaReveal? reveal,
      List<MiaProgress>? progressOverride,
      bool echo,
      int gen,
      String convKey,
      String? conversationId,
      MiaScreenContext? context,
    })
  >
  _queue = [];
  static const int _maxQueued = 3;

  /// Bumped on every conversation switch, so a reply that lands
  /// after the user moved on is delivered to its own conversation
  /// instead of mixing into the one now on screen.
  int _convGen = 0;
  bool _listening = false;
  String? _voiceNote;

  /// Last work discussed (card or library match), for story context
  /// and the ask-first / reveal flows.
  MiaScreenContext? _context;
  String? _lastQuestion;

  /// Pending sheets: reveal warning, write confirmation, ask-progress.
  MiaReveal? _pendingReveal;
  String? _pendingRevealQuestion;
  MiaAction? _pendingWrite;
  MiaCard? _pendingWriteCard;
  bool _askProgressOpen = false;
  final TextEditingController _progressDraft = TextEditingController();

  /// Undo of the last confirmed write: (undo token, local revert).
  (String?, Future<void> Function())? _undo;
  String? _undoText;

  /// Last spoiler cap the backend reported, for the context bar.
  num? _cap;
  String? _capMedium;

  /// Preview header actions: history drawer + settings sheet.
  bool _historyOpen = false;
  bool _settingsOpen = false;

  /// Persisted Mia settings (style / library use / reveal offer).
  /// Loaded once; _ask awaits [_settingsReady] so the first question
  /// already honours them. Spoiler protection is not among them: it
  /// stays always-on server-side for signed-in users.
  MiaSettings _settings = const MiaSettings();
  late final Future<void> _settingsReady;
  final List<_PastConversation> _past = [];
  late final MiaConversationStore _store = MiaConversationStore(supabase);
  String? _localConversationId;

  /// Preview empty-state context card: selected medium and the real
  /// chapter progress behind it (episode progress is synchronous).
  String _ctxMedium = 'anime';
  num? _ctxChapter;
  int? _ctxChapterFor;

  /// Plain toast (preview .toast without undo) + its dismiss timer.
  String? _toastText;
  Timer? _toastTimer;

  @override
  void initState() {
    super.initState();
    // Send button enables/disables with the draft (preview state).
    _draft.addListener(_onDraftChanged);
    _settingsReady = MiaSettings.load().then((s) {
      _settings = s;
      if (mounted) setState(() {});
    });
    _loadCtxChapter();
    _loadHistory();
  }

  /// Applies + persists a settings change and confirms it with the
  /// toast (which renders above the sheet, so it is actually seen).
  void _updateSettings(MiaSettings next, String toast) {
    setState(() => _settings = next);
    next.save();
    _showToast(toast);
  }

  void _onDraftChanged() {
    if (mounted) setState(() {});
  }

  MiaRepository get _repo => widget.repo ?? miaRepo;
  bool get _guest => !_repo.signedIn;

  @override
  void dispose() {
    _draft.removeListener(_onDraftChanged);
    _draft.dispose();
    _progressDraft.dispose();
    _scroll.dispose();
    _toastTimer?.cancel();
    _speech.stop();
    super.dispose();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToEndNow(0));
  }

  /// Same 240ms ease to the bottom as before. With the lazy list the
  /// full extent is an estimate until the last items build, so if the
  /// animation lands short of the (now real) bottom it eases the
  /// remaining distance — bounded, and only while still short.
  void _scrollToEndNow(int attempt) {
    if (!mounted || !_scroll.hasClients) return;
    final target = _scroll.position.maxScrollExtent;
    _scroll
        .animateTo(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        )
        .then((_) {
          if (!mounted || !_scroll.hasClients || attempt >= 3) return;
          if (_scroll.position.maxScrollExtent - _scroll.position.pixels > 1) {
            _scrollToEndNow(attempt + 1);
          }
        });
  }

  /// A library title named in the message becomes the story context,
  /// so the backend guard knows which work (and medium) to cap.
  /// With library use off, no library matching happens — only the
  /// work already under discussion stays as context.
  MiaScreenContext? _contextFor(String text) {
    if (!_settings.useLibrary) return _context;
    // Exact whole-phrase title match, longest title wins: a
    // substring hit inside another word must not hijack the
    // spoiler cap onto the wrong work.
    ListEntry? best;
    for (final e in myList.entries) {
      // Backend context keys on AniList ids; a synthetic/Jikan
      // negative entry cannot cap spoilers server-side.
      if (e.id > 0 &&
          miaTitleMentioned(text, e.title) &&
          (best == null || e.title.length > best.title.length)) {
        best = e;
      }
    }
    if (best != null) {
      return MiaScreenContext(
        workId: '${best.id}',
        medium: best.medium,
        titleEn: best.title,
      );
    }
    return _context;
  }

  /// A question Mia answers locally and honestly, without a server
  /// round-trip (taste with no library signal, reveal while it is
  /// switched off or as guest). The user bubble keeps their words.
  void _localExchange(String text, String replyAr, {bool echo = true}) {
    setState(() {
      _messages = [
        ..._messages,
        if (echo) _Msg(text, mine: true),
        _Msg(replyAr, animate: true),
      ];
    });
    _persistCurrent();
    _scrollToEnd();
  }

  /// Drops cards (and their actions) already in the library from a
  /// taste reply, saying so when anything was dropped — recommending
  /// what the user already has is not a recommendation.
  MiaReply _withoutLibraryCards(MiaReply reply) {
    final inLibrary = {for (final e in myList.entries) '${e.id}'};
    final cards = [
      for (final c in reply.cards)
        if (!inLibrary.contains(c.workId)) c,
    ];
    if (cards.length == reply.cards.length) return reply;
    final actions = [
      for (final a in reply.actions)
        if (a.workId == null || !inLibrary.contains(a.workId)) a,
    ];
    final text = cards.isEmpty
        ? 'النتائج اللي لقيتها على ذوقك موجودة في مكتبتك أصلاً، فما عنديش ترشيح جديد منها توا. قولّي نوع ثاني تحبه، زي دراما أو غموض، ونرشح لك منه.'
        : '${reply.text}\n\nوشلت منها اللي موجود في مكتبتك أصلاً.';
    return MiaReply(
      conversationId: reply.conversationId,
      text: text,
      cards: cards,
      actions: actions,
      spoiler: reply.spoiler,
      needsConfirmation: reply.needsConfirmation,
      guest: reply.guest,
    );
  }

  /// Deliver [msgs] to the conversation identified by [convKey]
  /// (which is no longer on screen): append to its history entry
  /// and persist it there. The visible conversation is untouched.
  void _deliverToPast(
    String convKey,
    List<_Msg> msgs, {
    String? serverId,
    MiaScreenContext? context,
    num? cap,
    String? capMedium,
  }) {
    final at = _past.indexWhere(
      (p) => p.conversationId == convKey || p.conversationId == serverId,
    );
    final base = at >= 0 ? _past[at] : null;
    final id = serverId ?? base?.conversationId ?? convKey;
    final merged = _PastConversation(
      messages: [...?base?.messages, ...msgs],
      conversationId: id,
      context: context ?? base?.context,
      cap: cap ?? base?.cap,
      capMedium: capMedium ?? base?.capMedium,
    );
    if (at >= 0) _past.removeAt(at);
    _past.insert(0, merged);
    unawaited(
      _store.save(
        MiaStoredConversation(
          id: id,
          messages: [
            for (final m in merged.messages)
              MiaStoredMessage(
                text: m.text,
                mine: m.mine,
                error: m.error,
                reply: m.reply,
              ),
          ],
          updatedAt: DateTime.now(),
          context: merged.context,
          cap: merged.cap,
          capMedium: merged.capMedium,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  /// Returns false only when the question was NOT accepted (empty,
  /// or the queue is full) — the composer then keeps the text
  /// instead of clearing it into the void.
  Future<bool> _ask(
    String q, {
    MiaReveal? reveal,
    List<MiaProgress>? progressOverride,
    bool echo = true,
    int? targetGen,
    String? targetConvKey,
    String? targetConversationId,
    MiaScreenContext? targetContext,
    bool hasTarget = false,
  }) async {
    final text = q.trim();
    if (text.isEmpty) return false;
    if (_busy) {
      if (_queue.length >= _maxQueued) {
        _showToast('عندك أسئلة في الانتظار، استنى رد ميا أولاً');
        return false;
      }
      _queue.add((
        text: text,
        reveal: reveal,
        progressOverride: progressOverride,
        echo: echo,
        // Bound to the conversation it was typed in: if the user
        // switches meanwhile, it still asks (and answers) there.
        gen: targetGen ?? _convGen,
        convKey: targetConvKey ?? _currentId,
        conversationId: hasTarget ? targetConversationId : _conversationId,
        context: hasTarget ? targetContext : _context,
      ));
      _showToast('انحط سؤالك في الانتظار، ميا بترد عليه بعد هذا');
      return true;
    }
    _busy = true;
    final gen = targetGen ?? _convGen;
    final convKey = targetConvKey ?? _currentId;
    final startConversationId = hasTarget
        ? targetConversationId
        : _conversationId;
    var echoed = false;
    bool isCurrent() => gen == _convGen;
    void localAnswer(String replyAr) {
      if (isCurrent()) {
        _localExchange(text, replyAr, echo: echo);
      } else {
        _deliverToPast(convKey, [
          if (echo) _Msg(text, mine: true),
          _Msg(replyAr),
        ]);
      }
      echoed = true;
    }

    try {
      await _settingsReady;
      if (!mounted) return true;
      _lastQuestion = text;

      // «رشّح لي حسب ذوقي»: the phrase alone carries no genre, so the
      // backend discovery parser cannot fire and title search returns
      // junk. Ground it in the real library instead: top genres from
      // myList become a discoverable request, while the bubble keeps
      // the user's words. No library signal → honest ask, no
      // fabricated taste.
      var sentText = text;
      String? intentOverride;
      var taste = false;
      MiaTastePlan? tastePlan;
      if (reveal == null && miaIsTasteRequest(text)) {
        taste = true;
        if (!_settings.useLibrary) {
          localAnswer(
            'استخدام المكتبة والتقدم مقفول في إعداداتي، فما نقدرش نرشح حسب ذوقك. فعّله من إعدادات ميا، أو قولّي نوع تحبه زي أكشن أو دراما ونرشح لك منه.',
          );
          return true;
        }
        // Library first; the first-run genre picks are the
        // fallback signal for a fresh account.
        final plan =
            miaTastePlan(myList.entries) ??
            miaFavoriteGenrePlan(Prefs.favoriteGenres);
        if (plan == null) {
          localAnswer(
            myList.count == 0
                ? 'مكتبتك فاضية توا، فما عنديش ذوق نقيس عليه. ضيف أعمال تحبها لمكتبتك ونرشح لك حسبها، أو قولّي نوع تحبه زي أكشن أو دراما ونرشح لك منه طول.'
                : 'أعمال مكتبتك ما عندهاش أنواع مسجلة عندي توا، فما نقدرش نستنتج ذوقك منها. قولّي نوع تحبه زي أكشن أو دراما ونرشح لك منه.',
          );
          return true;
        }
        tastePlan = plan;
        sentText = plan.sentMessage;
        intentOverride = 'search';
        // Genre words are the whole signal; no progress snapshot rides.
        progressOverride = const [];
      }

      final context = taste
          ? null
          : (hasTarget && !isCurrent() ? targetContext : _contextFor(text));

      // Reveal requests: guest and reveal-off are answered honestly
      // on the spot and never sent; otherwise the warning sheet
      // confirms first — never sent straight through (per-answer,
      // decision §22.9). Protection itself stays always-on.
      if (miaAsksReveal(text) && reveal == null) {
        if (_guest) {
          localAnswer(
            'كشف الحرق وحمايته يحتاجوا حساب، لأنهم يعتمدوا على تقدمك المسجل. سجّل دخولك ونكملوا من وين وقفت.',
          );
          return true;
        }
        if (!_settings.allowReveal) {
          localAnswer(
            'كشف الحرق مقفول في إعداداتي، فما نعرضش الكشف ولا نكشف أي إجابة. لو تبي تسمح بيه لإجابة واحدة بعد تحذير وتأكيد، فعّله من إعدادات ميا.',
          );
          return true;
        }
        final upTo = miaRevealUpTo(text);
        if (context != null && upTo != null && upTo > 0 && isCurrent()) {
          setState(() {
            if (echo) _messages = [..._messages, _Msg(text, mine: true)];
            _pendingReveal = MiaReveal(
              workId: context.workId,
              medium: context.medium,
              upTo: upTo,
            );
            _pendingRevealQuestion = text;
          });
          _scrollToEnd();
          return true;
        }
      }
      if (reveal != null && !_settings.allowReveal) {
        localAnswer('كشف الحرق مقفول في إعداداتي، فما نكشفش الإجابة هذي.');
        return true;
      }

      if (isCurrent()) {
        setState(() {
          if (echo) _messages = [..._messages, _Msg(text, mine: true)];
          _voiceNote = null;
        });
        echoed = true;
        _scrollToEnd();
      }
      Future<MiaReply> send(String message) => _repo.chat(
        message,
        conversationId: startConversationId,
        intent: intentOverride,
        screenContext: context,
        reveal: reveal,
        // Library use off: no snapshot is sent. An explicit override
        // (progress the user just stated for one answer) still rides.
        progressOverride:
            progressOverride ??
            (_settings.useLibrary ? null : const <MiaProgress>[]),
        style: _settings.style,
        useLibrary: _settings.useLibrary,
        allowReveal: _settings.allowReveal,
      );
      var reply = await send(sentText);
      if (!mounted) return true;
      if (taste) {
        reply = _withoutLibraryCards(reply);
        // Paired genres match strictly and only top cards ship, so
        // an empty result (or all already in the library) retries
        // broader — each top genre alone — before answering.
        for (final fallback in tastePlan?.fallbackMessages ?? const []) {
          if (reply.cards.isNotEmpty) break;
          if (isCurrent()) _conversationId = reply.conversationId;
          final retry = await send(fallback);
          if (!mounted) return true;
          reply = _withoutLibraryCards(retry);
        }
      }
      final replyContext = reply.cards.isNotEmpty
          ? MiaScreenContext(
              workId: reply.cards.first.workId,
              medium: reply.cards.first.medium,
              titleEn: reply.cards.first.titleEn,
            )
          : context;
      if (!isCurrent()) {
        _deliverToPast(
          convKey,
          [
            if (echo && !echoed) _Msg(text, mine: true),
            _Msg(reply.text, reply: reply),
          ],
          serverId: reply.conversationId,
          context: replyContext,
          cap: reply.spoiler.cap,
          capMedium: reply.spoiler.medium ?? context?.medium,
        );
        return true;
      }
      _conversationId = reply.conversationId;
      if (replyContext != null) _context = replyContext;
      setState(() {
        if (reply.spoiler.cap != null) {
          _cap = reply.spoiler.cap;
          _capMedium = reply.spoiler.medium ?? context?.medium;
        }
        _messages = [
          ..._messages,
          _Msg(reply.text, reply: reply, animate: true),
        ];
        if (reply.spoiler.askFirst && !_guest) _askProgressOpen = true;
      });
    } on MiaFailure catch (f) {
      if (!mounted) return true;
      final msg = _Msg(
        f.messageAr,
        error: true,
        retryText: f.retryable ? text : null,
      );
      if (isCurrent()) {
        setState(() => _messages = [..._messages, msg]);
      } else {
        _deliverToPast(convKey, [
          if (echo && !echoed) _Msg(text, mine: true),
          msg,
        ]);
      }
    } catch (_) {
      if (!mounted) return true;
      final msg = _Msg(
        'تعذّر الوصول لميا توا. حاول مرة ثانية.',
        error: true,
        retryText: text,
      );
      if (isCurrent()) {
        setState(() => _messages = [..._messages, msg]);
      } else {
        _deliverToPast(convKey, [
          if (echo && !echoed) _Msg(text, mine: true),
          msg,
        ]);
      }
    } finally {
      if (isCurrent()) _persistCurrent();
      _busy = false;
      if (mounted) setState(() {});
      if (isCurrent()) _scrollToEnd();
      // Drain the queue: the next waiting question goes out now,
      // in whichever conversation is on screen at send time.
      if (_queue.isNotEmpty && mounted) {
        final next = _queue.removeAt(0);
        unawaited(
          _ask(
            next.text,
            reveal: next.reveal,
            progressOverride: next.progressOverride,
            echo: next.echo,
            targetGen: next.gen,
            targetConvKey: next.convKey,
            targetConversationId: next.conversationId,
            targetContext: next.context,
            hasTarget: true,
          ),
        );
      }
    }
    return true;
  }

  String get _currentId =>
      _conversationId ??
      (_localConversationId ??=
          'local-${DateTime.now().microsecondsSinceEpoch}');

  MiaStoredConversation? _snapshotCurrent() {
    if (_messages.isEmpty) return null;
    return MiaStoredConversation(
      id: _currentId,
      messages: [
        for (final m in _messages)
          MiaStoredMessage(
            text: m.text,
            mine: m.mine,
            error: m.error,
            reply: m.reply,
          ),
      ],
      updatedAt: DateTime.now(),
      context: _context,
      cap: _cap,
      capMedium: _capMedium,
    );
  }

  void _persistCurrent() {
    final snap = _snapshotCurrent();
    if (snap != null) unawaited(_store.save(snap));
  }

  Future<void> _loadHistory() async {
    final saved = await _store.load();
    if (!mounted) return;
    setState(() {
      _past
        ..clear()
        ..addAll([
          for (final c in saved)
            if (c.id != _conversationId)
              _PastConversation(
                messages: [
                  for (final m in c.messages)
                    _Msg(m.text, mine: m.mine, error: m.error, reply: m.reply),
                ],
                conversationId: c.id,
                context: c.context,
                cap: c.cap,
                capMedium: c.capMedium,
              ),
        ]);
    });
  }

  void _archiveCurrent() {
    if (_messages.isEmpty) return;
    _persistCurrent();
    _past.removeWhere((p) => p.conversationId == _currentId);
    _past.insert(
      0,
      _PastConversation(
        messages: _messages,
        conversationId: _currentId,
        context: _context,
        cap: _cap,
        capMedium: _capMedium,
      ),
    );
  }

  void _newConversation() {
    _convGen++;
    _archiveCurrent();
    setState(() {
      _messages = const [];
      _conversationId = null;
      _localConversationId = null;
      _context = null;
      _undo = null;
      _undoText = null;
      _cap = null;
      _capMedium = null;
      _askProgressOpen = false;
      _pendingReveal = null;
      _pendingRevealQuestion = null;
      _pendingWrite = null;
      _pendingWriteCard = null;
      _historyOpen = false;
    });
  }

  void _restoreConversation(_PastConversation past) {
    _convGen++;
    _archiveCurrent();
    setState(() {
      _past.remove(past);
      _messages = past.messages;
      _conversationId = past.conversationId;
      _localConversationId = past.conversationId;
      _context = past.context;
      _cap = past.cap;
      _capMedium = past.capMedium;
      _historyOpen = false;
    });
    _scrollToEnd();
  }

  void _showToast(String text) {
    _toastTimer?.cancel();
    setState(() => _toastText = text);
    _toastTimer = Timer(const Duration(milliseconds: 4200), () {
      if (mounted) setState(() => _toastText = null);
    });
  }

  /// The library work behind the empty-state context card for the
  /// selected medium: current first, then on-hold/planned/completed.
  /// Manhwa is its own pool, from the entry's real country data —
  /// a manga never stands in for a manhwa (or the reverse).
  ListEntry? get _ctxEntry {
    final pool = myList.entries.where((e) => e.medium == _ctxMedium).toList();
    if (pool.isEmpty) return null;
    int rank(ListEntry e) => switch (e.status) {
      'watching' || 'reading' => 0,
      'onhold' => 1,
      'planned' => 2,
      'completed' => 3,
      _ => 4,
    };
    pool.sort((a, b) => rank(a).compareTo(rank(b)));
    return pool.first;
  }

  /// Recorded progress for the context-card work, or null when none:
  /// library membership alone never implies watched/read.
  num? _ctxProgress(ListEntry entry) {
    if (!entry.manga) {
      // Completed episodes only: the resume pointer (half-watched
      // episode, or next after a completion) is not progress made.
      final top = historyStore.highestWatched(entry.id);
      return top > 0 ? top : null;
    }
    return _ctxChapterFor == entry.id ? _ctxChapter : null;
  }

  void _loadCtxChapter() {
    final entry = _ctxEntry;
    if (entry == null || !entry.manga || _ctxChapterFor == entry.id) return;
    _ctxChapterFor = entry.id;
    readingProgress.load(entry.id).then((pos) {
      if (!mounted) return;
      final chapter = pos == null ? null : num.tryParse(pos.chapterNumber);
      setState(() {
        // Exact completed-chapter set first; scroll heuristic only
        // as a legacy fallback (see miaProgressSnapshot).
        _ctxChapter =
            historyStore.highestRead(entry.id) ??
            (chapter == null
                ? null
                : (pos!.scrollFraction >= 0.95 ? chapter : chapter - 1));
        if (_ctxChapter != null && _ctxChapter! <= 0) _ctxChapter = null;
      });
    });
  }

  // ------------------------------------------------------------ actions

  Future<void> _onAction(MiaAction action, MiaReply reply) async {
    switch (action.kind) {
      case 'login':
        widget.onOpenLogin?.call();
      case 'open_work' || 'open_episode' || 'open_chapter':
        final card = _cardFor(action, reply);
        if (card != null) _openCard(card);
      case 'reveal_spoiler':
        // Defence in depth: the button is not rendered in these
        // states, and a stale tap still cannot open the sheet.
        if (_guest) {
          _showToast('كشف الحرق يحتاج حساب — سجّل دخولك أولاً.');
          return;
        }
        if (!_settings.allowReveal) {
          _showToast('كشف الحرق مقفول في إعدادات ميا.');
          return;
        }
        final upTo = action.position ?? miaRevealUpTo(_lastQuestion ?? '');
        if (action.workId != null && upTo != null && upTo > 0) {
          setState(() {
            _pendingReveal = MiaReveal(
              workId: action.workId!,
              medium: action.medium ?? 'anime',
              upTo: upTo,
            );
            _pendingRevealQuestion = _lastQuestion;
          });
        }
      case 'add_to_library' || 'update_progress':
        // Confirmation sheet first, always (decision §22.12).
        setState(() {
          _pendingWrite = action;
          _pendingWriteCard = _cardFor(action, reply);
        });
    }
  }

  MiaCard? _cardFor(MiaAction action, MiaReply reply) {
    for (final c in reply.cards) {
      if (c.workId == action.workId) return c;
    }
    return reply.cards.isEmpty ? null : reply.cards.first;
  }

  void _openCard(MiaCard card) {
    widget.onOpenDetails?.call(
      DetailsArgs(
        id: card.mediaId,
        title: card.titleEn,
        manga: card.manga,
        cover: card.coverUrl,
      ),
    );
  }

  Future<void> _confirmWrite() async {
    final action = _pendingWrite;
    final card = _pendingWriteCard;
    setState(() {
      _pendingWrite = null;
      _pendingWriteCard = null;
    });
    if (action == null) return;
    String? undoToken = action.undoToken;
    try {
      if (action.confirmationToken != null) {
        final result = await _repo.confirmAction(action.confirmationToken!);
        undoToken = result.undoToken ?? undoToken;
      }
    } on MiaFailure catch (f) {
      if (mounted) {
        setState(() {
          _messages = [..._messages, _Msg(f.messageAr, error: true)];
        });
      }
      return;
    }
    // Apply locally: library/progress are on-device first, and the
    // backend executor is not live yet (confirm answers executed:
    // false) — the user must see the change they confirmed.
    final revert = await _applyWriteLocally(action, card);
    if (!mounted) return;
    setState(() {
      _undo = revert == null ? null : (undoToken, revert);
      _undoText = action.kind == 'add_to_library'
          ? 'تمام، ضفته لمكتبتك'
          : 'تمام، حدّثت تقدمك';
      if (revert == null) {
        _messages = [..._messages, _Msg(_undoText!)];
        _undoText = null;
      }
    });
    _scrollToEnd();
  }

  Future<Future<void> Function()?> _applyWriteLocally(
    MiaAction action,
    MiaCard? card,
  ) async {
    final id = int.tryParse(action.workId ?? card?.workId ?? '');
    if (id == null) return null;
    final manga = (action.medium ?? card?.medium ?? 'anime') != 'anime';
    final title = card?.titleEn ?? myList.of(id)?.title ?? '';
    final cover = card?.coverUrl ?? myList.of(id)?.cover ?? '';
    if (action.kind == 'add_to_library') {
      final before = myList.of(id);
      await myList.set(
        ListEntry(
          id: id,
          manga: manga,
          manhwa:
              (action.medium ?? card?.medium) == 'manhwa' ||
              (before?.manhwa ?? false),
          title: title,
          cover: cover,
          status: before?.status ?? 'planned',
          genres: before?.genres ?? const [],
          totalUnits: before?.totalUnits,
        ),
      );
      return () async {
        if (before == null) {
          await myList.remove(id);
        } else {
          await myList.set(before);
        }
      };
    }
    if (action.kind == 'update_progress' && action.position != null) {
      final before = myList.of(id);
      final position = action.position!;
      // Capture everything recordProgress is about to touch, so
      // undo cancels the write itself — the dated event, the
      // watched/read mark, the resume pointer and the synced
      // progress row — not just the library entry.
      final wasMarked = manga
          ? historyStore.isRead(id, position)
          : historyStore.isWatched(id, position.toInt());
      final prevHighest = manga
          ? historyStore.highestRead(id)
          : historyStore.highestWatched(id);
      final prevPointer = lastEpisode.value[id];
      await recordProgress(
        Media(
          title,
          cover,
          id: id,
          manga: manga,
          country: (action.medium ?? card?.medium) == 'manhwa' ? 'KR' : null,
        ),
        manga: manga,
        position: '$position',
        // The user confirmed this progress themselves: mark exactly
        // this unit completed, never the following ones.
        completed: true,
      );
      return () async {
        if (!wasMarked) {
          if (manga) {
            await historyStore.setRead(id, position, false);
          } else {
            await historyStore.setWatched(id, position.toInt(), false);
          }
        }
        if (!manga) await restoreLastEpisode(id, prevPointer);
        if (before == null) {
          await myList.remove(id);
        } else {
          await myList.set(before);
        }
        // Synced progress back to what it was: the previous
        // highest completed unit, or no row at all.
        if (syncRepo.available) {
          try {
            final kind = manga ? 'chapter' : 'episode';
            if (prevHighest == null || prevHighest == 0) {
              await syncRepo.removeProgress(id, kind);
            } else {
              await syncRepo.saveProgress(id, kind, '$prevHighest');
            }
          } catch (_) {}
        }
      };
    }
    return null;
  }

  Future<void> _undoWrite() async {
    final undo = _undo;
    if (undo == null) return;
    setState(() {
      _undo = null;
      _undoText = null;
    });
    try {
      if (undo.$1 != null) await _repo.confirmAction(undo.$1!);
    } catch (_) {
      // Local revert still runs; the server token simply expires.
    }
    await undo.$2();
    if (mounted) {
      setState(() {
        _messages = [..._messages, _Msg('تمام، تراجعت عن الإجراء.')];
      });
      _scrollToEnd();
    }
  }

  // -------------------------------------------------------------- voice

  /// Android always answers no, without asking the native side:
  /// speech_to_text cannot fail closed at recogniser creation there
  /// (the default recogniser may send audio to a network service),
  /// so the mic stays closed and RECORD_AUDIO is not declared.
  /// iOS answers from SFSpeechRecognizer.supportsOnDeviceRecognition.
  Future<bool> _onDeviceVoiceAvailable() async {
    if (defaultTargetPlatform == TargetPlatform.android) return false;
    try {
      final answer = await _voiceChannel.invokeMethod<bool>(
        'onDeviceAvailable',
      );
      return answer ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _toggleMic() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    if (widget.voiceInput != null) {
      setState(() => _listening = true);
      final words = await widget.voiceInput!();
      if (!mounted) return;
      setState(() => _listening = false);
      if (words != null && words.trim().isNotEmpty) _ask(words);
      return;
    }
    // On-device recognition only: audio never leaves the phone.
    final local = await _onDeviceVoiceAvailable();
    if (!mounted) return;
    if (!local) {
      // Same honest state as search: on Android the mic is stopped
      // in this version (on-device recognition cannot be guaranteed
      // there — see _onDeviceVoiceAvailable), not merely "missing"
      // on this device. Nothing was initialised, no audio captured.
      setState(
        () => _voiceNote = defaultTargetPlatform == TargetPlatform.android
            ? 'التعرّف الصوتي على الجهاز متوقف على أندرويد في هذا الإصدار، فما بنفتح المايك — الصوت ما يطلع من جهازك.'
            : 'التعرّف الصوتي على الجهاز غير متاح، فما بنفتح المايك — الصوت ما يطلع من جهازك.',
      );
      return;
    }
    try {
      final ready = await _speech.initialize(
        onError: (_) {
          if (mounted) {
            setState(() {
              _listening = false;
              _voiceNote = 'ما قدر يستمع. جرّب مرة ثانية أو اكتب سؤالك.';
            });
          }
        },
      );
      if (!mounted) return;
      if (!ready) {
        setState(() => _voiceNote = 'التعرّف الصوتي غير متاح على هذا الجهاز.');
        return;
      }
      var locale = 'ar_SA';
      try {
        final locales = await _speech.locales();
        for (final l in locales) {
          if (l.localeId.toLowerCase().startsWith('ar')) {
            locale = l.localeId;
            break;
          }
        }
      } catch (_) {}
      setState(() {
        _listening = true;
        _voiceNote = null;
      });
      await _speech.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: locale,
          onDevice: true,
          partialResults: true,
        ),
        onResult: (r) {
          final words = r.recognizedWords.trim();
          if (r.finalResult && words.isNotEmpty) {
            _speech.stop();
            if (mounted) setState(() => _listening = false);
            _ask(words);
          }
        },
      );
    } catch (_) {
      if (mounted) {
        setState(() {
          _listening = false;
          _voiceNote = 'التعرّف الصوتي غير متاح على هذا الجهاز.';
        });
      }
    }
  }

  // ------------------------------------------------------------------ UI
  // Layout, spacing, colours, radii and type follow the approved
  // preview (anivio-mia-preview) element by element; preview weights
  // 800 map to Thmanyah 700 (the face has no 800).

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: AnivioColour.bg,
        child: Stack(
          children: [
            // No background glows: user rejected red gradient under messages (2026-12-16).
            Column(
              children: [
                _header(),
                if (_guest) _guestBanner(),
                if (_context != null && _cap != null && _messages.isNotEmpty)
                  _ctxBar(),
                Expanded(
                  // Lazy: only on-screen messages build (each Mia
                  // bubble carries her animated character), instead
                  // of the whole conversation on every frame.
                  // Same padding, order and bottom spacing per item.
                  child: ListView.builder(
                    controller: _scroll,
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
                    itemCount:
                        (_messages.isEmpty ? 1 : 0) +
                        _messages.length +
                        (_busy ? 1 : 0),
                    itemBuilder: (context, i) {
                      var index = i;
                      if (_messages.isEmpty) {
                        if (index == 0) {
                          return KeyedSubtree(
                            key: const ValueKey('miaOpening'),
                            child: _opening(),
                          );
                        }
                        index--;
                      }
                      if (index < _messages.length) {
                        final m = _messages[index];
                        // Identity key: a bubble keeps its own state
                        // (writing animation) as messages append, and
                        // a restored conversation never inherits the
                        // previous bubble's state at the same index.
                        return KeyedSubtree(key: ObjectKey(m), child: _msg(m));
                      }
                      return KeyedSubtree(
                        key: const ValueKey('miaTyping'),
                        child: _typing(),
                      );
                    },
                  ),
                ),
                if (_listening) _listenBar(),
                if (_voiceNote != null) _voiceBanner(),
                _composer(),
              ],
            ),
            if (_historyOpen) _historyDrawer(),
            if (_settingsOpen) _settingsSheet(),
            if (_pendingReveal != null) _revealSheet(),
            if (_pendingWrite != null) _writeSheet(),
            if (_askProgressOpen) _askProgressSheet(),
            // Toast last: above every sheet/drawer, so settings
            // confirmations and explanations are actually seen
            // instead of rendering underneath the sheet.
            if (_undo != null || _toastText != null) _undoToast(),
          ],
        ),
      ),
    );
  }

  /// Mia's approved new identity (anivio-mia-new-identity-preview):
  /// soft black body, crimson edges, cream face, sakura antenna —
  /// the same character in the header, greeting and every message.
  /// While a reply streams she thinks; idle otherwise.
  Widget _miaCore(double size, {bool shadow = false, bool announce = false}) {
    return MiaCharacter(
      state: _busy ? MiaCharacterState.thinking : MiaCharacterState.idle,
      size: size,
      // Beside every bubble she is decoration; only the header
      // avatar announces her, once.
      semanticLabel: announce ? 'ميا، مساعدة Anivio' : null,
    );
  }

  Widget _headerAvatar() {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        _miaCore(44, shadow: true, announce: true),
        PositionedDirectional(
          bottom: -3,
          start: -3,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: _guest ? const Color(0xFF33230A) : const Color(0xFF0D2B1E),
              shape: BoxShape.circle,
              border: Border.all(color: AnivioColour.bg, width: 1.5),
            ),
            child: Center(
              child: AnivioIcon(
                'mia-shield',
                size: 10,
                color: _guest ? _warn : AnivioColour.ok,
                strokeWidth: 2.6,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _iconBtn({
    Key? key,
    required String icon,
    required VoidCallback? onTap,
  }) {
    return AnivioPressable(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: _panel2,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _line),
        ),
        child: Center(
          child: AnivioIcon(icon, size: 19, color: AnivioColour.ink),
        ),
      ),
    );
  }

  /// Header/composer frost. The blur14 ran always, even with Liquid
  /// Glass off (the flat default everywhere else — AnivioSurface
  /// paints no blur then). These bars sit in the column over the
  /// route's opaque background, not over the scrolling messages, so
  /// blurring that uniform backdrop changed nothing visually; the
  /// translucent gradient above it is untouched. Blur therefore
  /// follows Liquid Glass, and a RepaintBoundary isolates the bar's
  /// repaint (Mia in the header, typing in the composer) either way.
  Widget _frosted(Widget child) {
    return RepaintBoundary(
      child: ValueListenableBuilder<bool>(
        valueListenable: liquidGlassN,
        child: child,
        builder: (context, glassOn, child) => glassOn
            ? ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: child,
                ),
              )
            : child!,
      ),
    );
  }

  Widget _header() {
    return _frosted(
      Container(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              _panel.withValues(alpha: 0.72),
              _panel.withValues(alpha: 0.35),
            ],
          ),
          border: Border(
            bottom: BorderSide(
              color: anivioTone(0x0FFFFFFF), // rgba(255,255,255,.06)
            ),
          ),
        ),
        child: Row(
          children: [
            if (widget.onBack != null) ...[
              _iconBtn(icon: 'chevron-right', onTap: widget.onBack),
              const SizedBox(width: 10),
            ],
            _headerAvatar(),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      // Flexible + ellipsis: at large text scales the
                      // name row is squeezed by the header actions and
                      // must shrink instead of overflowing. At normal
                      // scale nothing changes.
                      Flexible(
                        child: Text(
                          'ميا',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _ar(
                            18,
                            FontWeight.w900,
                            AnivioColour.ink,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          'Mia',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontFamily: AnivioType.latinFace,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            height: 1.15,
                            color: AnivioColour.accent2,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      AnivioIcon(
                        'mia-shield',
                        size: 13,
                        color: _guest ? _warn : AnivioColour.ok,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          _guest
                              ? 'وضع الضيف — أسئلة عامة وبحث'
                              : 'حماية الحرق مفعّلة',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _ar(
                            12,
                            FontWeight.w700,
                            _guest ? _warn : AnivioColour.ok,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            // Preview .hd-actions: new chat, history, settings, gap 7.
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _iconBtn(
                  key: const ValueKey('miaNewConversation'),
                  icon: 'mia-pen',
                  onTap: _newConversation,
                ),
                const SizedBox(width: 7),
                _iconBtn(
                  key: const ValueKey('miaHistory'),
                  icon: 'mia-history',
                  onTap: () => setState(() => _historyOpen = true),
                ),
                const SizedBox(width: 7),
                _iconBtn(
                  key: const ValueKey('miaSettings'),
                  icon: 'mia-sliders',
                  onTap: () => setState(() => _settingsOpen = true),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Guest entry point: the login button only.
  Widget _guestBanner() {
    if (widget.onOpenLogin == null) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('miaGuestBanner'),
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: _warn.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _warn.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          AnivioPressable(
            onTap: widget.onOpenLogin,
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 34),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: _panel2,
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: _line),
              ),
              child: Center(
                child: Text(
                  'تسجيل الدخول',
                  style: _ar(12.5, FontWeight.w700, AnivioColour.ink),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Preview .ctx-bar: work · medium · cap, once chatting with a
  /// backend-reported cap. Edit opens the progress sheet.
  Widget _ctxBar() {
    final medium = _capMedium ?? _context!.medium;
    final mediumAr = medium == 'anime'
        ? 'أنمي'
        : (medium == 'manga' ? 'مانغا' : 'مانهوا');
    final unit = medium == 'anime' ? 'الحلقة' : 'الفصل';
    Widget dot() => Container(
      width: 4,
      height: 4,
      decoration: BoxDecoration(
        color: AnivioColour.faint,
        shape: BoxShape.circle,
      ),
    );
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 10, 14, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: _panel2.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          AnivioIcon('mia-shield', size: 15, color: AnivioColour.accent2),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              _context!.titleEn,
              textDirection: TextDirection.ltr,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AnivioColour.ink,
              ),
            ),
          ),
          const SizedBox(width: 8),
          dot(),
          const SizedBox(width: 8),
          Text(mediumAr, style: _ar(12.5, FontWeight.w700, AnivioColour.muted)),
          const SizedBox(width: 8),
          dot(),
          const SizedBox(width: 8),
          Text(
            'حتى $unit ${_num(_cap)}',
            style: _ar(12.5, FontWeight.w700, AnivioColour.muted),
          ),
          const Spacer(),
          AnivioPressable(
            onTap: () => setState(() => _askProgressOpen = true),
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 32),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'تعديل',
                    style: _ar(12.5, FontWeight.w700, AnivioColour.accent2),
                  ),
                  const SizedBox(width: 4),
                  AnivioIcon('mia-pen', size: 13, color: AnivioColour.accent2),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _opening() {
    final name = (widget.auth ?? authGateway).cachedDisplayName?.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 8, 2, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _miaCore(58, shadow: true),
              const SizedBox(height: 12),
              Text(
                name == null || name.isEmpty
                    ? 'أهلاً، أنا ميا'
                    : 'أهلاً $name، أنا ميا',
                style: _ar(23, FontWeight.w900, AnivioColour.ink, height: 1.35),
              ),
            ],
          ),
        ),
        // Library personalization off hides the context card too.
        if (_settings.useLibrary && _ctxEntry != null) _ctxCard(_ctxEntry!),
        Padding(
          padding: const EdgeInsets.fromLTRB(2, 0, 2, 10),
          child: Text(
            'جرّب تسألني',
            style: _ar(13, FontWeight.w700, AnivioColour.faint),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (icon, label) in _suggs)
              AnivioPressable(
                onTap: () => _ask(label),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 42),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: _panel,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: _line),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnivioIcon(icon, size: 15, color: AnivioColour.accent2),
                      const SizedBox(width: 7),
                      Flexible(
                        child: Text(
                          label,
                          style: _ar(13.5, FontWeight.w700, AnivioColour.ink),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  /// Preview .seg: panel2 track, padding 3, gap 3, buttons min-38
  /// r11 13.5/800(→700), selected accent/white, icon 15 gap 6.
  Widget _seg({
    required List<(String, String?, String)> options,
    required String selected,
    required ValueChanged<String> onSelect,
    String? keyPrefix,
  }) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: _panel2,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
      ),
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) const SizedBox(width: 3),
            Expanded(
              child: AnivioPressable(
                key: keyPrefix == null
                    ? null
                    : ValueKey('$keyPrefix-${options[i].$1}'),
                onTap: () => onSelect(options[i].$1),
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 38),
                  decoration: BoxDecoration(
                    color: selected == options[i].$1
                        ? AnivioColour.accent
                        : null,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (options[i].$2 != null) ...[
                        AnivioIcon(
                          options[i].$2!,
                          size: 15,
                          color: selected == options[i].$1
                              ? const Color(0xFFFFFFFF)
                              : AnivioColour.muted,
                        ),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        options[i].$3,
                        style: _ar(
                          13.5,
                          FontWeight.w700,
                          selected == options[i].$1
                              ? const Color(0xFFFFFFFF)
                              : AnivioColour.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Preview .ctx-card (empty state): current context head + spoiler
  /// tag, medium seg, current work with real recorded progress and
  /// edit-progress, library≠watched foot note. Values are the CSS.
  Widget _ctxCard(ListEntry entry) {
    final progress = _ctxProgress(entry);
    final mediumAr = switch (_ctxMedium) {
      'manga' => 'المانغا',
      'manhwa' => 'المانهوا',
      _ => 'الأنمي',
    };
    final unit = _ctxMedium == 'anime' ? 'للحلقة' : 'للفصل';
    // A second library work with no recorded progress, for the foot
    // note (preview names Attack on Titan; here it is real or generic).
    ListEntry? noProgress;
    for (final e in myList.entries) {
      if (e.id == entry.id) continue;
      final p = e.manga ? null : _ctxProgress(e);
      if (!e.manga && p == null) {
        noProgress = e;
        break;
      }
    }
    return Container(
      key: const ValueKey('miaCtxCard'),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(AnivioShape.r_card),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              AnivioIcon('mia-shield', size: 15, color: AnivioColour.accent2),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'سياقك الحالي',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _ar(12.5, FontWeight.w700, AnivioColour.muted),
                ),
              ),
              _tag(
                icon: 'mia-shield',
                label: _guest ? 'حماية الحرق متوقفة' : 'حماية الحرق مفعّلة',
                ok: !_guest,
              ),
            ],
          ),
          const SizedBox(height: 12),
          _seg(
            options: const [
              ('anime', 'mia-tv', 'أنمي'),
              ('manga', 'mia-book', 'مانغا'),
              ('manhwa', 'mia-phone', 'مانهوا'),
            ],
            selected: _ctxMedium,
            onSelect: (m) {
              setState(() => _ctxMedium = m);
              _loadCtxChapter();
            },
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 52,
                  height: 78,
                  child: entry.cover.isEmpty
                      ? ColoredBox(
                          color: _panel2,
                          child: Center(
                            child: AnivioIcon(
                              'mia-spark-single',
                              size: 20,
                              color: AnivioColour.faint,
                            ),
                          ),
                        )
                      : CachedNetworkImage(
                          imageUrl: entry.cover,
                          fit: BoxFit.cover,
                          memCacheWidth: 156,
                          errorWidget: (_, _, _) => ColoredBox(
                            color: _panel2,
                            child: Center(
                              child: AnivioIcon(
                                'mia-spark-single',
                                size: 20,
                                color: AnivioColour.faint,
                              ),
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
                      entry.title,
                      textDirection: TextDirection.ltr,
                      textAlign: TextAlign.left,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AnivioColour.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    if (progress != null)
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: 'وصلت $unit '),
                            TextSpan(
                              text: _num(progress),
                              style: _ar(
                                13,
                                FontWeight.w700,
                                AnivioColour.accent2,
                                height: 1.6,
                              ),
                            ),
                            const TextSpan(
                              text: ' — إجاباتي تنحصر عند النقطة هذي.',
                            ),
                          ],
                        ),
                        style: _ar(
                          13,
                          FontWeight.w700,
                          AnivioColour.muted,
                          height: 1.6,
                        ),
                      )
                    else
                      Text(
                        'ما عندكش تقدم مسجل في $mediumAr لهذا العمل، فميا بتسألك وين وصلت قبل ما تجاوب.',
                        style: _ar(
                          13,
                          FontWeight.w700,
                          AnivioColour.muted,
                          height: 1.6,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              _actButton(
                'تعديل التقدم',
                icon: 'mia-pen',
                key: const ValueKey('miaCtxEdit'),
                onTap: () => setState(() {
                  _context = MiaScreenContext(
                    workId: '${entry.id}',
                    medium: _ctxMedium == 'anime' ? 'anime' : 'manga',
                    titleEn: entry.title,
                  );
                  _askProgressOpen = true;
                }),
              ),
            ],
          ),
          Container(
            margin: const EdgeInsets.only(top: 13),
            padding: const EdgeInsets.only(top: 12),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: _line)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: AnivioIcon('mia-warn', size: 15, color: _warn),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    noProgress != null
                        ? '${noProgress.title} في مكتبتك، بس بدون تقدم مسجل — الإضافة للمكتبة ما تعنيش إنك شاهدته، فلو سألت عنه بنسألك وين وصلت أولاً.'
                        : 'الإضافة للمكتبة ما تعنيش إنك شاهدت العمل — لو سألت عن عمل بدون تقدم مسجل بنسألك وين وصلت أولاً.',
                    style: _ar(
                      12.5,
                      FontWeight.w500,
                      AnivioColour.muted,
                      height: 1.7,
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

  Widget _msg(_Msg m) {
    if (m.mine) {
      final maxW = (MediaQuery.sizeOf(context).width - 28) * 0.82;
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 11),
              decoration: BoxDecoration(
                // Solid fill, no gradient/shadow/glow (user 2026-12-16:
                // red gradient under the message rejected twice).
                color: const Color(0xFFE11D48),
                borderRadius: const BorderRadiusDirectional.only(
                  topStart: Radius.circular(6),
                  topEnd: Radius.circular(20),
                  bottomStart: Radius.circular(20),
                  bottomEnd: Radius.circular(20),
                ),
              ),
              child: Text(
                m.text,
                style: _ar(
                  15,
                  FontWeight.w500,
                  const Color(0xFFFFFFFF),
                  height: 1.65,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: _miaCore(30)),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (m.error) _errorCard(m) else _miaBubble(m),
                if (m.reply != null) ..._replyBelow(m.reply!),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _miaBubble(_Msg m) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: const BorderRadiusDirectional.only(
          topStart: Radius.circular(20),
          topEnd: Radius.circular(6),
          bottomStart: Radius.circular(20),
          bottomEnd: Radius.circular(20),
        ),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Preview .bubble-mia: 15/400, lh 1.75; <p> gap 8.
          // Newest reply: Mia writes it word by word (Sumi-e).
          MiaWritingText(
            text: m.text,
            style: _ar(15, FontWeight.w400, AnivioColour.ink, height: 1.75),
            animate: m.animate,
            initialProgress: m.writingProgress,
            onProgress: (v) => m.writingProgress = v,
            onDone: () {
              m.animate = false;
              m.writingProgress = 1;
            },
          ),
          if (m.reply != null) _tags(m.reply!),
        ],
      ),
    );
  }

  Widget _errorCard(_Msg m) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      decoration: BoxDecoration(
        color: AnivioColour.accent.withValues(alpha: 0.08),
        borderRadius: const BorderRadiusDirectional.only(
          topStart: Radius.circular(20),
          topEnd: Radius.circular(6),
          bottomStart: Radius.circular(20),
          bottomEnd: Radius.circular(20),
        ),
        border: Border.all(color: AnivioColour.accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: AnivioIcon(
              'mia-warn',
              size: 19,
              color: AnivioColour.accent2,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'ما قدرتش نكمل الرد',
                  style: _ar(14, FontWeight.w700, AnivioColour.ink),
                ),
                const SizedBox(height: 2),
                Text(
                  m.text,
                  style: _ar(
                    12.5,
                    FontWeight.w400,
                    AnivioColour.muted,
                    height: 1.65,
                  ),
                ),
                if (m.retryText != null) ...[
                  const SizedBox(height: 10),
                  _actButton(
                    'إعادة المحاولة',
                    icon: 'rotate-ccw',
                    onTap: () => _ask(m.retryText!),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Preview .badges/.tag inside the bubble.
  Widget _tags(MiaReply reply) {
    final spoiler = reply.spoiler;
    final tags = <Widget>[];
    if (spoiler.protected) {
      final unit = spoiler.medium == 'anime' ? 'الحلقة' : 'الفصل';
      tags.add(
        _tag(
          key: const ValueKey('miaSpoilerChip'),
          icon: 'mia-shield',
          label: 'حتى $unit ${_num(spoiler.cap)}',
        ),
      );
      tags.add(_tag(icon: 'mia-check', label: 'حسب تقدمك', ok: true));
    } else if (spoiler.revealConfirmed) {
      tags.add(
        _tag(
          key: const ValueKey('miaSpoilerChip'),
          icon: 'mia-eye',
          label: 'انكشف الحرق لهذه الإجابة بس',
          spoilerTag: true,
        ),
      );
    } else if (spoiler.askFirst && !_guest) {
      tags.add(_tag(icon: 'mia-warn', label: 'بدون تقدم مسجل'));
    } else if (spoiler.guestUnprotected) {
      tags.add(
        _tag(icon: 'mia-warn', label: 'حماية الحرق متوقفة', spoilerTag: true),
      );
    }
    if (tags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(spacing: 6, runSpacing: 6, children: tags),
    );
  }

  Widget _tag({
    Key? key,
    required String icon,
    required String label,
    bool ok = false,
    bool spoilerTag = false,
  }) {
    final fg = ok
        ? AnivioColour.ok
        : spoilerTag
        ? _dangerInk
        : AnivioColour.accent2;
    final bg = ok
        ? AnivioColour.ok.withValues(alpha: 0.12)
        : spoilerTag
        ? AnivioColour.accent.withValues(alpha: 0.22)
        : AnivioColour.accent_soft;
    final border = ok
        ? AnivioColour.ok.withValues(alpha: 0.32)
        : spoilerTag
        ? AnivioColour.accent.withValues(alpha: 0.55)
        : AnivioColour.accent2.withValues(alpha: 0.30);
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnivioIcon(icon, size: 12, color: fg),
          const SizedBox(width: 5),
          Text(label, style: _ar(11.5, FontWeight.w700, fg)),
        ],
      ),
    );
  }

  /// Cards and actions sit below the bubble, inside the Mia body
  /// (preview .rec / .actions).
  List<Widget> _replyBelow(MiaReply reply) {
    // Reveal is never offered when switched off, nor to guests
    // (protection/reveal need an account) — whatever the backend sent.
    final offered = [
      for (final a in reply.actions)
        if (a.kind != 'reveal_spoiler' || (_settings.allowReveal && !_guest)) a,
    ];
    // Preview .rec-acts sit inside the card; .actions below the
    // bubble carry the rest. With one card, its work actions go
    // inside it; login/reveal (and multi-card replies) stay below.
    final inCard = reply.cards.length == 1
        ? offered
              .where(
                (a) =>
                    a.labelAr.isNotEmpty &&
                    a.kind != 'login' &&
                    a.kind != 'reveal_spoiler' &&
                    (a.workId == null || a.workId == reply.cards.first.workId),
              )
              .toList()
        : const <MiaAction>[];
    final below = offered
        .where((a) => a.labelAr.isNotEmpty && !inCard.contains(a))
        .toList();
    return [
      for (final card in reply.cards)
        _workCard(card, actions: inCard, reply: reply),
      if (below.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 11),
          child: Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              for (final a in below)
                _actButton(
                  a.labelAr,
                  key: ValueKey('miaAction-${a.kind}'),
                  icon: _actionIcon(a.kind),
                  primary: a.kind.startsWith('open_') || a.kind == 'login',
                  danger: a.kind == 'reveal_spoiler',
                  onTap: () => _onAction(a, reply),
                ),
            ],
          ),
        ),
    ];
  }

  String _actionIcon(String kind) => switch (kind) {
    'add_to_library' => 'mia-bookmark',
    'update_progress' => 'mia-pen',
    'reveal_spoiler' => 'mia-eye',
    'login' => 'log-in',
    _ => 'mia-book',
  };

  String _num(num? n) {
    if (n == null) return '';
    return n == n.roundToDouble() ? '${n.toInt()}' : '$n';
  }

  /// Preview .rec: gap 12, padding 12, r22, poster 74 (2:3) r12,
  /// .rec-main column: title 15.5/700 lh1.3 (.en, left), meta 12/700
  /// margin-top 3, acts margin-top auto + padding-top 10, gap 7,
  /// act min-36 padding 7/12 font 12.5. Rating/why are not in the
  /// backend card, so they are not invented.
  Widget _workCard(
    MiaCard card, {
    List<MiaAction> actions = const [],
    MiaReply? reply,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 11),
      child: AnivioPressable(
        key: ValueKey('miaCard-${card.workId}'),
        onTap: () => _openCard(card),
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _panel2,
            borderRadius: BorderRadius.circular(AnivioShape.r_card),
            border: Border.all(color: _line),
          ),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: SizedBox(
                    width: 74,
                    height: 111,
                    child: card.coverUrl == null
                        ? ColoredBox(
                            color: _panel,
                            child: Center(
                              child: AnivioIcon(
                                'mia-spark-single',
                                size: 24,
                                color: AnivioColour.faint,
                              ),
                            ),
                          )
                        : CachedNetworkImage(
                            imageUrl: card.coverUrl!,
                            fit: BoxFit.cover,
                            memCacheWidth: 222,
                            errorWidget: (_, _, _) => ColoredBox(
                              color: _panel,
                              child: Center(
                                child: AnivioIcon(
                                  'mia-spark-single',
                                  size: 24,
                                  color: AnivioColour.faint,
                                ),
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
                        card.titleEn,
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.left,
                        style: TextStyle(
                          fontFamily: AnivioType.latinFace,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w700,
                          height: 1.3,
                          color: AnivioColour.ink,
                        ),
                      ),
                      if (card.subtitleAr != null) ...[
                        const SizedBox(height: 3),
                        Text(
                          card.subtitleAr!,
                          style: _ar(12, FontWeight.w700, AnivioColour.muted),
                        ),
                      ],
                      if (actions.isNotEmpty && reply != null) ...[
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.only(top: 10),
                          child: Wrap(
                            spacing: 7,
                            runSpacing: 7,
                            children: [
                              for (final a in actions)
                                _actButton(
                                  a.labelAr,
                                  key: ValueKey('miaAction-${a.kind}'),
                                  icon: _actionIcon(a.kind),
                                  primary: a.kind.startsWith('open_'),
                                  compact: true,
                                  onTap: () => _onAction(a, reply),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Preview .act (compact = .rec-acts .act).
  Widget _actButton(
    String label, {
    String? icon,
    Key? key,
    bool primary = false,
    bool danger = false,
    bool compact = false,
    VoidCallback? onTap,
  }) {
    final fg = primary
        ? const Color(0xFFFFFFFF)
        : danger
        ? _dangerInk
        : AnivioColour.ink;
    return AnivioPressable(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: BoxConstraints(minHeight: compact ? 36 : 38),
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 12 : 13,
          vertical: compact ? 7 : 8,
        ),
        decoration: BoxDecoration(
          color: primary ? AnivioColour.accent : _panel2,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: primary ? AnivioColour.accent : _line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              AnivioIcon(
                icon,
                size: 15,
                color: primary
                    ? const Color(0xFFFFFFFF)
                    : danger
                    ? _dangerInk
                    : AnivioColour.accent2,
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Text(
                label,
                style: _ar(compact ? 12.5 : 13, FontWeight.w700, fg),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _typing() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: _miaCore(30)),
          const SizedBox(width: 9),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'ميا تكتب',
                  style: _ar(13, FontWeight.w700, AnivioColour.muted),
                ),
                const SizedBox(width: 9),
                const SakuraLoading.inline(size: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Preview .toast with undo.
  Widget _undoToast() {
    return Positioned(
      left: 14,
      right: 14,
      bottom:
          84 +
          (MediaQuery.viewPaddingOf(context).bottom >
                  MediaQuery.viewInsetsOf(context).bottom
              ? MediaQuery.viewPaddingOf(context).bottom
              : MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
        decoration: BoxDecoration(
          color: anivioTone(0xF71E1E25),
          borderRadius: BorderRadius.circular(AnivioShape.r_row),
          border: Border.all(color: anivioTone(0x1FFFFFFF)),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF000000).withValues(alpha: 0.55),
              blurRadius: 44,
              offset: const Offset(0, 18),
            ),
          ],
        ),
        child: Row(
          children: [
            AnivioIcon('circle-check', size: 17, color: AnivioColour.ok),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _undoText ?? _toastText ?? 'تمام',
                style: _ar(13.5, FontWeight.w700, AnivioColour.ink),
              ),
            ),
            if (_undo != null)
              AnivioPressable(
                key: const ValueKey('miaUndo'),
                onTap: _undoWrite,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 36),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Center(
                    child: Text(
                      'تراجع',
                      style: _ar(13.5, FontWeight.w900, AnivioColour.accent2),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Preview .listen bar.
  Widget _listenBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AnivioColour.accent_soft,
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: AnivioColour.accent2.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final h in const [6.0, 12.0, 16.0, 12.0, 6.0]) ...[
                Container(
                  width: 3,
                  height: h,
                  decoration: BoxDecoration(
                    color: AnivioColour.accent2,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 3),
              ],
            ],
          ),
          const SizedBox(width: 6),
          Text('نستمع… قول سؤالك', style: _ar(13, FontWeight.w700, _dangerInk)),
          const Spacer(),
          AnivioPressable(
            onTap: _toggleMic,
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 32),
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: _panel2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _line),
              ),
              child: Center(
                child: Text(
                  'إيقاف',
                  style: _ar(12.5, FontWeight.w700, AnivioColour.ink),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _voiceBanner() {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 8),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: _warn.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AnivioShape.r_row),
        border: Border.all(color: _warn.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const AnivioIcon('mia-warn', size: 17, color: _warn),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              _voiceNote!,
              style: _ar(
                13,
                FontWeight.w700,
                anivioTone(0xFFFCD9A0),
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _composer() {
    final canSend = _draft.text.trim().isNotEmpty;
    return _frosted(
      Container(
        // Preview composer: padding 10 12 calc(12 + safe-area).
        padding: EdgeInsets.fromLTRB(
          12,
          10,
          12,
          12 +
              (MediaQuery.viewPaddingOf(context).bottom >
                      MediaQuery.viewInsetsOf(context).bottom
                  ? MediaQuery.viewPaddingOf(context).bottom
                  : MediaQuery.viewInsetsOf(context).bottom),
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [
              _panel.withValues(alpha: 0.85),
              _panel.withValues(alpha: 0.45),
            ],
          ),
          border: Border(top: BorderSide(color: anivioTone(0x0FFFFFFF))),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            AnivioPressable(
              key: const ValueKey('miaMic'),
              semanticLabel: _listening ? 'إيقاف الاستماع' : 'سؤال صوتي',
              toggled: _listening,
              onTap: _toggleMic,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _listening ? AnivioColour.accent : _panel2,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _listening ? AnivioColour.accent : _line,
                  ),
                ),
                child: Center(
                  child: AnivioIcon(
                    'mia-mic',
                    size: 19,
                    color: _listening
                        ? const Color(0xFFFFFFFF)
                        : AnivioColour.muted,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.fromLTRB(14, 4, 6, 4),
                decoration: BoxDecoration(
                  color: _panel2,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: _line),
                ),
                child: AnivioAutoDirection(
                  controller: _draft,
                  child: TextField(
                    controller: _draft,
                    maxLength: 2000,
                    buildCounter: (
                      _, {
                      required currentLength,
                      required isFocused,
                      maxLength,
                    }) => null,
                    textInputAction: TextInputAction.send,
                    maxLines: 4,
                    minLines: 1,
                    onSubmitted: (v) async {
                      if (await _ask(v)) _draft.clear();
                    },
                    cursorColor: AnivioColour.accent,
                    strutStyle: const StrutStyle(
                      fontSize: 15,
                      height: 1.55,
                      forceStrutHeight: true,
                    ),
                    style: _ar(
                      15,
                      FontWeight.w400,
                      AnivioColour.ink,
                      height: 1.55,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 9),
                      hintText: 'اسأل ميا عن أنمي أو مانغا أو مانهوا…',
                      hintStyle: _ar(
                        15,
                        FontWeight.w400,
                        AnivioColour.faint,
                        height: 1.55,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            AnivioPressable(
              key: const ValueKey('miaSend'),
              semanticLabel: 'إرسال السؤال',
              onTap: canSend
                  ? () async {
                      final text = _draft.text;
                      if (await _ask(text)) _draft.clear();
                    }
                  : null,
              behavior: HitTestBehavior.opaque,
              child: Opacity(
                opacity: canSend ? 1 : 0.35,
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AnivioColour.accent,
                    shape: BoxShape.circle,
                    boxShadow: canSend
                        ? [
                            BoxShadow(
                              color: AnivioColour.accent.withValues(
                                alpha: 0.35,
                              ),
                              blurRadius: 20,
                              offset: const Offset(0, 8),
                            ),
                          ]
                        : null,
                  ),
                  child: const Center(
                    child: AnivioIcon(
                      'arrow-up',
                      size: 19,
                      color: Color(0xFFFFFFFF),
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
  // --------------------------------------------------------------- sheets

  Widget _sheet({
    required VoidCallback onDismiss,
    required List<Widget> children,
  }) {
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: onDismiss,
        scrimColor: anivioTone(0x9E000000), // rgba(0,0,0,.62)
        child: Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.88,
          ),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            // No keyboard inset here: AnivioSheetLayer lifts the
            // whole sheet above the keyboard (the ask-progress
            // field included) and reveals the focused field.
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: anivioTone(0xF716161B), // rgba(22,22,27,.97)
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AnivioShape.r_card + 6), // --r-sheet 28
            ),
            border: Border(top: BorderSide(color: anivioTone(0x1AFFFFFF))),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 5,
                    decoration: BoxDecoration(
                      color: anivioTone(0xFF3A3A42),
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                ...children,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _sheetTitle(String icon, String text) {
    return Row(
      children: [
        AnivioIcon(icon, size: 20, color: AnivioColour.accent2),
        const SizedBox(width: 9),
        Expanded(
          child: Text(text, style: _ar(18, FontWeight.w900, AnivioColour.ink)),
        ),
      ],
    );
  }

  Widget _sheetSub(String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 16),
      child: Text(
        text,
        style: _ar(13.5, FontWeight.w400, AnivioColour.muted, height: 1.75),
      ),
    );
  }

  /// Preview .btn (sheet size: min-height 50).
  Widget _sheetButton(
    String label, {
    required VoidCallback onTap,
    bool primary = false,
    String? icon,
    Key? key,
  }) {
    return AnivioPressable(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: primary ? AnivioColour.accent : _panel2,
          borderRadius: BorderRadius.circular(AnivioShape.r_btn),
          border: Border.all(color: primary ? AnivioColour.accent : _line),
        ),
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                AnivioIcon(
                  icon,
                  size: 16,
                  color: primary
                      ? const Color(0xFFFFFFFF)
                      : AnivioColour.accent2,
                ),
                const SizedBox(width: 7),
              ],
              Flexible(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: _ar(
                    14.5,
                    FontWeight.w700,
                    primary ? const Color(0xFFFFFFFF) : AnivioColour.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Preview .scrim: rgba(0,0,0,.62) + blur 3, tap closes.
  Widget _scrim(VoidCallback onTap) {
    return Positioned.fill(
      child: GestureDetector(
        onTap: onTap,
        child: ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
            child: const ColoredBox(color: Color(0x9E000000)),
          ),
        ),
      ),
    );
  }

  /// Preview .drawer (history): inline-start, width min(320, 86%),
  /// rgba(18,18,22,.98), padding 20/16, hist items, new-chat btn.
  /// Persisted conversations (local + Supabase when signed in).
  Widget _historyDrawer() {
    final width = MediaQuery.sizeOf(context).width;
    final drawerWidth = width * 0.86 < 320 ? width * 0.86 : 320.0;
    return Stack(
      children: [
        _scrim(() => setState(() => _historyOpen = false)),
        PositionedDirectional(
          top: 0,
          bottom: 0,
          start: 0,
          width: drawerWidth,
          child: Container(
            padding: EdgeInsets.fromLTRB(
              16,
              20,
              16,
              20 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            decoration: BoxDecoration(
              color: anivioTone(0xFA121216),
              border: BorderDirectional(
                end: BorderSide(color: anivioTone(0x17FFFFFF)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 2, 4, 4),
                  child: Text(
                    'سجل المحادثات',
                    style: _ar(18, FontWeight.w900, AnivioColour.ink),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                  child: Text(
                    'محادثاتك السابقة مع ميا',
                    style: _ar(12.5, FontWeight.w500, AnivioColour.muted),
                  ),
                ),
                Expanded(
                  child: _past.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 28,
                          ),
                          child: Text(
                            'ما فيش محادثات سابقة بعد.\nابدأ محادثة وبتلقاها هنا.',
                            textAlign: TextAlign.center,
                            style: _ar(
                              13.5,
                              FontWeight.w400,
                              AnivioColour.muted,
                              height: 1.8,
                            ),
                          ),
                        )
                      // Lazy like the messages: a long history
                      // builds only the rows on screen.
                      : ListView.builder(
                          itemCount: _past.length,
                          itemBuilder: (context, i) {
                            final past = _past[i];
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 9),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    child: AnivioPressable(
                                      onTap: () => _restoreConversation(past),
                                      behavior: HitTestBehavior.opaque,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 13,
                                        ),
                                        decoration: BoxDecoration(
                                          color: _panel,
                                          borderRadius: BorderRadius.circular(
                                            AnivioShape.r_row,
                                          ),
                                          border: Border.all(color: _line),
                                        ),
                                        child: Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Container(
                                              width: 36,
                                              height: 36,
                                              decoration: BoxDecoration(
                                                color: AnivioColour.accent_soft,
                                                borderRadius:
                                                    BorderRadius.circular(11),
                                              ),
                                              child: Center(
                                                child: AnivioIcon(
                                                  'mia-msg',
                                                  size: 17,
                                                  color: AnivioColour.accent2,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 11),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    past.title,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: _ar(
                                                      14,
                                                      FontWeight.w700,
                                                      AnivioColour.ink,
                                                      height: 1.45,
                                                    ),
                                                  ),
                                                  if (past
                                                      .snippet
                                                      .isNotEmpty) ...[
                                                    const SizedBox(height: 2),
                                                    Text(
                                                      past.snippet,
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: _ar(
                                                        12,
                                                        FontWeight.w400,
                                                        AnivioColour.muted,
                                                        height: 1.6,
                                                      ),
                                                    ),
                                                  ],
                                                  const SizedBox(height: 4),
                                                  Text(
                                                    'اليوم',
                                                    style: _ar(
                                                      11,
                                                      FontWeight.w700,
                                                      AnivioColour.faint,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  AnivioPressable(
                                    onTap: () {
                                      setState(() => _past.remove(past));
                                      final id = past.conversationId;
                                      if (id != null) {
                                        unawaited(_store.delete(id));
                                      }
                                    },
                                    behavior: HitTestBehavior.opaque,
                                    child: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: _panel2,
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(color: _line),
                                      ),
                                      child: Center(
                                        child: AnivioIcon(
                                          'mia-trash',
                                          size: 15,
                                          color: AnivioColour.faint,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
                // Preview .drawer .btn: full width, margin-top auto.
                AnivioPressable(
                  key: const ValueKey('miaDrawerNew'),
                  onTap: _newConversation,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 46),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: AnivioColour.accent,
                      borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        AnivioIcon(
                          'plus',
                          size: 16,
                          color: const Color(0xFFFFFFFF),
                        ),
                        const SizedBox(width: 7),
                        Text(
                          'محادثة جديدة',
                          style: _ar(
                            14.5,
                            FontWeight.w700,
                            const Color(0xFFFFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// Preview .apple-sw: 51x31, #39393f / #30d158, 27 knob.
  Widget _appleSwitch(bool on, VoidCallback onTap, {Key? key}) {
    return AnivioPressable(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 300),
        width: 51,
        height: 31,
        decoration: BoxDecoration(
          color: on ? const Color(0xFF30D158) : const Color(0xFF39393F),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Stack(
          children: [
            AnimatedPositionedDirectional(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutBack,
              top: 2,
              start: on ? 22 : 2,
              child: Container(
                width: 27,
                height: 27,
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFFFF),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF000000).withValues(alpha: 0.35),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Preview settings sheet, wired for real: style / library use /
  /// reveal offer persist on device and take effect in the next
  /// request. Spoiler protection itself is not a switch (settled
  /// decision): it stays always-on server-side for signed-in users,
  /// so its row explains instead of pretending to toggle — and the
  /// explanation toast now renders above the sheet. Guest states are
  /// honest: protection shows off, and toggles that need an account
  /// say so while still saving the preference for after sign-in.
  Widget _settingsSheet() {
    Widget row(
      String icon,
      String title,
      bool on,
      VoidCallback onTap, {
      String? sub,
      Key? switchKey,
      bool last = false,
    }) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: last
            ? null
            : BoxDecoration(
                border: Border(bottom: BorderSide(color: _line)),
              ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AnivioColour.accent_soft,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Center(
                child: AnivioIcon(icon, size: 17, color: AnivioColour.accent2),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: _ar(14.5, FontWeight.w700, AnivioColour.ink),
                  ),
                  if (sub != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      style: _ar(
                        12,
                        FontWeight.w400,
                        AnivioColour.muted,
                        height: 1.6,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            _appleSwitch(on, onTap, key: switchKey),
          ],
        ),
      );
    }

    return _sheet(
      onDismiss: () => setState(() => _settingsOpen = false),
      children: [
        _sheetTitle('mia-sliders', 'إعدادات ميا'),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 4),
          decoration: BoxDecoration(
            color: _panel,
            borderRadius: BorderRadius.circular(AnivioShape.r_card),
            border: Border.all(color: _line),
          ),
          child: Column(
            children: [
              row(
                'mia-shield',
                'حماية الحرق',
                !_guest,
                () => _showToast(
                  _guest ? 'حماية الحرق تحتاج حساب — سجّل دخولك باش تفعّلها.' : 'حماية الحرق ثابتة ومفعّلة دائماً لحسابك، ما تنطفاش من هنا.',
                ),
                sub: _guest
                    ? 'تحتاج حساب — إجاباتك بلا حماية وانت ضيف'
                    : 'الإجابات تنحصر في آخر تقدم مسجل عندك',
                switchKey: const ValueKey('miaSwitchSpoilerGuard'),
              ),
              row('mia-eye', 'كشف الحرق لكل إجابة', _settings.allowReveal, () {
                final next = !_settings.allowReveal;
                _updateSettings(
                  _settings.copyWith(allowReveal: next),
                  next
                      ? (_guest
                            ? 'تمام، بنسمح بالكشف بعد تسجيل الدخول — وانت ضيف ما فيش كشف.'
                            : 'تمام، الكشف مسموح لإجابة واحدة بس بعد تحذير وتأكيد.')
                      : 'تمام، كشف الحرق مقفول: ما عادش نعرض الكشف أبداً.',
                );
              }, switchKey: const ValueKey('miaSwitchReveal')),
              row(
                'mia-book',
                'استخدام المكتبة والتقدم',
                _settings.useLibrary,
                () {
                  final next = !_settings.useLibrary;
                  _updateSettings(
                    _settings.copyWith(useLibrary: next),
                    next
                        ? (_guest
                              ? 'تمام، الترشيح حسب ذوقك يخدم من مكتبتك على الجهاز؛ تقدمك ما يتبعثش وانت ضيف.'
                              : 'تمام، ميا بتستخدم مكتبتك وتقدمك في إجاباتها.')
                        : 'تمام، ميا ما عادش تبعث تقدمك ولا تخصص إجاباتها حسب مكتبتك.',
                  );
                },
                switchKey: const ValueKey('miaSwitchLibrary'),
                last: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 9),
          child: Text(
            'أسلوب الرد',
            style: _ar(12.5, FontWeight.w700, AnivioColour.faint),
          ),
        ),
        _seg(
          options: const [
            ('short', null, 'مختصر'),
            ('balanced', null, 'متوازن'),
            ('detailed', null, 'مفصّل'),
          ],
          selected: _settings.style.wire,
          keyPrefix: 'miaStyle',
          onSelect: (wire) {
            final style = MiaResponseStyle.fromWire(wire);
            _updateSettings(
              _settings.copyWith(style: style),
              'تمام، أسلوب الرد: ${style.labelAr}.',
            );
          },
        ),
      ],
    );
  }

  Widget _revealSheet() {
    final reveal = _pendingReveal!;
    final unit = reveal.medium == 'anime' ? 'الحلقة' : 'الفصل';
    return _sheet(
      onDismiss: () => setState(() => _pendingReveal = null),
      children: [
        Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            color: AnivioColour.accent.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AnivioShape.r_card),
            border: Border.all(
              color: AnivioColour.accent.withValues(alpha: 0.40),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: AnivioIcon(
                  'mia-warn',
                  size: 22,
                  color: AnivioColour.accent2,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'هذا بيكشف حرق',
                      style: _ar(15, FontWeight.w900, AnivioColour.ink),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'الإجابة الجاية فيها معلومات بعد $unit ${_num(reveal.upTo)} من ${_context?.titleEn ?? 'العمل'}، يعني بعد وين وصلت. الكشف لهذه الإجابة بس، وبعدها ترجع حماية الحرق تشتغل على طول.',
                      style: _ar(
                        13,
                        FontWeight.w500,
                        AnivioColour.muted,
                        height: 1.75,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: _sheetButton(
                'لا، خلّي الحماية',
                onTap: () => setState(() => _pendingReveal = null),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: _sheetButton(
                'نعم، اكشف الحرق',
                key: const ValueKey('miaRevealConfirm'),
                primary: true,
                icon: 'eye',
                onTap: () {
                  final question =
                      _pendingRevealQuestion ?? _lastQuestion ?? '';
                  setState(() => _pendingReveal = null);
                  _ask(question, reveal: reveal, echo: false);
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _writeSheet() {
    final action = _pendingWrite!;
    final title = _pendingWriteCard?.titleEn;
    return _sheet(
      onDismiss: () => setState(() => _pendingWrite = null),
      children: [
        _sheetTitle(
          action.kind == 'add_to_library' ? 'mia-bookmark' : 'mia-pen',
          action.kind == 'add_to_library' ? 'نضيفه لمكتبتك؟' : 'نحدّث تقدمك؟',
        ),
        _sheetSub(action.labelAr.isNotEmpty ? action.labelAr : (title ?? '')),
        Row(
          children: [
            Expanded(
              child: _sheetButton(
                'إلغاء',
                onTap: () => setState(() => _pendingWrite = null),
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: _sheetButton(
                'تمام، أكّد',
                key: const ValueKey('miaWriteConfirm'),
                primary: true,
                onTap: _confirmWrite,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _askProgressSheet() {
    final context = _context;
    final unit = context?.medium == 'anime' || context == null ? 'حلقة' : 'فصل';
    return _sheet(
      onDismiss: () => setState(() => _askProgressOpen = false),
      children: [
        _sheetTitle('mia-pen', 'وين وصلت؟'),
        _sheetSub(
          context == null
              ? 'ما عنديش تقدم مسجل عندك، فاسألني باسم العمل وقولّي وين وصلت فيه باش نحميك من الحرق.'
              : 'ما عنديش تقدم مسجل في ${context.titleEn}. آخر $unit كملتها؟ إجابتي بتنحصر فيها.',
        ),
        if (context != null) ...[
          Container(
            constraints: const BoxConstraints(minHeight: 46),
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              color: _panel,
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: _line),
            ),
            child: TextField(
              controller: _progressDraft,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.center,
              cursorColor: AnivioColour.accent,
              style: TextStyle(
                fontFamily: AnivioType.latinFace,
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AnivioColour.ink,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'رقم ال$unit',
                hintStyle: _ar(13.5, FontWeight.w500, AnivioColour.faint),
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Row(
          children: [
            Expanded(
              child: _sheetButton(
                'ما عنديش تقدم',
                onTap: () => setState(() => _askProgressOpen = false),
              ),
            ),
            if (context != null) ...[
              const SizedBox(width: 9),
              Expanded(
                child: _sheetButton(
                  'حفظ وإعادة السؤال',
                  key: const ValueKey('miaProgressSave'),
                  primary: true,
                  onTap: () async {
                    final n = num.tryParse(_progressDraft.text.trim());
                    setState(() => _askProgressOpen = false);
                    if (n == null) return;
                    if (_lastQuestion == null) {
                      // From the context card: save the progress itself.
                      final entry = myList.of(int.tryParse(context.workId));
                      if (entry != null) {
                        await recordProgress(
                          Media(
                            entry.title,
                            entry.cover,
                            id: entry.id,
                            manga: entry.manga,
                          ),
                          manga: entry.manga,
                          position: '$n',
                          // User-declared progress: exactly this unit.
                          completed: true,
                        );
                        _ctxChapterFor = null;
                        _loadCtxChapter();
                      }
                      if (mounted) {
                        setState(() {
                          _cap = n;
                          _capMedium = context.medium;
                        });
                        _showToast('تمام، حدّثت تقدمك');
                      }
                      return;
                    }
                    _ask(
                      _lastQuestion!,
                      echo: false,
                      progressOverride: [
                        MiaProgress(
                          workId: context.workId,
                          medium: context.medium,
                          lastCompleted: n,
                          lastStarted: n,
                          inLibrary:
                              myList.of(int.tryParse(context.workId)) != null,
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
