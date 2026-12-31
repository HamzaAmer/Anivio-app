// Player, real: the approved reference chrome over the real engine.
//
// Design: docs/anivio-full-redesign-preview.html player section — top row
// (watch-with-friends, lock, back), centre transport (-10, play/pause,
// +10), title block, floating skip-intro pill during the intro window,
// scrub bar, and the bottom pill (time, Episodes, gear). The body card
// under the video carries the episode heading and its real comments.
//
// Behaviour is the old player's, which already implemented the approved
// rules: quality tiers exactly as served (one adaptive HLS = one
// 'auto', never fake tiers, no provider/source names anywhere, silent
// source switching), quality switch saves position and re-opens, an
// engine failure silently tries the next variant, MP4/HLS before MKV
// as the default, stall watchdog in the backend, resume positions,
// watched marking, up-next countdown. Streams resolve through the
// Arabic-only backend source (exact title/romaji match, honest
// unavailable on its 404, headers forwarded to media_kit — MediaFire
// session cookies are load-bearing). Soft Arabic VTT tracks attach to
// the engine with an on/off chip; hardsub sources show no fake track.
//
// Prefs honoured: skip-intro (auto-skip when on, floating button when
// off — both driven by the episode's real AniSkip OP interval via
// its MAL id, never a guessed window: the button shows only while
// the position is inside the opening and seeks to its real end, and
// with no known interval there is no button and no auto-skip),
// autoplay-next (countdown only when on), data-saver
// (default tier capped at 480p).
//
// Gestures: single tap toggles chrome immediately (no double-tap
// arena delay; a second tap on the same side within 300ms reverts
// the toggle and seeks ±10 with a subtle hint), long-press 2x,
// vertical drag left = brightness / right = volume, horizontal drag
// = seek preview with bubble committed on release, pinch toggles
// contain/cover. Error/unavailable states keep the top row, the
// Episodes/gear pill and retry — never a bare black box.
//
// Approved player flow (2026-12-14): before playback the player area
// shows «مشاهدة» / «تنزيل». Download runs in place (progress, pause,
// cancel) through the real download engine, then «تم التنزيل» /
// «مشاهدة الآن» plays the local file. Portrait playing is simple only
// (rotate button only, plus seek bar and time; resume prompt and
// comments are page content below the video); landscape is the full
// pinned chrome above, and every other button appears only there
// (Hamza, restated 2026-12-22). Rotation keeps the same
// backend/state, so position and pause survive it. Error/unavailable
// keep their message and retry in portrait with the rotate button —
// never a bare black box.
//
// Watch-with-friends: the rooms tables do not exist yet (no 0007
// migration), so the button opens an honest unavailable sheet — never
// fake presence.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show
        InputDecoration,
        LinearProgressIndicator,
        Material,
        CircularProgressIndicator,
        Slider,
        SliderTheme,
        SliderThemeData,
        RoundSliderThumbShape,
        TextField,
        TextInputAction;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:screen_brightness/screen_brightness.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/account_scope.dart';
import '../data/app_state.dart';
import '../data/downloads/download_engine.dart';
import '../data/downloads/real_download_engine.dart';
import '../data/history_store.dart';
import '../data/progress_marking.dart';
import '../data/prefs.dart';
import '../data/skip_intro.dart';
import '../data/repositories/comments_repository.dart';
import '../data/repositories/rooms_repository.dart';
import '../data/sources/arabic_first_stream_source.dart';
import '../data/subtitle_addons/subtitle_addons.dart';
import '../data/title_match.dart';
import '../data/typed_models.dart';
import '../design/anivio_design_system.dart';
import '../glass/native_glass.dart';
import '../glass/glass_segmented.dart' show GlassChip, GlassSegmented;
import '../design/anivio_icons.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_text_direction.dart';
import '../design/sakura_loading.dart';
import '../data/repositories/admin_repository.dart' show moderationErrorAr;
import 'admin_actions.dart' show AdminShieldButton, showAdminSheet;
import 'real_data_widgets.dart' show CurrentAvatar;
import '../player/external_player.dart';
import '../player/player_backend.dart';
import '../player/player_chrome_widgets.dart';
import '../player/stream_source.dart';
import '../data/rewards.dart' show RewardsRepository;
import 'continue_manga_card.dart';
import 'nav_args.dart';

/// The variant playback starts on. Variants arrive Arabic-first,
/// container-first, quality-descending from the source; the default is
/// the first, except data-saver caps it at 480p (or the lowest tier
/// served when nothing is at or under the cap). An MKV is never the
/// default while a playable container exists.
PlayableStream playerDefaultVariant(
  List<PlayableStream> variants, {
  required bool dataSaver,
  String preferredQuality = 'auto',
}) {
  int tier(PlayableStream v) =>
      int.tryParse(v.quality.replaceAll('p', '')) ?? 9999;
  // IP-bound copies (token bound to the backend's address, usually
  // refused from the phone) never default while a playable variant
  // exists — not even for the preferred tier or data-saver cap.
  final unbound = variants.where((v) => !v.ipBound).toList();
  final candidates = unbound.isEmpty ? variants : unbound;
  final playable = candidates.where((v) => !v.isMkv).toList();
  final pool = playable.isEmpty ? candidates : playable;
  if (!dataSaver) {
    // The user's default-quality setting wins when that real tier is
    // actually served; otherwise the fast-start order below applies.
    if (preferredQuality != 'auto') {
      for (final v in pool) {
        if (v.qualityKey == preferredQuality) return v;
      }
    }
    // Fast start: 720p/adaptive first. A 1080p MediaFire MP4 can
    // take a minute to first frame on a phone connection (Frieren
    // ep1 measured 32s for 64KB server-side) — 1080p stays one tap
    // away in the quality sheet, it is not the opening variant.
    for (final want in ['720p', 'auto', '480p']) {
      for (final v in pool) {
        if (v.qualityKey == want) return v;
      }
    }
    return pool.first;
  }
  final capped = pool.where((v) => tier(v) <= 480).toList();
  if (capped.isNotEmpty) {
    // Highest tier still under the cap, whatever order they came in.
    return capped.reduce((a, b) => tier(a) >= tier(b) ? a : b);
  }
  // No tier under the cap: an adaptive stream can step down to the
  // connection, a fixed 1080p cannot — prefer adaptive, else the
  // lowest real tier served. Data saver never opens 1080p while a
  // smaller/adaptive copy exists.
  for (final v in pool) {
    if (v.isAdaptive) return v;
  }
  return pool.reduce((a, b) => tier(a) <= tier(b) ? a : b);
}

/// The variant a download uses: MP4 first (at/under the download
/// quality setting when possible), then HLS — an HLS-only episode
/// downloads its segments, it is not "unavailable" — then any other
/// file, MKV last. Null only when there are no variants at all,
/// which the caller distinguishes from "still preparing".
PlayableStream? playerDownloadVariant(
  List<PlayableStream> variants, {
  required String wantQuality,
}) {
  // A copy whose Arabic subtitles can be preserved (hardsub or a
  // soft Arabic track) always beats a raw copy at a nicer tier:
  // the download must not lose the Arabic track.
  final arabic = variants.where((v) => v.isArabic).toList();
  if (arabic.isNotEmpty && arabic.length < variants.length) {
    return playerDownloadVariant(arabic, wantQuality: wantQuality);
  }
  // An IP-bound URL refuses the phone that would download it: a
  // playable copy at any tier beats it, exactly as in playback.
  final unbound = variants.where((v) => !v.ipBound).toList();
  if (unbound.isNotEmpty && unbound.length < variants.length) {
    return playerDownloadVariant(unbound, wantQuality: wantQuality);
  }
  int tier(PlayableStream v) =>
      int.tryParse(v.quality.replaceAll('p', '')) ?? 9999;
  final wantTier = int.tryParse(wantQuality.replaceAll('p', '')) ?? 720;
  bool isHls(PlayableStream v) =>
      v.isM3u8 ||
      (Uri.tryParse(v.url)?.path ?? v.url).toLowerCase().endsWith('.m3u8');
  final mp4 = variants.where((v) => v.isMp4).toList();
  for (final v in mp4) {
    if (v.qualityKey == wantQuality) return v;
  }
  final capped = mp4.where((v) => tier(v) <= wantTier).firstOrNull;
  if (capped != null) return capped;
  if (mp4.isNotEmpty) return mp4.first;
  final hls = variants.where(isHls).toList();
  for (final v in hls) {
    if (v.qualityKey == wantQuality) return v;
  }
  final hlsCapped = hls.where((v) => tier(v) <= wantTier).firstOrNull;
  if (hlsCapped != null) return hlsCapped;
  if (hls.isNotEmpty) return hls.first;
  final files = variants.where((v) => !v.isMkv).toList();
  if (files.isNotEmpty) return files.first;
  return variants.firstOrNull;
}

/// A softsub variant whose Arabic track could not be attached. Playing
/// on without it would be raw video, which the Arabic-only rule
/// forbids, so callers fail over to the next variant (or show the
/// honest error with retry) instead of swallowing this.
class _SubtitleLoadException implements Exception {
  const _SubtitleLoadException();
}

/// «إلغاء» tapped while the watch button was still preparing/opening
/// (approved watch-loading preview). Cooperative: the open in flight
/// is paused when it returns and nothing plays, no fallback variant
/// is tried, and no error shows — the gate simply comes back.
class _WatchCancelledException implements Exception {
  const _WatchCancelledException();
}

enum _Sheet { gear, quality, speed, episodes, together, captions, tracking }

/// How an external-player handoff ended: opened outside, the user
/// cancelled (or went to install), or they tapped «تشغيل داخلي» and
/// the caller opens the internal player as usual.
enum _ExternalOutcome { opened, cancelled, playInternal }

/// Progress-only playback snapshot (position / duration / buffered).
/// The backend notifies ~5x/s while playing; those ticks update only
/// this notifier, so the scrub bar and time labels rebuild without
/// rebuilding the whole screen (chrome, comments, sheets). Structural
/// changes (play/pause, buffering, error, rate, intro window, ...)
/// still go through setState in [_ReferencePlayerScreenState._changed].
class _PlayerTick {
  const _PlayerTick({
    required this.position,
    required this.scrubPosition,
    required this.duration,
    required this.buffered,
  });

  /// Real engine position (time labels).
  final Duration position;

  /// Position the scrub bar shows: the swipe-seek preview target
  /// while swiping, else [position].
  final Duration scrubPosition;
  final Duration duration;
  final Duration buffered;

  static const zero = _PlayerTick(
    position: Duration.zero,
    scrubPosition: Duration.zero,
    duration: Duration.zero,
    buffered: Duration.zero,
  );

  @override
  bool operator ==(Object other) =>
      other is _PlayerTick &&
      other.position == position &&
      other.scrubPosition == scrubPosition &&
      other.duration == duration &&
      other.buffered == buffered;

  @override
  int get hashCode => Object.hash(position, scrubPosition, duration, buffered);
}

enum _GestureKind { none, brightness, volume, seek }

class ReferencePlayerScreen extends StatefulWidget {
  const ReferencePlayerScreen({
    super.key,
    this.args,
    this.onBack,
    this.source,
    this.backend,
    this.comments,
    this.roomsSource,
    this.downloads,
    this.onOpenReader,
    this.onOpenDetails,
    this.altTitle,
    this.altTitles,
    this.subtitleEngine,
    this.skipIntroSource,
    this.externalLauncher,
  });

  /// The episode being played. Null opens nothing real (no title to
  /// resolve): the screen shows its unavailable state rather than a
  /// sample episode.
  final PlayerArgs? args;
  final VoidCallback? onBack;

  /// Test seams. Null uses the live backend source / media_kit engine /
  /// Supabase comments / shared download engine.
  final StreamSource? source;
  final PlayerBackend? backend;
  final CommentsSource? comments;
  final RoomsSource? roomsSource;
  final DownloadEngine? downloads;

  /// Continue-in-manga navigation (new shell routes).
  final OpenReader? onOpenReader;
  final OpenDetails? onOpenDetails;

  /// Romaji alt title for backend matching. Null derives it from
  /// [PlayerArgs.altTitles] — never from global state, which leaked
  /// the previous work's variants into the next player (Frieren
  /// variants opened Frieren from Dark Summoner cards, 2026-12-17).
  final String? altTitle;

  /// Every AniList title variant for backend matching, merged with
  /// [PlayerArgs.altTitles] only.
  final List<String>? altTitles;

  /// Test seam for the subtitle-addon fallback. Null uses the shared
  /// engine (Settings → Player → إضافات الترجمة).
  final SubtitleAddonEngine? subtitleEngine;

  /// Test seam for AniSkip OP timestamps. Null uses the shared live
  /// source (AniList MAL mapping + AniSkip, see skip_intro.dart).
  final SkipIntroSource? skipIntroSource;

  /// Test seam for the external-player handoff. Null uses the real
  /// launcher (iOS URL schemes / Android intents).
  final ExternalPlayerLauncher? externalLauncher;

  @override
  State<ReferencePlayerScreen> createState() => _ReferencePlayerScreenState();
}

class _ReferencePlayerScreenState extends State<ReferencePlayerScreen>
    with TickerProviderStateMixin {
  late final PlayerBackend _b = widget.backend ?? _makeBackend();

  static PlayerBackend _makeBackend() {
    try {
      return MediaKitBackend();
    } catch (_) {
      // Engine unavailable (e.g. media_kit not initialised in a test
      // host): the screen shows its error state instead of crashing.
      return _UnavailableBackend();
    }
  }

  late final StreamSource _source =
      widget.source ??
      ArabicFirstStreamSource(
        title: widget.args?.title ?? '',
        altTitle: widget.altTitle ?? widget.args?.altTitles.firstOrNull,
        altTitles: [...?widget.args?.altTitles, ...?widget.altTitles],
        presetHits: widget.args?.resolvedHits ?? const [],
        presetEpisodes: widget.args?.resolvedEpisodes ?? const [],
        backend: backendClient,
      );
  CommentsSource get _comments => widget.comments ?? commentsRepo;
  RoomsSource get _rooms => widget.roomsSource ?? roomsRepo;
  DownloadEngine get _downloads => widget.downloads ?? downloadEngine;

  List<Episode> _eps = const [];
  List<PlayableStream> _variants = const [];
  int _i = 0;
  String? _quality;
  String? _provider;
  bool _loading = true;

  /// Approved pre-play flow: false until «مشاهدة» (or an episode switch
  /// while already watching). Download phase is derived from the real
  /// download engine, never faked locally.
  bool _started = false;
  bool _starting = false;

  /// «مشاهدة» tapped while the episode is still resolving: the
  /// button is live from the first frame (never a disabled
  /// «نجهّز الحلقة…» hostage to cold resolution — 13s on device
  /// 2026-12-23), and playback starts by itself the moment an
  /// Arabic variant lands. Resolution failure still shows the
  /// honest unavailable/error state.
  bool _watchQueued = false;

  /// Approved watch-loading preview (2026-12-23): from the tap until
  /// playback actually opens, the watch button itself carries the
  /// wait — canonical rotating sakura, the real stage (preparing the
  /// episode / finding the Arabic version / starting playback),
  /// honest elapsed seconds, reassurance at 5s and 8s, and «إلغاء»
  /// the whole time. [_watchStartedAt] is the tap; the timer only
  /// republishes whole seconds.
  DateTime? _watchStartedAt;
  int _watchElapsedSecs = 0;
  int _watchTicks = 0;
  Timer? _watchTimer;
  bool _watchCancelRequested = false;

  /// The under-button line after a cancel («تم الإلغاء — …»), kept
  /// until the next watch tap. Null while loading (the live hint
  /// shows instead) and in the plain gate.
  String? _watchHint;

  /// One fresh re-resolution per open attempt: when every variant
  /// fails to play, the source is asked once more (all matched hits
  /// race again, so a playable copy from another hit can land)
  /// before the honest «انقطع الاتصال». Reset per episode load and
  /// per manual retry.
  bool _freshResolveTried = false;
  bool _reResolving = false;

  /// Preview sheen (1.8s sweep) and active-stage blink (1.1s); both
  /// run only while the watch wait is on screen.
  late final AnimationController _watchSheen = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  late final AnimationController _watchBlink = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  static const _watchStages = [
    'نجهز الحلقة',
    'نلقى النسخة العربية',
    'نبدأ التشغيل',
  ];

  /// The watch wait is on screen: queued behind resolution, or
  /// opening the resolved variant (gate stays up until it plays).
  bool get _watchLoading =>
      (_watchQueued || _starting) && !_watchCancelRequested;

  /// The honest error shows only when nothing is still trying: a
  /// copy failing while the next variant / the fresh re-resolution
  /// is in flight must not flash «انقطع الاتصال» (or hide the watch
  /// button's stage) before the fallback settles.
  bool get _errorVisible =>
      _failed ||
      (_b.error != null && !_autoFallbackBusy && !_starting && !_reResolving);

  /// The real stage, never a timed fake: no episode list yet →
  /// preparing; episode known, Arabic variants still resolving →
  /// finding the Arabic version; a variant (or the downloaded file)
  /// in hand and opening → starting playback.
  int get _watchStage =>
      (_variants.isNotEmpty || _dlDone != null) ? 2 : (_eps.isEmpty ? 0 : 1);

  static String _arabicSeconds(int n) => switch (n) {
    0 => 'أقل من ثانية',
    1 => 'ثانية واحدة',
    2 => 'ثانيتين',
    _ => '$n ثواني',
  };

  /// Live hint under the stages, exactly the preview's lines.
  String get _watchLiveHint => _watchElapsedSecs >= 8
      ? 'قريب تجهز، خليك معانا.'
      : _watchElapsedSecs >= 5
      ? 'ما زلنا نجهزوا فيها — النسخة العربية تستاهل الانتظار.'
      : 'مرّت ${_arabicSeconds(_watchElapsedSecs)} من التجهيز.';

  void _beginWatchWait() {
    _watchHint = null;
    _watchCancelRequested = false;
    if (_watchStartedAt != null) return;
    _watchStartedAt = DateTime.now();
    _watchElapsedSecs = 0;
    _watchTicks = 0;
    _watchTimer?.cancel();
    _watchTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final startedAt = _watchStartedAt;
      if (!mounted || startedAt == null) return;
      _watchTicks++;
      // Honest seconds: wall clock from the tap, with the tick
      // count as a floor (a suspended timer in the background
      // catches up from the wall clock on its next tick).
      final wall = DateTime.now().difference(startedAt).inSeconds;
      final ticked = _watchTicks * 200 ~/ 1000;
      final secs = wall > ticked ? wall : ticked;
      if (secs != _watchElapsedSecs) {
        setState(() => _watchElapsedSecs = secs);
      }
    });
    if (!MediaQuery.disableAnimationsOf(context)) {
      _watchSheen.repeat();
      _watchBlink.repeat(reverse: true);
    }
  }

  void _endWatchWait() {
    _watchTimer?.cancel();
    _watchTimer = null;
    _watchStartedAt = null;
    _watchElapsedSecs = 0;
    _watchSheen.stop();
    _watchBlink.stop();
  }

  /// «إلغاء» during the watch wait. Queued: the tap is un-queued and
  /// resolution finishing later does not auto-play. Opening: the
  /// gate comes back at once and the in-flight open is paused when
  /// it returns ([_WatchCancelledException]); nothing plays.
  void _cancelWatch() {
    if (!_watchLoading) return;
    _endWatchWait();
    setState(() {
      _watchQueued = false;
      if (_starting) _watchCancelRequested = true;
      // The downloaded panel fills the cover: its cancel line goes
      // to the toast instead of overlapping «تم التنزيل».
      _watchHint = _downloaded
          ? null
          : 'تم الإلغاء — الحلقة ما بدتش. اضغط شاهد لما تبي تبدأ.';
    });
    if (_downloaded) {
      _showToast('تم الإلغاء — الحلقة ما بدتش. اضغط شاهد لما تبي تبدأ.');
    }
  }

  bool _failed = false;
  bool _unavailable = false;
  bool _switching = false;
  bool _chrome = true;
  bool _locked = false;
  _Sheet? _sheet;
  bool _subsOn = Prefs.showSubtitles;

  /// The external-player prompt on screen (not installed / subtitle
  /// cannot be handed over / open failed): honest Arabic, an install
  /// link when that helps, and the internal player as the fallback —
  /// never a dead tap. [done] completes true for «تشغيل داخلي».
  ({
    String title,
    String body,
    ExternalPlayerChoice? install,
    Completer<bool> done,
  })?
  _externalPrompt;

  /// Addon Arabic track resolved for the current episode, reused
  /// across variant switches/CC toggles so addons are asked once.
  SubtitleTrack? _addonTrack;
  int? _addonTrackEpisode;
  bool _addonTried = false;
  // Subtitle control sheet (approved preview): size / background /
  // position, applied live to the soft-sub track rendering.
  double _subSize = Prefs.subtitleSize;
  double _subBg = 0.62;
  int _subPos = 0; // 0 bottom, 1 middle, 2 top
  int? _resumeBannerSecs;
  bool _resumeBannerDismissed = false;
  bool _finished = false;
  String? _toast;
  Timer? _toastTimer;
  Timer? _chromeTimer;
  Timer? _upNextTimer;
  int _upNextFor = -1;
  int _upNextIn = 0;
  bool _upNextDismissed = false;

  final Set<String> _triedUrls = {};
  String? _openingUrl;
  String? _errorHandledFor;
  bool _autoFallbackBusy = false;

  /// Revert guard for a quality switch that looked successful:
  /// mpv can report the new stream's failure seconds after open()
  /// returned and the playlist loaded (dead segment host). While
  /// this is set, an engine error on the switched-to copy reverts
  /// to the previously-working quality at the saved position
  /// instead of the generic fallback — which excludes the previous
  /// copy as already "tried", exhausts every variant and lands on
  /// «انقطع الاتصال» at 0:00 (Hamza's iPhone, 2026-12-29). Cleared
  /// once playback has genuinely progressed past the switch point,
  /// and on episode change.
  ({
    PlayableStream previous,
    String targetUrl,
    Duration pos,
    double rate,
    bool wasPlaying,
  })?
  _switchGuard;

  final Map<int, int> _resumeSecs = {};

  /// Episodes already marked completed in this player session, so
  /// the threshold check in [_changed] fires once per episode, not
  /// on every position tick past 90%.
  final Set<int> _markedCompleted = {};
  Duration? _pendingResume;
  int _lastSavedSecond = -1;
  SharedPreferences? _prefs;
  bool _introHandled = false;

  /// The current episode's real OP interval (AniSkip), null while
  /// unknown/unfetched — and null forever when AniSkip has none, in
  /// which case no skip button shows and auto-skip never fires.
  SkipInterval? _intro;
  int? _introForEpisode;
  bool _introFetchBusy = false;

  double? _rateBeforeHold;

  // Progress isolation: backend ticks (~5/s) write [_tick]; only the
  // scrub bar / time labels listen. [_structural] is the last
  // backend-derived signature that needed a full rebuild, so a
  // tick-only notify skips setState entirely.
  final ValueNotifier<_PlayerTick> _tick = ValueNotifier(_PlayerTick.zero);
  Object? _structural;

  /// Download-progress isolation for the pre-play panel: progress-only
  /// engine notifies bump this instead of rebuilding the screen.
  final ValueNotifier<int> _dlTick = ValueNotifier(0);
  Object? _dlStructural;

  /// Episodes sheet scroll: recreated on open, parked at the current
  /// episode, then preserved across rebuilds while the sheet is up.
  ScrollController _episodesScroll = ScrollController();

  // Gestures / fit / hint. The hint is a notifier so a drag updating
  // it every move event rebuilds only the hint pill, not the screen.
  bool _fitCover = false;
  final ValueNotifier<String?> _gestureHint = ValueNotifier(null);
  Timer? _hintTimer;
  DateTime? _lastTapAt;
  Offset? _lastTapPos;
  bool _chromeBeforeTap = true;
  _GestureKind _gestureKind = _GestureKind.none;
  Offset _gestureStart = Offset.zero;
  Size _gestureSize = Size.zero;
  double _gestureStartValue = 0;
  Duration _gestureStartPos = Duration.zero;
  Duration? _swipeTarget;
  double? _brightness;
  bool _brightnessChanged = false;
  double? _volumeLevel;

  // Comments (episode-pinned, in the body card).
  List<EpisodeComment>? _commentList;
  bool _commentsFailed = false;
  bool _posting = false;
  final TextEditingController _commentDraft = TextEditingController();

  /// Watch party (0007): the room this player is in, if any. The
  /// host broadcasts play/pause/seek; members poll and follow.
  Room? _partyRoom;
  bool _partyBusy = false;

  /// Creator's choice for a new room; private (code-only) default.
  bool _partyPublic = false;
  Duration _partyDuration = const Duration(days: 1);
  bool _partyNotReady = false;
  Timer? _partyPoll;
  bool _partySwitchingEpisode = false;
  List<RoomMessage> _partyMessages = const [];
  final TextEditingController _partyCode = TextEditingController();
  final TextEditingController _partyDraft = TextEditingController();
  bool get _partyHost =>
      _partyRoom != null &&
      _partyRoom!.hostId == _rooms.me &&
      _partyRoom!.hostId.isNotEmpty;
  int get _currentEpisode =>
      _eps.isNotEmpty && _i < _eps.length ? _eps[_i].number : _startEpisode;

  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  static String get _kWatchedKey => AccountScope.key('player_watched_v1');
  static String get _kResumeKey => AccountScope.key('player_resume_v1');

  String get _title => widget.args?.title ?? '';
  int get _startEpisode => widget.args?.episode ?? 1;
  int? get _mediaId => widget.args?.mediaId;
  final int _accountRevision = AccountScope.revision;

  String get _animeKey => _mediaId != null ? '$_mediaId' : _title;
  Episode? get _ep => _eps.isEmpty ? null : _eps[_i];
  bool get _isLocal =>
      widget.args?.localFile != null && _ep?.number == _startEpisode;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    _b.addListener(_changed);
    _downloads.addListener(_rebuild);
    unawaited(_initBrightness());
    unawaited(_init().then((_) => _joinInitialRoom()));
  }

  Future<void> _initBrightness() async {
    try {
      _brightness = await ScreenBrightness.instance.application;
    } catch (_) {
      // No plugin (tests/web): the gesture still shows its hint and
      // the set call below fails soft the same way.
      _brightness ??= 0.5;
    }
  }

  @override
  void dispose() {
    _saveResume();
    _watchTimer?.cancel();
    _watchSheen.dispose();
    _watchBlink.dispose();
    _toastTimer?.cancel();
    _chromeTimer?.cancel();
    _upNextTimer?.cancel();
    _hintTimer?.cancel();
    if (_brightnessChanged) {
      // Application brightness is ours alone; hand it back.
      unawaited(
        ScreenBrightness.instance.resetApplicationScreenBrightness().catchError(
          (Object _) async {},
        ),
      );
    }
    _commentDraft.dispose();
    _partyPoll?.cancel();
    // Leaving the player leaves the room; a host leaving closes it
    // instead of leaving a ghost behind.
    final partyRoom = _partyRoom;
    if (partyRoom != null) {
      unawaited(_rooms.leave(partyRoom).catchError((Object _) {}));
    }
    _partyCode.dispose();
    _partyDraft.dispose();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _b.removeListener(_changed);
    _downloads.removeListener(_rebuild);
    _tick.dispose();
    _dlTick.dispose();
    _gestureHint.dispose();
    _episodesScroll.dispose();
    _b.dispose();
    super.dispose();
  }

  /// Download engine listener. Progress-only notifies (~4/s while a
  /// download runs) bump [_dlTick] so only the pre-play panel
  /// rebuilds; anything structural (item appears/leaves/completes,
  /// pause/fail, completed count for the episodes sheet badge) still
  /// rebuilds the screen.
  void _rebuild() {
    if (!mounted) return;
    final item = _dlItem;
    final structural = (
      item?.id,
      item?.paused,
      item?.failed,
      item?.finishing,
      _dlDone?.id,
      _downloads.completed.length,
      _downloads.active.length,
      _downloads.queued.length,
    );
    if (structural != _dlStructural) {
      _dlStructural = structural;
      setState(() {});
    } else {
      _dlTick.value++;
    }
  }

  void _syncTick() {
    _tick.value = _PlayerTick(
      position: _b.position,
      scrubPosition: _swipeTarget ?? _b.position,
      duration: _b.duration,
      buffered: _b.buffered,
    );
  }

  // ------------------------------------------------------------ lifecycle

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _failed = false;
      _unavailable = false;
      _finished = false;
    });
    if (_title.isEmpty) {
      setState(() {
        _loading = false;
        _unavailable = true;
      });
      return;
    }
    try {
      // Resume data loads beside the episode list, not before it:
      // it is only needed when playback starts.
      final persisted = _loadPersisted();
      if (widget.args?.localFile != null) {
        await persisted;
        // Downloaded episode: play from disk first, fill the episode
        // list from the backend in the background when it answers.
        _eps = [Episode(id: 'local:$_startEpisode', number: _startEpisode)];
        _i = 0;
        await _loadEpisode(play: false);
        unawaited(_fillEpisodesFromBackend());
      } else {
        _eps = await _source
            .episodes('${_mediaId ?? ''}')
            .timeout(const Duration(seconds: 95));
        if (_eps.isEmpty) throw const NoArabicSourceException();
        _i = _indexOfEpisode(_startEpisode);
        // Episode known: a queued watch tap moves honestly from
        // «نجهز الحلقة» to «نلقى النسخة العربية» right away.
        if (mounted) setState(() {});
        await persisted;
        await _loadEpisode(play: false);
      }
      _loadComments();
      if (_watchQueued && _variants.isNotEmpty) {
        unawaited(_watch());
      }
    } on NoArabicSourceException {
      // A queued watch tap ends with the honest state, not a timer
      // running behind the unavailable view.
      _watchQueued = false;
      _endWatchWait();
      if (mounted) {
        setState(() {
          _unavailable = true;
          _loading = false;
        });
      }
    } catch (_) {
      _watchQueued = false;
      _endWatchWait();
      if (mounted) {
        setState(() {
          _failed = true;
          _loading = false;
        });
      }
    } finally {
      if (mounted && _loading) setState(() => _loading = false);
    }
  }

  Future<void> _fillEpisodesFromBackend() async {
    try {
      final eps = await _source
          .episodes('${_mediaId ?? ''}')
          .timeout(const Duration(seconds: 95));
      if (!mounted || eps.isEmpty) return;
      setState(() {
        _eps = eps;
        _i = _indexOfEpisode(_startEpisode);
      });
    } catch (_) {
      // Offline with a downloaded episode: the single-episode list is
      // the honest state.
    }
  }

  int _indexOfEpisode(int number) {
    final at = _eps.indexWhere((e) => e.number == number);
    if (at >= 0) return at;
    return (number - 1).clamp(0, _eps.length - 1).toInt();
  }

  Future<void> _loadPersisted() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      if (_accountRevision != AccountScope.revision) return;
      final raw = _prefs!.getString(_kResumeKey);
      if (raw != null) {
        final all = jsonDecode(raw) as Map<String, dynamic>;
        final mine = all[_animeKey] as Map<String, dynamic>?;
        if (mine != null) {
          for (final e in mine.entries) {
            final secs = (e.value as num?)?.toInt() ?? 0;
            final epNum = int.tryParse(e.key) ?? 0;
            if (secs > 5 && epNum > 0) _resumeSecs[epNum] = secs;
          }
        }
      }
    } catch (_) {}
  }

  void _saveResume() {
    if (!Prefs.resumePlayback) return;
    if (_accountRevision != AccountScope.revision) return;
    final p = _prefs;
    if (p == null || _eps.isEmpty) return;
    try {
      final mine = Map<int, int>.from(_resumeSecs);
      if (_b.position > Duration.zero &&
          _b.duration > Duration.zero &&
          _b.duration - _b.position > const Duration(seconds: 10) &&
          !_markedCompleted.contains(_eps[_i].number)) {
        mine[_eps[_i].number] = _b.position.inSeconds;
      }
      final all = <String, dynamic>{};
      try {
        final raw = p.getString(_kResumeKey);
        if (raw != null) all.addAll(jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
      all[_animeKey] = {for (final e in mine.entries) '${e.key}': e.value};
      p.setString(_kResumeKey, jsonEncode(all));
    } catch (_) {}
  }

  // ------------------------------------------------------------- playback

  PlayableStream? get _current {
    if (_variants.isEmpty) return null;
    if (_quality != null) {
      final tier = _variants.where((v) => v.qualityKey == _quality).toList();
      if (tier.isNotEmpty) {
        // Same tier: a playable copy beats an IP-bound one, then the
        // serving provider's copy.
        for (final v in tier) {
          if (!v.ipBound && _provider != null && v.provider == _provider) {
            return v;
          }
        }
        for (final v in tier) {
          if (!v.ipBound) return v;
        }
        for (final v in tier) {
          if (_provider != null && v.provider == _provider) return v;
        }
        return tier.first;
      }
    }
    return playerDefaultVariant(
      _variants,
      dataSaver: Prefs.dataSaver,
      preferredQuality: Prefs.defaultQuality,
    );
  }

  List<String> get _qualityKeys {
    const order = ['auto', '1080p', '720p', '480p', '360p'];
    int rank(String k) {
      final i = order.indexOf(k);
      return i < 0 ? order.length : i;
    }

    final keys = <String>[];
    for (final v in _variants) {
      if (!keys.contains(v.qualityKey)) keys.add(v.qualityKey);
    }
    keys.sort((a, b) => rank(a).compareTo(rank(b)));
    return keys;
  }

  Future<void> _loadEpisode({bool play = true}) async {
    // A resume banner belongs to its episode only; never carry a
    // stale one across an episode switch.
    _resumeBannerSecs = null;
    _resumeBannerDismissed = false;
    _addonTried = false;
    _addonTrack = null;
    _addonTrackEpisode = null;
    _triedUrls.clear();
    _freshResolveTried = false;
    _errorHandledFor = null;
    _openingUrl = null;
    _introHandled = false;
    _intro = null;
    _introForEpisode = null;
    // Warm the AniList->MAL mapping while streams resolve; the
    // AniSkip call itself waits for the real duration (cut match).
    unawaited((widget.skipIntroSource ?? skipIntroSource).prefetch(_mediaId));
    _upNextDismissed = false;
    _resetUpNext();
    if (_isLocal) {
      _variants = [_localStream()];
    } else {
      _variants = _demoteIpBound(
        await _source.streams(_eps[_i]).timeout(const Duration(seconds: 95)),
      );
      if (_variants.isEmpty) throw const NoArabicSourceException();
    }
    final start = playerDefaultVariant(
      _variants,
      dataSaver: Prefs.dataSaver,
      preferredQuality: Prefs.defaultQuality,
    );
    _quality = start.qualityKey;
    _provider = start.provider.isEmpty ? null : start.provider;
    if (!play) return; // Pre-play choice: resolved, not opened.
    if (Prefs.externalPlayerChosen) {
      // Episode switch with an external player chosen: hand off
      // instead of opening internally; the gate stays up behind it.
      final outcome = await _tryExternal(start);
      if (outcome == _ExternalOutcome.opened) _recordOpen();
      if (outcome != _ExternalOutcome.playInternal) return;
    }
    _started = true;
    _recordOpen();
    await _playWithSubtitleFallback(start);
  }

  /// Playable variants first, IP-bound copies last, order otherwise
  /// preserved (the source already sorts this way; this keeps the
  /// rule true whatever order a source hands over).
  static List<PlayableStream> _demoteIpBound(List<PlayableStream> variants) => [
    for (final v in variants)
      if (!v.ipBound) v,
    for (final v in variants)
      if (v.ipBound) v,
  ];

  /// Every variant in hand failed to play: ask the source once more,
  /// fresh, before the honest error. The real source races every
  /// matched hit again, so a playable copy from another hit (or a
  /// newly cached answer) gets its chance; only URLs not already
  /// tried are returned, IP-bound still last. A downloaded episode
  /// never re-resolves online, and a failed/empty fresh answer
  /// simply leaves the honest «انقطع الاتصال» to show.
  Future<List<PlayableStream>> _reResolveFresh() async {
    final ep = _ep;
    if (_freshResolveTried || _isLocal || ep == null) return const [];
    _freshResolveTried = true;
    if (mounted) setState(() => _reResolving = true);
    try {
      final fresh = _demoteIpBound(
        await _source.streams(ep).timeout(const Duration(seconds: 95)),
      );
      final news = [
        for (final v in fresh)
          if (!_triedUrls.contains(v.url)) v,
      ];
      if (news.isEmpty) return const [];
      // The fresh answer is the episode's variant list now (quality
      // sheet, download pick, fallback order all read it).
      _variants = fresh;
      return news;
    } catch (_) {
      return const [];
    } finally {
      if (mounted) setState(() => _reResolving = false);
    }
  }

  void _recordOpen() {
    final ep = _ep;
    if (ep == null) return;
    try {
      // Started only: moves the resume pointer/library status.
      // Opening (or half-watching) an episode never marks it — or
      // any following episode — as watched. Marking happens in
      // _markCompleted at the completion threshold.
      recordProgress(
        Media(_title, widget.args?.cover ?? '', id: _mediaId),
        manga: false,
        position: '${ep.number}',
      );
    } catch (_) {}
  }

  Future<void> _prepareArabicSubtitle(PlayableStream s) async {
    if (_subsOn && !s.hardsub && !s.subtitles.any((t) => t.lang == 'ar')) {
      if (await _addonArabicTrack() == null) {
        throw const _SubtitleLoadException();
      }
    }
  }

  Future<void> _play(PlayableStream s) async {
    // Raw video never opens before Arabic addon subtitles are in
    // hand: no Arabic track resolved = honest failure, no raw frames.
    if (_subsOn && !s.hardsub && !s.subtitles.any((t) => t.lang == 'ar')) {
      final addon = await _addonArabicTrack();
      if (addon == null) throw const _SubtitleLoadException();
    }
    // «إلغاء» while preparing: never open at all.
    if (_watchCancelRequested) throw const _WatchCancelledException();
    _triedUrls.add(s.url);
    _openingUrl = s.url;
    _errorHandledFor = null;
    await _b.open(s);
    // «إلغاء» while opening: pause the copy that just opened and
    // play nothing — the gate is already back on screen.
    if (_watchCancelRequested) {
      try {
        await _b.pause();
      } catch (_) {}
      throw const _WatchCancelledException();
    }
    if (_b.error != null) throw StateError('stream open failed');
    await _applySub(s);
    _b.setSubtitleStyle(size: _subSize, bg: _subBg, pos: _subPos);
    await _b.play();
    if (Prefs.defaultSpeed != 1) await _b.setRate(Prefs.defaultSpeed);
    final resume = Prefs.resumePlayback
        ? _resumeSecs.remove(_eps[_i].number)
        : null;
    if (resume != null && resume > 30 && !_resumeBannerDismissed) {
      _resumeBannerSecs = resume;
    }
    if (resume != null && resume > 5) {
      _pendingResume = Duration(seconds: resume);
      if (_b.ready && _b.duration > Duration.zero) {
        final target = _pendingResume!;
        _pendingResume = null;
        try {
          await _b.seekTo(target);
        } catch (_) {}
      }
    }
    _armChromeTimer();
  }

  /// Attach [s]'s Arabic subtitles. Hardsub needs nothing; a softsub
  /// variant must end up with its Arabic track loaded or this throws
  /// [_SubtitleLoadException] — the old catch-all here is what let a
  /// softsub episode play with no subtitles at all. The one exception
  /// is the user toggling captions off themselves. A non-Arabic track
  /// is never attached as a substitute.
  Future<void> _applySub(PlayableStream s) async {
    if (s.hardsub || !_subsOn) {
      try {
        await _b.setSubtitle(null);
      } catch (_) {}
      return;
    }
    SubtitleTrack? track;
    for (final t in s.subtitles) {
      if (t.lang == 'ar') track = t;
    }
    if (track != null) {
      try {
        await _b.setSubtitle(track);
        return;
      } catch (_) {
        // The variant's own Arabic track failed to load; the user's
        // subtitle addons get their chance before this variant is
        // given up on. The CC button and its sheet are unchanged —
        // only where the Arabic track comes from differs.
      }
    }
    final addon = await _addonArabicTrack();
    if (addon != null) {
      try {
        await _b.setSubtitle(addon);
        return;
      } catch (_) {}
    }
    // No Arabic file anywhere: speech-to-text the episode audio
    // into timed Arabic (server-side Whisper, cached). Direct
    // files only — an HLS playlist is not an audio file.
    final audioUrl = s.externalAudioUrl ?? (s.isM3u8 ? null : s.url);
    if (audioUrl != null && backendClient.isConfigured) {
      final srt = await backendClient.transcribeArabicSrt(
        audioUrl: audioUrl,
        anilistId: (_mediaId != null && _mediaId! > 0) ? _mediaId : null,
      );
      if (srt != null) {
        try {
          await _b.setSubtitle(
            SubtitleTrack(
              lang: 'ar',
              label: 'العربية',
              loadSrt: () async => srt,
            ),
          );
          return;
        } catch (_) {}
      }
    }
    throw const _SubtitleLoadException();
  }

  /// Arabic subtitles from the user's installed addons for the
  /// current episode, or null when no addon can provide them
  /// (none installed/enabled, no id form they accept, no Arabic
  /// file, auto-translate off or unavailable). English files are
  /// only ever auto-translate input, never attached as-is; a null
  /// here keeps the honest failure instead of raw video.
  Future<SubtitleTrack?> _addonArabicTrack() async {
    final episode = _currentEpisode;
    if (_addonTried && _addonTrackEpisode == episode) return _addonTrack;
    _addonTried = true;
    _addonTrackEpisode = episode;
    _addonTrack = null;
    final engine = widget.subtitleEngine ?? subtitleAddonEngine;
    try {
      final installed = await engine.installed();
      if (!installed.any((a) => a.enabled)) return null;
      String? imdbId;
      int? kitsuId;
      int? malId;
      int? season;
      final mediaId = _mediaId;
      // External-id mapping keys on a positive AniList id only;
      // synthetic/Jikan negative ids skip it (addons that accept
      // other id forms still get their chance below).
      if (mediaId != null && mediaId > 0 && backendClient.isConfigured) {
        try {
          final ids = await backendClient
              .subtitleIds(mediaId)
              .timeout(const Duration(seconds: 15));
          imdbId = ids['imdb_id'] as String?;
          kitsuId = (ids['kitsu_id'] as num?)?.toInt();
          malId = (ids['mal_id'] as num?)?.toInt();
          season =
              (ids['season'] as num?)?.toInt() ??
              (ids['season_number'] as num?)?.toInt();
        } catch (_) {
          // Mapping unavailable: addons that accept an AniList id
          // can still answer; the rest are skipped honestly.
        }
      }
      // Correct season for IMDb-style ids: the backend mapping when
      // it knows, else the season marker in the work's own titles
      // ("Season 2" / "2nd Season" / trailing number). Never a
      // fixed season 1 for a sequel — that fetched the wrong
      // season's subtitles.
      season ??= [
        _title,
        ...?widget.args?.altTitles,
        ...?widget.altTitles,
      ].map((t) => canonicalTitle(t).$2).fold<int>(1, (a, b) => a > b ? a : b);
      final autoTranslate = await engine.store.autoTranslateEnabled();
      _addonTrack = await engine
          .arabicTrackFor(
            SubtitleQuery.episode(
              episode: episode,
              season: season,
              imdbId: imdbId,
              kitsuId: kitsuId,
              malId: malId,
              anilistId: (mediaId != null && mediaId > 0) ? mediaId : null,
            ),
            autoTranslate: autoTranslate,
          )
          .timeout(const Duration(seconds: 45), onTimeout: () => null);
    } catch (_) {
      _addonTrack = null;
    }
    return _addonTrack;
  }

  /// Play [start], failing over silently to the next Arabic variant
  /// when a copy cannot open or its softsub track cannot be loaded
  /// (IP-bound copies last). When every variant in hand has failed,
  /// one fresh re-resolution ([_reResolveFresh]: every matched hit
  /// races again) is tried before this throws and the screen shows
  /// its honest «انقطع الاتصال» with retry — never raw video, never
  /// an English fallback. A watch cancel stops everything at once.
  Future<void> _playWithSubtitleFallback(PlayableStream start) async {
    var order = [
      start,
      ..._demoteIpBound([
        for (final v in _variants)
          if (v.url != start.url) v,
      ]),
    ];
    Object? lastError;
    while (true) {
      for (final v in order) {
        _quality = v.qualityKey;
        _provider = v.provider.isEmpty ? null : v.provider;
        try {
          await _play(v);
          return;
        } on _WatchCancelledException {
          rethrow;
        } catch (e) {
          lastError = e;
          try {
            await _b.pause();
          } catch (_) {}
          continue;
        }
      }
      if (_watchCancelRequested) throw const _WatchCancelledException();
      final fresh = await _reResolveFresh();
      if (fresh.isEmpty) break;
      if (_watchCancelRequested) throw const _WatchCancelledException();
      order = fresh;
    }
    throw lastError ?? const _SubtitleLoadException();
  }

  void _changed() {
    if (!mounted) return;
    if (_pendingResume != null && _b.ready && _b.duration > Duration.zero) {
      final target = _pendingResume!;
      _pendingResume = null;
      _b.seekTo(target);
    }
    // Real OP timestamps: fetch once the duration is known, then
    // auto-skip (toggle on, default off) only from inside the
    // actual opening — a cold open before it plays untouched.
    _maybeFetchIntro();
    _maybeAutoSkipIntro();
    if (_b.playing &&
        _b.position > Duration.zero &&
        _b.position.inSeconds - _lastSavedSecond >= 15) {
      _lastSavedSecond = _b.position.inSeconds;
      _saveResume();
    }
    // The switched-to quality is genuinely playing past the switch
    // point: the revert guard has done its job.
    final guard = _switchGuard;
    if (guard != null &&
        _b.error == null &&
        _b.playing &&
        _b.position > guard.pos + const Duration(seconds: 10)) {
      _switchGuard = null;
    }
    // Engine failure on a fresh variant: silently try the next one.
    // While a watch tap is opening, _playWithSubtitleFallback owns
    // that failover — racing it from here would open two copies.
    // A failure on a just-switched quality reverts to the previous
    // working quality first (see _switchGuard).
    if (_b.error != null &&
        !_switching &&
        !_starting &&
        !_loading &&
        !_autoFallbackBusy &&
        _variants.isNotEmpty &&
        _errorHandledFor != _openingUrl) {
      _errorHandledFor = _openingUrl;
      if (guard != null && _openingUrl == guard.targetUrl) {
        _switchGuard = null;
        _revertQualitySwitch(guard);
      } else {
        _tryNextVariant();
      }
    }
    // Completion threshold: reaching 90% (credits) marks exactly
    // this episode watched, even if the user exits before the
    // engine's own completed event. Below it — half an episode —
    // nothing is marked.
    // «تعليم كمُشاهدة عند 90%» off: the threshold does not mark;
    // only the engine's real completion does.
    if (Prefs.markWatched90 &&
        _eps.isNotEmpty &&
        episodeReachedCompletion(
          position: _b.position,
          duration: _b.duration,
        )) {
      _markCompleted(_i);
    }
    if (_b.completed) {
      _onCompleted();
    } else if (_upNextTimer != null) {
      _resetUpNext();
    }
    // Tick isolation: position/duration/buffered go to the small
    // listeners; a full rebuild happens only when something the rest
    // of the screen reads actually changed. durationMinutes covers
    // the body card's «N دقيقة», inIntro the skip pill, markedCount
    // the episodes sheet's watched badge, resumeBannerSecs/quality
    // values mutated outside setState by the play path.
    _syncTick();
    final structural = (
      _b.playing,
      _b.buffering,
      _b.ready,
      _b.completed,
      _b.error,
      _b.rate,
      _inIntro,
      _b.duration.inMinutes,
      _markedCompleted.length,
      _resumeBannerSecs,
      _quality,
      _i,
      _variants.length,
      _finished,
      _upNextFor,
    );
    if (structural != _structural) {
      _structural = structural;
      setState(() {});
    }
  }

  void _maybeFetchIntro() {
    if (_introFetchBusy || _introForEpisode == _currentEpisode) return;
    if (!_started || !_b.ready || _b.duration <= Duration.zero) return;
    final episode = _currentEpisode;
    _introFetchBusy = true;
    (widget.skipIntroSource ?? skipIntroSource)
        .introFor(
          anilistId: _mediaId,
          episode: episode,
          episodeLength: _b.duration,
        )
        .then((interval) {
          _introFetchBusy = false;
          if (!mounted || episode != _currentEpisode) return;
          setState(() {
            _intro = interval;
            _introForEpisode = episode;
          });
          _maybeAutoSkipIntro();
        })
        .catchError((Object _) {
          // The source already fails honest-null; this only guards a
          // throwing seam so _changed cannot loop network calls.
          _introFetchBusy = false;
          _introForEpisode = episode;
        });
  }

  void _maybeAutoSkipIntro() {
    final intro = _intro;
    if (intro == null ||
        _introHandled ||
        !Prefs.skipIntro ||
        _pendingResume != null ||
        !intro.contains(_b.position)) {
      return;
    }
    _introHandled = true;
    _b.seekTo(intro.end);
    _partyBroadcastSoon();
  }

  void _onCompleted() {
    if (_eps.isEmpty) return;
    _markCompleted(_i);
    if (_i < _eps.length - 1) {
      if (!_upNextDismissed && _upNextFor != _i) {
        _upNextFor = _i;
        if (Prefs.autoplayNext) {
          _upNextIn = 5;
          _upNextTimer?.cancel();
          _upNextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
            if (!mounted) return;
            if (_upNextIn <= 1) {
              _go(_i + 1);
            } else {
              setState(() => _upNextIn--);
            }
          });
        }
      }
    } else if (!_finished) {
      _finished = true;
    }
    // Auto-delete a downloaded episode after watching it to the end.
    if (_downloads.settings.autoDelete) {
      _downloads.deleteCompletedFor(
        DownloadKind.episode,
        _title,
        _eps[_i].number,
        mediaId: _mediaId,
      );
    }
  }

  /// Marks exactly the episode at [index] watched. Called only at
  /// the completion threshold (90%) or on engine completion — never
  /// on open. The resume pointer then advances to the next episode
  /// as a *started* pointer only, so Continue offers it without
  /// marking it (or anything after it) watched. The old code
  /// recorded the next episode as progress, which marked it watched
  /// too.
  void _markCompleted(int index) {
    if (index < 0 || index >= _eps.length) return;
    final episode = _eps[index].number;
    if (!_markedCompleted.add(episode)) return;
    // بتلات ساكورا: +10 for this episode (server dedupes the unit),
    // +50 when it completes the whole work. Silent in the player.
    unawaited(
      RewardsRepository.instance.earn(
        'episode',
        '${_mediaId ?? _title}:$episode',
      ),
    );
    if (index == _eps.length - 1) {
      unawaited(
        RewardsRepository.instance.earn('complete', '${_mediaId ?? _title}'),
      );
    }
    _resumeSecs.remove(episode);
    final media = Media(_title, widget.args?.cover ?? '', id: _mediaId);
    try {
      if (index == _eps.length - 1) {
        markAnimeCompleted(media, lastEpisodeNumber: episode);
      } else {
        recordProgress(
          media,
          manga: false,
          position: '$episode',
          completed: true,
        );
        // Resume pointer only — not a watched mark for the next ep.
        recordProgress(
          media,
          manga: false,
          position: '${_eps[index + 1].number}',
        );
      }
    } catch (_) {}
    // Player-owned watched set (shared with the old player).
    try {
      final p = _prefs;
      if (p != null) {
        final all = <String, dynamic>{};
        final raw = p.getString(_kWatchedKey);
        if (raw != null) all.addAll(jsonDecode(raw) as Map<String, dynamic>);
        final mine = <int>{
          for (final n in (all[_animeKey] as List? ?? const []))
            (n as num).toInt(),
          _eps[index].number,
        };
        all[_animeKey] = mine.toList()..sort();
        p.setString(_kWatchedKey, jsonEncode(all));
      }
    } catch (_) {}
  }

  bool _isWatched(int episodeNumber) {
    final id = _mediaId;
    // An explicit eye-unmark in Details wins over both sets.
    if (id != null && historyStore.isUnwatched(id, episodeNumber)) {
      return false;
    }
    if (id != null && historyStore.isWatched(id, episodeNumber)) return true;
    try {
      final raw = _prefs?.getString(_kWatchedKey);
      if (raw == null) return false;
      final all = jsonDecode(raw) as Map<String, dynamic>;
      return (all[_animeKey] as List? ?? const []).contains(episodeNumber);
    } catch (_) {
      return false;
    }
  }

  Future<void> _go(int i) async {
    if (i < 0 || i >= _eps.length || i == _i) return;
    _saveResume();
    _pendingResume = null;
    _switchGuard = null;
    _watchQueued = false;
    _watchHint = null;
    _endWatchWait();
    setState(() {
      _i = i;
      _finished = false;
      _sheet = null;
      _loading = true;
      _failed = false;
      _unavailable = false;
      _commentList = null;
    });
    try {
      await _loadEpisode();
      _loadComments();
    } on NoArabicSourceException {
      if (mounted) setState(() => _unavailable = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
      _partyBroadcastSoon();
    }
  }

  /// Waits for the real outcome of an open: mpv's open() returns
  /// before the stream proves itself, and its failure arrives
  /// asynchronously on the error stream. Success is ready with a
  /// known duration and the resume seek landed; failure is an
  /// engine error, or nothing proven within the stall window.
  Future<bool> _waitOpenOutcome(Duration resumePos) async {
    bool proven() =>
        _b.error == null &&
        _b.ready &&
        _b.duration > Duration.zero &&
        (resumePos == Duration.zero ||
            _b.position >= resumePos - const Duration(seconds: 2));
    if (_b.error != null) return false;
    if (proven()) return true;
    final done = Completer<bool>();
    void check() {
      if (done.isCompleted) return;
      if (_b.error != null) {
        done.complete(false);
      } else if (proven()) {
        done.complete(true);
      }
    }

    _b.addListener(check);
    final poll = Timer.periodic(const Duration(milliseconds: 250), (_) {
      check();
    });
    final timeout = Timer(const Duration(seconds: 25), () {
      if (!done.isCompleted) done.complete(_b.error == null && proven());
    });
    try {
      return await done.future;
    } finally {
      poll.cancel();
      timeout.cancel();
      _b.removeListener(check);
    }
  }

  /// Opens [v] at [pos] with the user's speed/pause/subtitle state
  /// restored, and throws unless the stream actually proves itself
  /// (see [_waitOpenOutcome]).
  Future<void> _openVariantAt(
    PlayableStream v, {
    required Duration pos,
    required double rate,
    required bool wasPlaying,
  }) async {
    _triedUrls.add(v.url);
    _openingUrl = v.url;
    _errorHandledFor = null;
    // Seek issued right after open is dropped while the new stream
    // buffers (quality switch restarted from 0). Park the position;
    // _changed seeks once ready+duration are known.
    if (pos > Duration.zero) _pendingResume = pos;
    await _prepareArabicSubtitle(v);
    await _b.open(v);
    if (_b.error != null) throw StateError('stream open failed');
    await _applySub(v);
    // A fresh open resets rate/style in the engine: restore the
    // user's speed and subtitle look, and their pause state.
    _b.setSubtitleStyle(size: _subSize, bg: _subBg, pos: _subPos);
    if (rate != 1) await _b.setRate(rate);
    if (wasPlaying) {
      await _b.play();
    } else {
      await _b.pause();
    }
    if (!await _waitOpenOutcome(pos)) {
      throw StateError('stream did not prove itself');
    }
  }

  /// A switched-to quality failed (possibly seconds after it looked
  /// fine): reopen the previously-working quality at the saved
  /// position. Only if that also fails does the honest error show,
  /// still carrying the saved position for retry.
  Future<void> _revertQualitySwitch(
    ({
      PlayableStream previous,
      String targetUrl,
      Duration pos,
      double rate,
      bool wasPlaying,
    })
    guard,
  ) async {
    if (_switching) return;
    final previous = guard.previous;
    if (mounted) {
      setState(() {
        _switching = true;
        _quality = previous.qualityKey;
        _provider = previous.provider.isEmpty ? null : previous.provider;
      });
    }
    try {
      await _openVariantAt(
        previous,
        pos: guard.pos,
        rate: guard.rate,
        wasPlaying: guard.wasPlaying,
      );
      if (mounted) setState(() => _failed = false);
      _showToast('تعذّر تبديل الجودة، عُدنا للجودة السابقة');
    } catch (_) {
      if (guard.pos > Duration.zero) _pendingResume = guard.pos;
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _switching = false);
    }
  }

  Future<void> _switchQuality(String qualityKey) async {
    if (_switching) return;
    final previous = _current;
    // Same source's other tier first — it was just serving this
    // episode — then any playable copy; a playable container beats
    // an MKV (the iOS rule), and an IP-bound copy is last.
    final tier = _variants.where((v) => v.qualityKey == qualityKey).toList();
    int rank(PlayableStream v) =>
        (previous != null && v.provider == previous.provider ? 0 : 4) +
        (v.ipBound ? 2 : 0) +
        (v.isMkv ? 1 : 0);
    tier.sort((a, b) => rank(a).compareTo(rank(b)));
    final target = tier.firstOrNull;
    if (target == null || target == previous) {
      setState(() => _quality = qualityKey);
      return;
    }
    final next = target;
    final wasPlaying = _b.playing;
    final rate = _b.rate;
    // The parked resume wins over a position an earlier failed open
    // already reset to zero.
    final parked = _pendingResume;
    final pos = (parked != null && parked > _b.position) ? parked : _b.position;
    _switchGuard = null;
    setState(() {
      _switching = true;
      _quality = next.qualityKey;
      _provider = next.provider.isEmpty ? null : next.provider;
    });
    try {
      await _openVariantAt(next, pos: pos, rate: rate, wasPlaying: wasPlaying);
      if (mounted) setState(() => _failed = false);
      // The stream proved itself, but a dead segment host can still
      // surface seconds later: keep the revert guard armed until
      // playback genuinely progresses past the switch point.
      if (previous != null) {
        _switchGuard = (
          previous: previous,
          targetUrl: next.url,
          pos: pos,
          rate: rate,
          wasPlaying: wasPlaying,
        );
      }
    } catch (_) {
      if (previous != null) {
        // _switching is still true here; hand over to the revert
        // path, which owns the flag from now on.
        _switching = false;
        await _revertQualitySwitch((
          previous: previous,
          targetUrl: next.url,
          pos: pos,
          rate: rate,
          wasPlaying: wasPlaying,
        ));
      } else {
        if (pos > Duration.zero) _pendingResume = pos;
        if (mounted) setState(() => _failed = true);
        _showToast('تعذّر تبديل الجودة');
      }
    } finally {
      if (mounted && _switching) {
        setState(() => _switching = false);
        if (_b.error != null) _changed();
      }
    }
  }

  Future<bool> _tryNextVariant() async {
    if (_autoFallbackBusy) return false;
    _autoFallbackBusy = true;
    try {
      while (true) {
        PlayableStream? next;
        for (final v in _demoteIpBound(_variants)) {
          if (!_triedUrls.contains(v.url)) {
            next = v;
            break;
          }
        }
        if (next == null) {
          // Every copy in hand failed: one fresh re-resolution
          // (other matched hits race again) before the honest
          // «انقطع الاتصال».
          final fresh = await _reResolveFresh();
          if (fresh.isNotEmpty) continue;
          final parked = _pendingResume;
          if (parked != null && parked > _b.position) {
            _pendingResume = parked;
          } else if (_b.position > Duration.zero) {
            _pendingResume = _b.position;
          }
          if (mounted) setState(() => _failed = true);
          return false;
        }
        final candidate = next;
        final parked = _pendingResume;
        final pos = (parked != null && parked > _b.position)
            ? parked
            : _b.position;
        final rate = _b.rate;
        final wasPlaying = _b.playing || _started;
        try {
          setState(() {
            _quality = candidate.qualityKey;
            _provider = candidate.provider.isEmpty ? null : candidate.provider;
          });
          _triedUrls.add(candidate.url);
          _openingUrl = candidate.url;
          _errorHandledFor = null;
          await _prepareArabicSubtitle(candidate);
          await _b.open(candidate);
          if (_b.error != null) throw StateError('stream open failed');
          await _applySub(candidate);
          _b.setSubtitleStyle(size: _subSize, bg: _subBg, pos: _subPos);
          if (rate != 1) await _b.setRate(rate);
          if (wasPlaying) await _b.play();
          if (pos > const Duration(seconds: 5)) {
            _pendingResume = pos;
          }
          if (mounted) setState(() => _failed = false);
          return true;
        } on _SubtitleLoadException {
          // Raw playback is not an option: pause and try the next
          // Arabic variant instead of giving up or playing bare.
          try {
            await _b.pause();
          } catch (_) {}
          continue;
        } catch (_) {
          continue;
        }
      }
    } finally {
      _autoFallbackBusy = false;
    }
  }

  Future<void> _retry() async {
    // A manual retry is a new open attempt: it earns its own single
    // fresh re-resolution if every copy fails again.
    _freshResolveTried = false;
    _watchQueued = false;
    _watchHint = null;
    _endWatchWait();
    setState(() {
      _failed = false;
      _unavailable = false;
      _loading = true;
      _chrome = true;
    });
    try {
      if (Prefs.externalPlayerChosen && _variants.isNotEmpty) {
        final outcome = await _tryExternal(_current!);
        if (outcome == _ExternalOutcome.opened) _recordOpen();
        if (outcome != _ExternalOutcome.playInternal) return;
      }
      if (_variants.isNotEmpty &&
          _variants.any((v) => !_triedUrls.contains(v.url))) {
        if (await _tryNextVariant()) return;
      }
      if (_variants.isEmpty) {
        await _init();
        return;
      }
      // Every copy gets a fresh chance, current first — retry used
      // to reopen only the copy that just failed.
      _triedUrls.clear();
      _started = true;
      await _playWithSubtitleFallback(_current!);
    } on NoArabicSourceException {
      if (mounted) setState(() => _unavailable = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  PlayableStream? get _lowerQuality {
    final cur = _current;
    if (cur == null || cur.isAdaptive) return null;
    const order = ['1080p', '720p', '480p', '360p'];
    final i = order.indexOf(cur.qualityKey);
    if (i < 0) return null;
    for (var k = i + 1; k < order.length; k++) {
      for (final v in _variants) {
        if (v.qualityKey == order[k]) return v;
      }
    }
    return null;
  }

  void _resetUpNext() {
    _upNextTimer?.cancel();
    _upNextTimer = null;
    _upNextFor = -1;
    _upNextIn = 0;
  }

  void _dismissUpNext() {
    _upNextTimer?.cancel();
    _upNextTimer = null;
    _upNextDismissed = true;
    setState(() {});
  }

  // -------------------------------------------------------------- comments

  Future<void> _loadComments() async {
    final id = _mediaId;
    final ep = _ep;
    if (id == null || ep == null) return;
    final forEpisode = ep.number;
    try {
      final list = await _comments.list(id, 'episode', '$forEpisode');
      if (mounted && _ep?.number == forEpisode) {
        setState(() {
          _commentList = list;
          _commentsFailed = false;
        });
      }
    } catch (_) {
      if (mounted && _ep?.number == forEpisode) {
        setState(() => _commentsFailed = true);
      }
    }
  }

  Future<void> _postComment() async {
    final id = _mediaId;
    final ep = _ep;
    final body = _commentDraft.text.trim();
    if (id == null || ep == null || body.isEmpty || _posting) return;
    setState(() => _posting = true);
    try {
      await _comments.post(id, 'episode', '${ep.number}', body);
      _commentDraft.clear();
      await _loadComments();
    } catch (e) {
      _showToast(moderationErrorAr(e) ?? 'تعذّر نشر التعليق');
    } finally {
      if (mounted) setState(() => _posting = false);
    }
  }

  // ------------------------------------------------- pre-play / download

  /// The in-flight download for this episode, from the real engine.
  DownloadItem? get _dlItem {
    final ep = _ep;
    if (ep == null) return null;
    for (final item in [..._downloads.active, ..._downloads.queued]) {
      if (downloadMatches(
        item,
        DownloadKind.episode,
        _title,
        ep.number,
        mediaId: _mediaId,
      )) {
        return item;
      }
    }
    return null;
  }

  DownloadItem? get _dlDone {
    final ep = _ep;
    if (ep == null) return null;
    return _downloads.completedFor(
      DownloadKind.episode,
      _title,
      ep.number,
      mediaId: _mediaId,
    );
  }

  /// The downloaded episode as a playable stream, honestly: hardsub
  /// only when the download really is burned-in, the saved Arabic
  /// SRT attached when there is one, and neither claimed when a
  /// legacy download has no Arabic track (addon Arabic or the
  /// honest failure then applies, exactly like a raw stream).
  PlayableStream _localStream([DownloadItem? done]) {
    final args = widget.args;
    final subtitlePath = done?.subtitlePath ?? args?.localSubtitlePath;
    final hardsub = done?.hardsub ?? args?.localHardsub ?? false;
    return PlayableStream(
      url: done?.filePath ?? args!.localFile!,
      audio: AudioKind.sub,
      quality: done?.quality ?? args?.localQuality ?? '',
      hardsub: hardsub,
      rawVideo: !hardsub && subtitlePath == null,
      externalAudioUrl: done?.audioPath ?? args?.localAudioPath,
      subtitles: [
        if (!hardsub && subtitlePath != null)
          SubtitleTrack(
            lang: 'ar',
            label: 'العربية',
            loadSrt: () => File(subtitlePath).readAsString(),
          ),
      ],
    );
  }

  bool get _downloaded => _isLocal || _dlDone != null;

  // ------------------------------------------------------- external player

  ExternalPlayerLauncher get _externalLauncher =>
      widget.externalLauncher ?? const ExternalPlayerLauncher();

  /// Hands the episode to the chosen external player, resolving the
  /// stream and Arabic subtitles exactly as the internal player
  /// would: the preferred variant already carries the default
  /// quality / data-saver choice, Arabic is mandatory (burned in or
  /// a track the external player can receive), and addon /
  /// speech-to-text Arabic is fetched before giving up — the same
  /// order [_applySub] uses. No provider name ever leaves the app.
  ///
  /// Throws [_SubtitleLoadException] when no Arabic exists anywhere
  /// (the honest failure, same as internal). Otherwise returns
  /// opened / cancelled / playInternal (the user's fallback tap).
  Future<_ExternalOutcome> _tryExternal(PlayableStream preferred) async {
    final launcher = _externalLauncher;
    final isIOS = launcher.isIOS;
    final choice = externalChoiceForPlatform(
      ExternalPlayerChoiceName.fromStored(Prefs.externalPlayer),
      isIOS: isIOS,
    );
    // A downloaded episode is the only variant there is (its file
    // path is not a stream URL); a resolved episode offers every
    // real tier to the planner.
    final isLocalFile =
        !preferred.url.startsWith('http://') &&
        !preferred.url.startsWith('https://');
    final variants = (_variants.isEmpty || isLocalFile)
        ? [preferred]
        : _variants;
    var candidates = variants;
    var plan = planExternalHandoff(
      variants: candidates,
      preferred: preferred,
      isIOS: isIOS,
      subsOn: _subsOn,
      choice: choice,
    );
    String? addonSrt;
    if (plan.kind != ExternalHandoffKind.open && _subsOn) {
      // Arabic may exist only as content: a track with no URL, the
      // user's addons, or speech-to-text — internal order. Android
      // can receive it as a file; iOS schemes cannot, so there it
      // only proves Arabic exists and the prompt offers internal.
      final content = await _arabicSubtitleContent(preferred);
      if (content != null && content.isNotEmpty) {
        addonSrt = content;
        plan = planExternalHandoff(
          variants: candidates,
          preferred: preferred,
          isIOS: isIOS,
          subsOn: _subsOn,
          addonSrt: addonSrt,
          choice: choice,
        );
      }
    }
    // Bare-fetch probe: a header-free payload can still be gated
    // by the CDN (the internal player survives via its loopback
    // proxy; Infuse/VLC opening the raw URL got a 403). A variant
    // the probe proves gated is dropped and the next real tier
    // gets its chance; only an explicit refusal blocks the open.
    // A proxied open (through the other server, Altare) is probed
    // strictly end-to-end — playlist plus first segment, or a
    // file range — so a peer that is down or not updated yet
    // falls back to the internal prompt here, never to an error
    // inside Infuse/VLC.
    while (plan.kind == ExternalHandoffKind.open && plan.stream != null) {
      final verdict = await probeExternalStream(
        plan.stream!,
        openUrl: plan.viaProxy ? plan.openUrl : null,
        strict: plan.viaProxy,
      );
      if (_watchCancelRequested) throw const _WatchCancelledException();
      if (verdict != ExternalProbe.gated) break;
      candidates = [
        for (final v in candidates)
          if (v.url != plan.stream!.url) v,
      ];
      if (candidates.isEmpty) {
        plan = const ExternalHandoff(
          kind: ExternalHandoffKind.streamNotShareable,
        );
        break;
      }
      plan = planExternalHandoff(
        variants: candidates,
        preferred: candidates.first,
        isIOS: isIOS,
        subsOn: _subsOn,
        addonSrt: addonSrt,
        choice: choice,
      );
    }
    if (_watchCancelRequested) throw const _WatchCancelledException();
    switch (plan.kind) {
      case ExternalHandoffKind.noArabic:
        throw const _SubtitleLoadException();
      case ExternalHandoffKind.subtitleNotShareable:
        final internal = await _askExternalFallback(
          title: 'الترجمة ما توصلش للمشغّل الخارجي',
          body:
              'ترجمة الحلقة العربية متوفرة داخل Anivio بس، والمشغّل '
              'الخارجي ما يقدرش يستلمها. شغّلها بالمشغّل الداخلي '
              'عشان تشوفها بالعربي.',
        );
        return internal
            ? _ExternalOutcome.playInternal
            : _ExternalOutcome.cancelled;
      case ExternalHandoffKind.streamNotShareable:
        final internal = await _askExternalFallback(
          title: 'رابط الحلقة ما يفتحش برا التطبيق',
          body:
              'رابط الحلقة هذا يحتاج جلسة Anivio عشان يشتغل، '
              'والمشغّل الخارجي ما يقدرش يستلمها، فحيطلع لك خطأ. '
              'شغّلها بالمشغّل الداخلي توا.',
        );
        return internal
            ? _ExternalOutcome.playInternal
            : _ExternalOutcome.cancelled;
      case ExternalHandoffKind.open:
        break;
    }
    final resumeSecs = Prefs.resumePlayback
        ? _resumeSecs[_currentEpisode]
        : null;
    final result = await launcher.open(
      choice,
      handoff: plan,
      title: '$_title — الحلقة $_currentEpisode',
      // The saved position travels where the player accepts it
      // (Android); nothing is marked watched or progressed here —
      // external players do not report a stop position back.
      positionMs: resumeSecs != null && resumeSecs > 5
          ? resumeSecs * 1000
          : null,
    );
    switch (result) {
      case ExternalOpenResult.opened:
        _showToast('فتحنا الحلقة في المشغّل الخارجي');
        return _ExternalOutcome.opened;
      case ExternalOpenResult.notInstalled:
        final install = choice == ExternalPlayerChoice.auto
            ? ExternalPlayerChoice.vlc
            : choice;
        final internal = await _askExternalFallback(
          title: 'المشغّل مش مثبّت',
          body: choice == ExternalPlayerChoice.auto
              ? 'ما لقينا مشغّل خارجي مثبّت على جهازك. ثبّت '
                    '${install.label} ونفتحوا الحلقة فيه، ولا شغّلها '
                    'بالمشغّل الداخلي توا.'
              : 'اخترت ${choice.label}، وهو مش مثبّت على جهازك. '
                    'ثبّته ونفتحوا الحلقة فيه، ولا شغّلها بالمشغّل '
                    'الداخلي توا.',
          install: install,
        );
        return internal
            ? _ExternalOutcome.playInternal
            : _ExternalOutcome.cancelled;
      case ExternalOpenResult.failed:
        final internal = await _askExternalFallback(
          title: 'ما قدرناش نفتحوا المشغّل الخارجي',
          body:
              'صارت مشكلة واحنا نفتحوا المشغّل الخارجي. '
              'جرّب المشغّل الداخلي توا.',
        );
        return internal
            ? _ExternalOutcome.playInternal
            : _ExternalOutcome.cancelled;
    }
  }

  /// Arabic subtitle content for the external handoff, in the
  /// internal player's order: the preferred variant's own Arabic
  /// track, the user's addons, then speech-to-text of the episode
  /// audio. Null when no Arabic exists anywhere.
  Future<String?> _arabicSubtitleContent(PlayableStream preferred) async {
    for (final t in preferred.subtitles) {
      if (t.lang == 'ar') {
        try {
          final srt = await t.loadSrt().timeout(const Duration(seconds: 30));
          if (srt.isNotEmpty) return srt;
        } catch (_) {}
      }
    }
    final addon = await _addonArabicTrack();
    if (addon != null) {
      try {
        final srt = await addon.loadSrt().timeout(const Duration(seconds: 30));
        if (srt.isNotEmpty) return srt;
      } catch (_) {}
    }
    final audioUrl =
        preferred.externalAudioUrl ?? (preferred.isM3u8 ? null : preferred.url);
    if (audioUrl != null &&
        !audioUrl.startsWith('/') &&
        backendClient.isConfigured) {
      try {
        return await backendClient.transcribeArabicSrt(
          audioUrl: audioUrl,
          anilistId: (_mediaId != null && _mediaId! > 0) ? _mediaId : null,
        );
      } catch (_) {}
    }
    return null;
  }

  /// Shows the external-player prompt and waits for the user's tap:
  /// true = «تشغيل داخلي», false = cancel / went to install.
  Future<bool> _askExternalFallback({
    required String title,
    required String body,
    ExternalPlayerChoice? install,
  }) {
    if (!mounted) return Future.value(false);
    final done = Completer<bool>();
    setState(() {
      _externalPrompt = (
        title: title,
        body: body,
        install: install,
        done: done,
      );
    });
    return done.future;
  }

  void _answerExternalPrompt(bool internal) {
    final prompt = _externalPrompt;
    if (prompt == null) return;
    setState(() => _externalPrompt = null);
    if (!prompt.done.isCompleted) prompt.done.complete(internal);
  }

  /// The prompt itself: dim backdrop, one panel, hairline-free
  /// buttons — install (when it helps), internal fallback, cancel.
  Widget _externalPromptView() {
    final prompt = _externalPrompt!;
    Widget button(
      String label, {
      required VoidCallback onTap,
      bool primary = false,
      Key? key,
    }) {
      return GestureDetector(
        key: key,
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          decoration: BoxDecoration(
            color: primary ? AnivioColour.accent : const Color(0x00000000),
            borderRadius: BorderRadius.circular(999),
            border: primary ? null : Border.all(color: const Color(0x33FFFFFF)),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              color: const Color(0xFFFFFFFF),
            ),
          ),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.rtl,
      child: ColoredBox(
        color: const Color(0xB3000000),
        child: Center(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 28),
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            constraints: const BoxConstraints(maxWidth: 420),
            decoration: BoxDecoration(
              color: const Color(0xFF141418),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0x1FFFFFFF)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  prompt.title,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    height: 1.4,
                    color: const Color(0xFFF5F3F4),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  prompt.body,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    height: 1.7,
                    color: const Color(0xFFA7A3AB),
                  ),
                ),
                const SizedBox(height: 18),
                if (prompt.install != null) ...[
                  button(
                    'تثبيت ${prompt.install!.label}',
                    key: const ValueKey('externalInstall'),
                    primary: true,
                    onTap: () {
                      final install = prompt.install!;
                      _answerExternalPrompt(false);
                      unawaited(_externalLauncher.openStore(install));
                    },
                  ),
                  const SizedBox(height: 10),
                ],
                button(
                  'تشغيل داخلي',
                  key: const ValueKey('externalInternal'),
                  primary: prompt.install == null,
                  onTap: () => _answerExternalPrompt(true),
                ),
                const SizedBox(height: 10),
                button(
                  'إلغاء',
                  key: const ValueKey('externalCancel'),
                  onTap: () => _answerExternalPrompt(false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// «مشاهدة» / «مشاهدة الآن»: a completed download plays from disk;
  /// otherwise the resolved Arabic variant opens (headers forwarded by
  /// the backend, tiers only, no provider names).
  Future<void> _watch() async {
    if (!mounted || _starting) return;
    if (_variants.isEmpty && _dlDone?.filePath == null) {
      // Still resolving: queue the tap, start on arrival. The
      // button carries the approved watch-loading state meanwhile
      // (sakura, real stage, honest seconds, cancel).
      if (_loading && !_watchQueued) {
        _beginWatchWait();
        setState(() => _watchQueued = true);
      }
      return;
    }
    // Arrival (auto-play, no second tap) or a ready tap: the gate
    // stays up at «نبدأ التشغيل» until the variant actually opens,
    // so cancel and the elapsed counter cover the open too. The
    // elapsed clock keeps running from the original tap.
    _watchQueued = false;
    _beginWatchWait();
    _starting = true;
    setState(() {
      _chrome = true;
      _failed = false;
    });
    try {
      final done = _dlDone;
      if (Prefs.externalPlayerChosen) {
        // External player chosen in التشغيل والجودة: resolve exactly
        // as internal would, then hand off. Opened/cancelled leaves
        // the gate up (nothing plays inside); only the user's own
        // «تشغيل داخلي» fallback opens the internal player.
        final preferred = (!_isLocal && done?.filePath != null)
            ? _localStream(done)
            : _current!;
        final outcome = await _tryExternal(preferred);
        if (_watchCancelRequested) {
          throw const _WatchCancelledException();
        }
        if (outcome != _ExternalOutcome.playInternal) {
          if (outcome == _ExternalOutcome.opened) _recordOpen();
          return;
        }
      }
      if (!_isLocal && done?.filePath != null) {
        await _play(_localStream(done));
      } else {
        // Same Arabic-evidence failover as episode load: a copy
        // that cannot open, or a softsub track that cannot load,
        // falls to the next Arabic variant (IP-bound last, then one
        // fresh re-resolution), never raw video.
        await _playWithSubtitleFallback(_current!);
      }
      if (_watchCancelRequested) throw const _WatchCancelledException();
      _recordOpen();
      if (mounted) {
        setState(() => _started = true);
        _armChromeTimer();
      }
    } on _WatchCancelledException {
      try {
        await _b.pause();
      } catch (_) {}
      if (mounted) {
        setState(() {
          _started = false;
          _failed = false;
          _watchHint = _downloaded
              ? null
              : 'تم الإلغاء — الحلقة ما بدتش. اضغط شاهد لما تبي تبدأ.';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _starting = false;
      _watchCancelRequested = false;
      _endWatchWait();
      if (mounted) setState(() {});
    }
  }

  /// Rotate toggle. Locking the target orientation is what actually
  /// rotates the device; the same State/backend keep playing, so
  /// position, pause state, quality and sheets survive rotation.
  void _rotate({required bool toLandscape}) {
    SystemChrome.setPreferredOrientations(
      toLandscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
    setState(() => _chrome = true);
    _armChromeTimer();
  }

  void _toggleDownloadPause() {
    final item = _dlItem;
    if (item == null) return;
    if (item.paused || item.failed) {
      _downloads.resume(item.id);
    } else {
      _downloads.pause(item.id);
    }
  }

  void _cancelDownload() {
    final item = _dlItem;
    if (item == null) return;
    if (_downloads.queued.any((q) => q.id == item.id)) {
      _downloads.removeFromQueue(item.id);
    } else {
      _downloads.cancel(item.id);
    }
    _showToast('أُلغي التنزيل');
  }

  Future<void> _downloadCurrent() async {
    final ep = _ep;
    if (ep == null) return;
    final done = _dlDone;
    // «تم التنزيل» with its Arabic track is already on screen. A
    // legacy download without Arabic falls through so the track can
    // be attached to it below.
    if (done != null && done.hasArabicSubtitles) return;
    // Already on its way: the in-place progress is the state; resume a
    // paused/failed one instead of enqueueing a duplicate.
    final existing = _dlItem;
    if (existing != null) {
      if (existing.failed || existing.paused) _downloads.resume(existing.id);
      return;
    }
    // Root cause of the episode-10 toast: this used to reject every
    // HLS variant ("a playlist is not a file"), so an HLS-only
    // episode read "download unavailable" while the player was
    // still preparing it. HLS now downloads its segments; and while
    // variants are still resolving the honest line is "preparing",
    // not "unavailable".
    if (_variants.isEmpty) {
      _showToast(
        _failed || _unavailable
            ? 'لا مصدر متاح لتنزيل هذه الحلقة بعد — جرّب إعادة التشغيل أولًا'
            : 'لسه نجهّز الحلقة — حاول التنزيل بعد لحظات',
      );
      return;
    }
    final pick = playerDownloadVariant(
      _variants,
      wantQuality: _downloads.settings.quality,
    );
    if (pick == null) {
      _showToast('لا مصدر متاح لتنزيل هذه الحلقة بعد');
      return;
    }
    // Arabic subtitles must survive the download. Hardsub carries
    // them in the video; a soft Arabic track (the variant's own or
    // the addons') is fetched now and saved beside the file. If no
    // Arabic track can be had, the download is blocked honestly —
    // never a raw file presented as Arabic. This holds even when
    // the user toggled captions off for playback.
    String? subtitleSrt;
    if (!pick.hardsub) {
      SubtitleTrack? track;
      for (final t in pick.subtitles) {
        if (t.lang == 'ar') track = t;
      }
      track ??= await _addonArabicTrack();
      if (track != null) {
        try {
          final srt = await track.loadSrt().timeout(
            const Duration(seconds: 30),
          );
          if (containsArabic(srt)) subtitleSrt = srt;
        } catch (_) {}
      }
      if (subtitleSrt == null) {
        _showToast(
          'ما قدرناش نحفظوا الترجمة العربية مع التنزيل — شغّل الحلقة أولًا ثم نزّلها',
        );
        return;
      }
    }
    try {
      await _downloads.enqueueEpisode(
        mediaId: _mediaId,
        title: _title,
        poster: widget.args?.cover ?? '',
        episode: ep.number,
        url: pick.url,
        // Headers forwarded as-is: session cookies are load-bearing
        // for the file, the playlist and every segment. The engine
        // keeps them in memory only, never in the registry.
        headers: pick.headers,
        quality: pick.qualityKey == 'auto' ? null : pick.qualityKey,
        hardsub: pick.hardsub,
        subtitleSrt: subtitleSrt,
        // Video-only HLS variant: download from the master so the
        // quality setting and the separate audio rendition apply.
        masterUrl: pick.masterUrl,
      );
      // No toast: progress now runs in place in the player area.
    } on DownloadFailureException catch (e) {
      _showToast(e.reason);
    } catch (_) {
      _showToast('تعذّر بدء التنزيل — حاول مجددًا');
    }
  }

  // ----------------------------------------------------------------- misc

  void _showToast(String text) {
    _toastTimer?.cancel();
    if (mounted) setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 2200), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  void _armChromeTimer() {
    _chromeTimer?.cancel();
    if (!_started) return;
    _chromeTimer = Timer(const Duration(milliseconds: 3500), () {
      // Preview: chrome hides after 3.5s while playing only; paused,
      // a sheet, the lock, or an error/unavailable state keeps it up.
      if (mounted &&
          _b.playing &&
          _sheet == null &&
          !_locked &&
          !_failed &&
          !_unavailable &&
          _b.error == null) {
        setState(() => _chrome = false);
      }
    });
  }

  void _toggleChrome() {
    setState(() => _chrome = !_chrome);
    if (_chrome) _armChromeTimer();
  }

  void _showHint(String label, {bool sticky = false}) {
    _hintTimer?.cancel();
    if (mounted) _gestureHint.value = label;
    if (!sticky) {
      _hintTimer = Timer(const Duration(milliseconds: 700), () {
        if (mounted) _gestureHint.value = null;
      });
    }
  }

  /// Single tap toggles chrome immediately — no waiting out a
  /// double-tap arena. A second tap on the same side within 300ms
  /// is the double-tap: revert the toggle and seek ±10 instead.
  void _onSurfaceTap(TapUpDetails details, Size size) {
    if (_locked || !_started) return;
    final now = DateTime.now();
    final lastAt = _lastTapAt;
    final lastPos = _lastTapPos;
    final isDouble =
        lastAt != null &&
        lastPos != null &&
        now.difference(lastAt) < const Duration(milliseconds: 300) &&
        (details.localPosition.dx < size.width / 2) ==
            (lastPos.dx < size.width / 2);
    if (isDouble) {
      _lastTapAt = null;
      _lastTapPos = null;
      final forward = details.localPosition.dx >= size.width / 2;
      setState(() => _chrome = _chromeBeforeTap);
      if (_chrome) _armChromeTimer();
      _seekBy(forward ? 10 : -10);
      _showHint(forward ? '+10' : '-10');
      return;
    }
    _chromeBeforeTap = _chrome;
    _lastTapAt = now;
    _lastTapPos = details.localPosition;
    // Preview: centre tap = play/pause, side tap = chrome toggle.
    final dx = details.localPosition.dx / size.width;
    if (dx > 0.36 && dx < 0.64) {
      if (_b.playing) {
        _b.pause();
      } else {
        _b.play();
      }
      _partyBroadcastSoon();
      setState(() => _chrome = true);
      _armChromeTimer();
      return;
    }
    _toggleChrome();
  }

  void _onScaleStart(ScaleStartDetails details, Size size) {
    if (_locked || !_started) return;
    _gestureKind = _GestureKind.none;
    _gestureStart = details.localFocalPoint;
    _gestureSize = size;
    _gestureStartPos = _b.position;
    _swipeTarget = null;
    _volumeLevel ??= _b.volume;
    _gestureStartValue = details.localFocalPoint.dx < size.width / 2
        ? (_brightness ?? 0.5)
        : (_volumeLevel ?? _b.volume);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_locked) return;
    if (details.pointerCount >= 2) {
      // Pinch: out = cover (fill), in = contain. Toggle only, no
      // free zoom to get lost in.
      if (details.scale > 1.15 && !_fitCover) {
        setState(() => _fitCover = true);
        _showHint('ملء الشاشة');
      } else if (details.scale < 0.87 && _fitCover) {
        setState(() => _fitCover = false);
        _showHint('احتواء');
      }
      return;
    }
    final delta = details.localFocalPoint - _gestureStart;
    if (_gestureKind == _GestureKind.none) {
      if (delta.distance < 14) return;
      _gestureKind = delta.dx.abs() > delta.dy.abs() * 1.2
          ? _GestureKind.seek
          : (_gestureStart.dx < _gestureSize.width / 2
                ? _GestureKind.brightness
                : _GestureKind.volume);
      // The drag's starting value belongs to its own side.
      _gestureStartValue = switch (_gestureKind) {
        _GestureKind.brightness => _brightness ?? 0.5,
        _GestureKind.volume => _volumeLevel ?? _b.volume,
        _ => 0,
      };
    }
    switch (_gestureKind) {
      case _GestureKind.brightness:
        final value = (_gestureStartValue - delta.dy / _gestureSize.height)
            .clamp(0.0, 1.0);
        if ((_brightness ?? -1) != value) {
          _brightness = value;
          _brightnessChanged = true;
          unawaited(
            ScreenBrightness.instance
                .setApplicationScreenBrightness(value)
                .catchError((Object _) async {}),
          );
        }
        _showHint('السطوع ${(value * 100).round()}%', sticky: true);
      case _GestureKind.volume:
        final value = (_gestureStartValue - delta.dy / _gestureSize.height)
            .clamp(0.0, 1.0);
        _volumeLevel = value;
        _b.setVolume(value);
        _showHint('الصوت ${(value * 100).round()}%', sticky: true);
      case _GestureKind.seek:
        if (_b.duration <= Duration.zero) return;
        // A full-width swipe previews ±120s; commit on release.
        final seconds = delta.dx / _gestureSize.width * 120;
        var target =
            _gestureStartPos + Duration(milliseconds: (seconds * 1000).round());
        if (target < Duration.zero) target = Duration.zero;
        if (target > _b.duration) target = _b.duration;
        _swipeTarget = target;
        _syncTick();
        final diff = target - _gestureStartPos;
        final sign = diff.isNegative ? '-' : '+';
        _showHint(
          '$sign${diff.inSeconds.abs()}s  ${_fmt(target)}',
          sticky: true,
        );
      case _GestureKind.none:
        break;
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    if (_gestureKind == _GestureKind.seek && _swipeTarget != null) {
      _b.seekTo(_swipeTarget!);
      _partyBroadcastSoon();
      _armChromeTimer();
    }
    _gestureKind = _GestureKind.none;
    _swipeTarget = null;
    _syncTick();
    _hintTimer?.cancel();
    _hintTimer = Timer(const Duration(milliseconds: 500), () {
      if (mounted) _gestureHint.value = null;
    });
  }

  void _seekBy(int seconds) {
    final target = _b.position + Duration(seconds: seconds);
    final clamped = target < Duration.zero
        ? Duration.zero
        : (_b.duration > Duration.zero && target > _b.duration
              ? _b.duration
              : target);
    _b.seekTo(clamped);
    _partyBroadcastSoon();
    _armChromeTimer();
  }

  String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes % 60;
    final s = d.inSeconds % 60;
    final ss = s.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  /// Inside the episode's real opening, per AniSkip. Unknown
  /// interval = never in intro = no button, no auto-skip.
  bool get _inIntro =>
      _started &&
      _b.ready &&
      !_b.completed &&
      (_intro?.contains(_b.position) ?? false);

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    SystemChrome.setEnabledSystemUIMode(
      landscape ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    final video = _surface(landscape: landscape);
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0xFF000000),
        child: Stack(
          children: [
            if (landscape)
              Positioned.fill(child: video)
            else
              // Video stays FIXED above the scroll area: a platform
              // view inside a scroll view does not clip on iOS, so
              // its black layer slid over the comments card while
              // scrolling. Only the body scrolls now.
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      top: MediaQuery.paddingOf(context).top,
                    ),
                    // No video in error/unavailable: a 16:9 box is
                    // too short for the message plus the chrome
                    // that stays up (top row, Episodes/gear pill,
                    // retry), so the box grows instead of the
                    // message overflowing or hiding under the pill.
                    child: ClipRect(
                      child: AspectRatio(
                        aspectRatio: (_unavailable || _errorVisible)
                            ? 4 / 3
                            : 16 / 9,
                        child: video,
                      ),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      clipBehavior: Clip.hardEdge,
                      padding: const EdgeInsets.only(bottom: 40),
                      child: _body(),
                    ),
                  ),
                ],
              ),
            if (_sheet != null) _backdrop(),
            if (_sheet != null)
              AnivioSheetChromeGate(
                onDismiss: () {
                  setState(() => _sheet = null);
                  _armChromeTimer();
                },
                child: _sheetView(),
              ),
            if (_locked) _lockOverlay(),
            if (_externalPrompt != null)
              Positioned.fill(child: _externalPromptView()),
            if (_toast != null)
              Positioned(
                left: 20,
                right: 20,
                top: landscape ? 54 : null,
                bottom: landscape ? null : 110,
                child: IgnorePointer(child: Center(child: _toastView())),
              ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------- surface

  Widget _surface({required bool landscape}) {
    final err = _errorVisible;
    // Chrome hides on its timer playing or paused; error/unavailable
    // always show it (top row + Episodes/gear pill + retry are the
    // way out — never a bare black box with a comments card).
    // Pre-play (choice/downloading/downloaded) has its own surface;
    // playing chrome shows per orientation below.
    final prePlay = !_started && !err && !_unavailable;
    // Portrait chrome is the main transport + rotate + seek bar +
    // time, and it never fades. Landscape chrome fades on its timer;
    // error/unavailable always show it there.
    final showChrome =
        !prePlay && (!landscape || _chrome || err || _unavailable);
    // Full chrome (top row, title, Episodes/CC/gear) is landscape
    // only. Portrait keeps the main transport (play/pause, ±10)
    // plus rotate — Hamza's correction, 2026-12-22.
    final fullChrome = landscape;
    // Landscape fills the screen: keep chrome off the notch and the
    // home indicator. Portrait's 16:9 box already sits below the
    // notch with the body card under it, so insets would double up.
    final safe = landscape ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
    final compact = !landscape;
    // The surface detector wraps the whole stack instead of sitting
    // under the chrome: Stack hit-testing stops at the first hit
    // child, so a detector below the chrome never saw a drag that
    // started on the centre play/seek buttons. As an ancestor it is
    // always in the hit path; button taps still win the arena
    // (leaf recognizers resolve before ancestors), while a drag
    // starting on a button reaches the scale recognizer.
    // Tap toggles chrome immediately, double-tap sides seek ±10,
    // long-press 2x, vertical drag brightness/volume, horizontal
    // drag seek-preview, pinch contain/cover. No centre flash, no
    // enlargement — fades only.
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) => _onSurfaceTap(d, size),
          onScaleStart: (d) => _onScaleStart(d, size),
          onScaleUpdate: _onScaleUpdate,
          onScaleEnd: _onScaleEnd,
          onLongPressStart: (_) {
            if (_locked || !_started) return;
            _rateBeforeHold = _b.rate;
            _b.setRate(2);
            _showHint('2x', sticky: true);
          },
          onLongPressEnd: (_) {
            if (_rateBeforeHold != null) {
              _b.setRate(_rateBeforeHold!);
            }
            _rateBeforeHold = null;
            _showHint('');
            _gestureHint.value = null;
          },
          child: ColoredBox(
            color: AnivioColors.background,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (!err && !_unavailable && _started)
                  _b.videoSurface(
                    fit: _fitCover ? BoxFit.cover : BoxFit.contain,
                  ),
                if ((_loading || _b.buffering || _switching || _reResolving) &&
                    !err &&
                    !_unavailable &&
                    _started)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: const Color(0x8C000000),
                        child: Center(
                          // Portrait's 16:9 box is short: compact
                          // loading, clear of the seek bar and the
                          // rotate row at its bottom.
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SakuraLoading(
                                size: landscape ? 76 : 44,
                                petalCount: 22,
                              ),
                              SizedBox(height: landscape ? 16 : 8),
                              Text(
                                _switching ? 'نبدّل الجودة…' : 'جارٍ التحميل…',
                                style: TextStyle(
                                  fontFamily: AnivioType.arabicFace,
                                  fontSize: landscape ? 19 : 15,
                                  fontWeight: FontWeight.w900,
                                  color: const Color(0xFFFFFFFF),
                                ),
                              ),
                              if (landscape) ...[
                                const SizedBox(height: 7),
                                Text(
                                  'يتم تجهيز الحلقة ${_ep?.number ?? _startEpisode}',
                                  style: const TextStyle(
                                    fontFamily: AnivioType.arabicFace,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                    color: AnivioColors.muted,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                if (_unavailable) _unavailableView(),
                if (err && !_unavailable) _errorView(),
                if (prePlay)
                  ValueListenableBuilder<int>(
                    valueListenable: _dlTick,
                    builder: (_, _, _) => _prePlayView(landscape: landscape),
                  ),
                if (!prePlay)
                  AnimatedOpacity(
                    // The darkening gradient belongs to the full
                    // landscape chrome; portrait video stays clean
                    // behind its rotate row.
                    opacity: landscape && showChrome && !_locked ? 1 : 0,
                    duration: const Duration(milliseconds: 350),
                    child: const IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0xB8000000),
                              Color(0x1A000000),
                              Color(0x29000000),
                              Color(0xF0000000),
                            ],
                            stops: [0.0, 0.30, 0.55, 0.97],
                          ),
                        ),
                      ),
                    ),
                  ),
                AnimatedOpacity(
                  opacity: showChrome && !_locked ? 1 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: IgnorePointer(
                    ignoring: !showChrome || _locked,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Top row (back, lock, watch-with-friends)
                        // is landscape only.
                        if (fullChrome)
                          Positioned(
                            top: (landscape ? 12 : 8) + safe.top,
                            left: (landscape ? 18 : 12) + safe.left,
                            right: (landscape ? 18 : 12) + safe.right,
                            child: Directionality(
                              textDirection: TextDirection.rtl,
                              child: Row(
                                children: [
                                  _topButton(
                                    'chevron-right',
                                    onTap: widget.onBack,
                                  ),
                                  _topButton(
                                    'lock',
                                    key: const ValueKey('lockPlayer'),
                                    onTap: () => setState(() {
                                      _locked = true;
                                      _sheet = null;
                                      _showToast('قُفل المشغّل');
                                    }),
                                  ),
                                  const Spacer(),
                                  GestureDetector(
                                    key: const ValueKey('watchTogether'),
                                    onTap: () => setState(
                                      () => _sheet = _Sheet.together,
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    child: Container(
                                      constraints: const BoxConstraints(
                                        minHeight: 40,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0x8C101013),
                                        borderRadius: BorderRadius.circular(
                                          999,
                                        ),
                                        border: Border.all(
                                          color: const Color(0x29FFFFFF),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          AnivioIcon(
                                            'users',
                                            size: 17,
                                            color: AnivioColour.accent2,
                                          ),
                                          const SizedBox(width: 7),
                                          const Text(
                                            'شاهد مع أصدقائك',
                                            style: TextStyle(
                                              fontFamily: AnivioType.arabicFace,
                                              fontSize: 13,
                                              fontWeight: FontWeight.w900,
                                              color: Color(0xFFFFFFFF),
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
                        if (!err && !_unavailable) ...[
                          Positioned.fill(
                            child: Padding(
                              padding: EdgeInsets.only(
                                bottom: compact ? 70 : 34,
                              ),
                              child: Directionality(
                                textDirection: TextDirection.ltr,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _seekButton(
                                      'rotate-ccw',
                                      compact: compact,
                                      onTap: () => _seekBy(-10),
                                    ),
                                    SizedBox(width: compact ? 44 : 74),
                                    GestureDetector(
                                      key: const ValueKey('playPause'),
                                      onTap: () {
                                        if (_b.playing) {
                                          _b.pause();
                                        } else {
                                          _b.play();
                                        }
                                        _partyBroadcastSoon();
                                        // Paused chrome hides on the same
                                        // timer; a tap brings it back.
                                        _armChromeTimer();
                                      },
                                      child: SizedBox(
                                        width: compact ? 70 : 62,
                                        height: compact ? 70 : 62,
                                        child: Center(
                                          child: AnivioIcon(
                                            _b.playing ? 'pause' : 'play',
                                            size: compact ? 56 : 50,
                                            color: const Color(0xFFFFFFFF),
                                            filled: true,
                                          ),
                                        ),
                                      ),
                                    ),
                                    SizedBox(width: compact ? 44 : 74),
                                    _seekButton(
                                      'rotate-cw',
                                      compact: compact,
                                      onTap: () => _seekBy(10),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (fullChrome)
                            Positioned(
                              left: 24 + safe.left,
                              right: 24 + safe.right,
                              bottom: 76 + safe.bottom,
                              child: IgnorePointer(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Text(
                                      _title,
                                      textDirection: TextDirection.ltr,
                                      textAlign: TextAlign.right,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: AnivioType.latinFace,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFFFFFFFF),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      'الحلقة ${_ep?.number ?? _startEpisode}${(_current?.hardsub ?? false) || _subsOn ? ' · مترجمة عربي' : ' · الترجمة مطفية'}',
                                      textAlign: TextAlign.right,
                                      style: const TextStyle(
                                        fontFamily: AnivioType.arabicFace,
                                        fontSize: AnivioType.s12_5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFFCFCCD2),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                        // Bottom area: landscape gets scrub + the
                        // controls row; portrait is scrub, rotate
                        // and time only.
                        Positioned(
                          left: 19 + safe.left,
                          right: 19 + safe.right,
                          bottom: 13 + safe.bottom,
                          child: _bottomArea(fullChrome: fullChrome, err: err),
                        ),
                      ],
                    ),
                  ),
                ),
                // Skip pill: floating, only while the position is
                // inside the real AniSkip opening (both orientations,
                // chrome up or not — the opening does not wait for a
                // tap). With auto-skip on it never shows: the skip
                // already happened. No known interval, no pill.
                if (landscape &&
                    _inIntro &&
                    !Prefs.skipIntro &&
                    !err &&
                    !_locked)
                  Positioned(
                    left: 18 + safe.left,
                    bottom: 106 + safe.bottom,
                    child: GestureDetector(
                      key: const ValueKey('skipIntro'),
                      onTap: () {
                        _introHandled = true;
                        _b.seekTo(_intro!.end);
                        _partyBroadcastSoon();
                      },
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 44),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 17,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xC7101013),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: const Color(0x8CFB7185)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnivioIcon(
                              'skip-forward',
                              size: 19,
                              color: AnivioColour.accent2,
                            ),
                            const SizedBox(width: 8),
                            const Text(
                              'تخطي المقدمة',
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: AnivioType.s14,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (landscape && _resumePromptVisible && !err)
                  Positioned(
                    left: 16 + safe.left,
                    right: 16 + safe.right,
                    bottom: 98 + safe.bottom,
                    child: _resumeCard(landscape: true),
                  ),
                ValueListenableBuilder<String?>(
                  valueListenable: _gestureHint,
                  builder: (_, label, _) => PlayerGestureHint(label: label),
                ),
                if (landscape &&
                    _upNextFor == _i &&
                    !_upNextDismissed &&
                    _i < _eps.length - 1 &&
                    !err)
                  _upNextCard(bottomInset: safe.bottom),
                if (_finished && !err && landscape)
                  _finishOverlay(bottomInset: safe.bottom),
              ],
            ),
          ),
        );
      },
    );
  }

  bool get _resumePromptVisible =>
      _started &&
      _resumeBannerSecs != null &&
      !_resumeBannerDismissed &&
      !_locked;

  /// «أكمل من حيث توقفت» card. Landscape overlays it above the
  /// controls; portrait renders it as page content below the video
  /// (see [_body]) so it never covers the rotate row or the loading
  /// state inside the short 16:9 box.
  Widget _resumeCard({required bool landscape}) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        2,
        landscape ? 15 : 11,
        2,
        landscape ? 15 : 11,
      ),
      decoration: const BoxDecoration(
        border: Border(
          top: BorderSide(color: Color(0x24FFFFFF)),
          bottom: BorderSide(color: Color(0x24FFFFFF)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              AnivioIcon('history', size: 18, color: AnivioColour.accent2),
              const SizedBox(width: 8),
              const Text(
                'أكمل من حيث توقفت',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(
            'توقفت عند ${_fmt(Duration(seconds: _resumeBannerSecs!))} من الحلقة ${_ep?.number ?? _startEpisode}',
            style: const TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13,
              height: 1.7,
              color: AnivioColors.muted,
            ),
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _resumeBannerDismissed = true),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      color: AnivioColors.accent,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Center(
                      child: Text(
                        'إكمال من ${_fmt(Duration(seconds: _resumeBannerSecs!))}',
                        style: const TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              GestureDetector(
                onTap: () {
                  _b.seekTo(Duration.zero);
                  _partyBroadcastSoon();
                  setState(() => _resumeBannerDismissed = true);
                },
                behavior: HitTestBehavior.opaque,
                child: Container(
                  height: 48,
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    color: AnivioColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(15),
                    border: Border.all(color: const Color(0x1FFFFFFF)),
                  ),
                  child: const Center(
                    child: Text(
                      'من البداية',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w900,
                        color: AnivioColors.ink,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _scrubBar() => ValueListenableBuilder<_PlayerTick>(
    valueListenable: _tick,
    builder: (_, tick, _) => PlayerScrubBar(
      key: const ValueKey('scrubBar'),
      position: tick.scrubPosition,
      duration: tick.duration,
      buffered: tick.buffered,
      accent: AnivioColors.accent,
      onSeek: (target) {
        _b.seekTo(target);
        _partyBroadcastSoon();
        _armChromeTimer();
      },
    ),
  );

  /// «12:34 / 24:00» — rebuilds on the tick, not with the screen.
  /// [flexible] keeps the landscape row's ellipsis behaviour.
  Widget _timeLabel({bool flexible = false}) =>
      ValueListenableBuilder<_PlayerTick>(
        valueListenable: _tick,
        builder: (_, tick, _) {
          final text = Text(
            '${_fmt(tick.position)} / ${_fmt(tick.duration)}',
            textDirection: TextDirection.ltr,
            maxLines: flexible ? 1 : null,
            overflow: flexible ? TextOverflow.ellipsis : null,
            style: const TextStyle(
              fontFamily: AnivioType.latinFace,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Color(0xFFE8E5EA),
            ),
          );
          return flexible ? Flexible(child: text) : text;
        },
      );

  Widget _bottomArea({required bool fullChrome, required bool err}) {
    final scrub = !err && !_unavailable && _started;
    if (!fullChrome) {
      // Portrait: seek bar full width, then rotate and the time.
      // Main transport sits centre-screen; Episodes/CC/gear appear
      // only after rotating to landscape.

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (scrub) _scrubBar() else const SizedBox(height: 46),
          Directionality(
            textDirection: TextDirection.ltr,
            child: Row(
              children: [
                GestureDetector(
                  key: const ValueKey('rotateButton'),
                  onTap: () => _rotate(toLandscape: true),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 13),
                    decoration: BoxDecoration(
                      color: const Color(0x80101013),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: const Color(0x38FFFFFF)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnivioIcon(
                          'maximize',
                          size: 20,
                          color: AnivioColour.accent2,
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'تدوير',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _timeLabel(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [if (scrub) _scrubBar(), _bottomControls()],
    );
  }

  /// Landscape bottom controls, preview order (LTR): Episodes glass
  /// button, CC badge, tracking, gear, rotate, time at the far end.
  /// No capsule container.
  Widget _bottomControls() {
    final cur = _current;
    // CC only where subtitles can be controlled: soft/addon tracks.
    // Embedded (hardsub) works hide it entirely.
    final hasSoftSubs = cur != null && !cur.hardsub;
    Widget btn({Key? key, required Widget child, required VoidCallback onTap}) {
      return GestureDetector(
        key: key,
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          height: 42,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: child,
            ),
          ),
        ),
      );
    }

    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        children: [
          GestureDetector(
            key: const ValueKey('episodesButton'),
            onTap: () {
              _episodesScroll.dispose();
              // Row extent is ~74 at default text scale (50 thumb
              // + 24 padding); park one row above current
              // so it opens in view with context, not flush to the top.
              _episodesScroll = ScrollController(
                initialScrollOffset: _i <= 1 ? 0 : (_i - 1) * 74.0,
              );
              setState(() => _sheet = _Sheet.episodes);
            },
            behavior: HitTestBehavior.opaque,
            child: Container(
              height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: const Color(0x80101013),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(color: const Color(0x38FFFFFF)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnivioIcon(
                    'list-video',
                    size: 18,
                    color: AnivioColour.accent2,
                  ),
                  const SizedBox(width: 6),
                  const Text(
                    'الحلقات',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (hasSoftSubs) ...[
            const SizedBox(width: 2),
            btn(
              key: const ValueKey('subtitleToggle'),
              onTap: () => setState(() => _sheet = _Sheet.captions),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: hasSoftSubs && _subsOn
                        ? const Color(0xFFFFFFFF)
                        : const Color(0xFF9B97A1),
                    width: 1.8,
                  ),
                ),
                child: Text(
                  'CC',
                  style: TextStyle(
                    fontFamily: AnivioType.latinFace,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    height: 1.25,
                    color: hasSoftSubs && _subsOn
                        ? const Color(0xFFFFFFFF)
                        : const Color(0xFF9B97A1),
                  ),
                ),
              ),
            ),
          ],
          btn(
            key: const ValueKey('trackingButton'),
            onTap: () => setState(() => _sheet = _Sheet.tracking),
            child: const AnivioIcon(
              'target',
              size: 22,
              color: Color(0xFFFFFFFF),
            ),
          ),
          btn(
            key: const ValueKey('gearButton'),
            onTap: () => setState(() => _sheet = _Sheet.gear),
            child: const AnivioIcon(
              'settings',
              size: 22,
              color: Color(0xFFFFFFFF),
            ),
          ),
          btn(
            key: const ValueKey('rotateButton'),
            onTap: () => _rotate(toLandscape: false),
            child: const AnivioIcon(
              'minimize',
              size: 22,
              color: Color(0xFFFFFFFF),
            ),
          ),
          const Spacer(),
          _timeLabel(flexible: true),
        ],
      ),
    );
  }

  /// The watch button in its approved loading state
  /// (anivio-watch-loading-preview, approved 2026-12-23): dark
  /// crimson-rimmed button, stage fill, sheen sweep, the canonical
  /// sakura ([SakuraLoading.inline], the app's own flower) rotating
  /// in its circle, stage label + «يرجى الانتظار», and the honest
  /// elapsed-seconds pill. No fake percentage anywhere: the fill
  /// moves with the real stage only.
  Widget _watchLoadingButton() {
    final stage = _watchStage;
    return Semantics(
      label:
          '${_watchStages[stage]}، مرّت ${_arabicSeconds(_watchElapsedSecs)} من التجهيز',
      child: Container(
        key: const ValueKey('watchButton'),
        height: 66,
        decoration: BoxDecoration(
          color: const Color(0xFF170A0F),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0x80E11D48)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x2EE11D48),
              blurRadius: 30,
              offset: Offset(0, 10),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(19),
          child: LayoutBuilder(
            builder: (context, box) => Stack(
              children: [
                // Stage fill, from the start side (right in RTL).
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 700),
                    curve: const Cubic(0.22, 1, 0.36, 1),
                    width: box.maxWidth * (stage + 1) / 3,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                        colors: [Color(0x8CF43F5E), Color(0x61E11D48)],
                      ),
                    ),
                  ),
                ),
                // Sheen sweep across the button while it waits.
                AnimatedBuilder(
                  animation: _watchSheen,
                  builder: (context, _) => Positioned(
                    top: 0,
                    bottom: 0,
                    left: box.maxWidth * (1.05 - 1.7 * _watchSheen.value),
                    width: box.maxWidth * 0.55,
                    child: const IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Color(0x00FFFFFF),
                              Color(0x29FFFFFF),
                              Color(0x00FFFFFF),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: const BoxDecoration(
                          color: Color(0x29E11D48),
                          shape: BoxShape.circle,
                        ),
                        child: const Center(
                          child: SakuraLoading.inline(size: 28),
                        ),
                      ),
                      const SizedBox(width: 13),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${_watchStages[stage]}…',
                              key: const ValueKey('watchStageLabel'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontFamily: AnivioFonts.arabic,
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                height: 1.45,
                                color: Color(0xFFFFFFFF),
                              ),
                            ),
                            const Text(
                              'يرجى الانتظار',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AnivioFonts.arabic,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                                height: 1.5,
                                color: Color(0xD1FFFFFF),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        key: const ValueKey('watchElapsed'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 13,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x59000000),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0x4DF9A8C0)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              '$_watchElapsedSecs',
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                fontFamily: AnivioFonts.latin,
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFFFFD7E2),
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Text(
                              'ث',
                              style: TextStyle(
                                fontFamily: AnivioFonts.arabic,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFFFD7E2),
                              ),
                            ),
                          ],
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
    );
  }

  /// Stages track + hint/cancel row with the loading watch button,
  /// exactly the preview's: three dots joined by lines (done =
  /// crimson check, active = blinking sakura core), labels under
  /// them, then the live hint (reassurance at 5s/8s) and «إلغاء».
  /// In the gate it overlays the cover directly above the button —
  /// below the cover it would sit outside the portrait 16:9 box,
  /// invisible until a scroll inside that box.
  Widget _watchStagesView({bool compact = false}) {
    final stage = _watchStage;
    Widget dot(int i) {
      final done = i < stage;
      final active = i == stage;
      return Container(
        width: compact ? 22 : 26,
        height: compact ? 22 : 26,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: done
              ? AnivioColors.accent
              : active
              ? const Color(0x29E11D48)
              : AnivioColors.surface,
          border: Border.all(
            color: done || active
                ? AnivioColors.accent
                : const Color(0x2EFFFFFF),
            width: 1.5,
          ),
        ),
        child: Center(
          child: done
              ? const AnivioIcon('check', size: 12, color: Color(0xFFFFFFFF))
              : active
              ? AnimatedBuilder(
                  animation: _watchBlink,
                  builder: (context, _) => Opacity(
                    opacity: 0.35 + 0.65 * _watchBlink.value,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: const BoxDecoration(
                        color: Color(0xFFF9A8C0),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                )
              : Container(
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: Color(0x38FFFFFF),
                    shape: BoxShape.circle,
                  ),
                ),
        ),
      );
    }

    Widget line(int i) => Expanded(
      child: Container(
        height: 2,
        decoration: BoxDecoration(
          color: const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(2),
        ),
        child: LayoutBuilder(
          builder: (context, box) => Align(
            alignment: Alignment.centerRight,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 600),
              curve: const Cubic(0.22, 1, 0.36, 1),
              width: stage > i ? box.maxWidth : 0,
              height: 2,
              decoration: BoxDecoration(
                color: AnivioColors.accent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );

    return Column(
      key: const ValueKey('watchStages'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(children: [dot(0), line(0), dot(1), line(1), dot(2)]),
        ),
        SizedBox(height: compact ? 4 : 6),
        Row(
          children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: Text(
                  _watchStages[i],
                  textAlign: i == 0
                      ? TextAlign.start
                      : i == 2
                      ? TextAlign.end
                      : TextAlign.center,
                  style: TextStyle(
                    fontFamily: AnivioFonts.arabic,
                    fontSize: compact ? 12 : 12.5,
                    height: compact ? 1.4 : 1.6,
                    fontWeight: i == stage ? FontWeight.w700 : FontWeight.w500,
                    color: i == stage
                        ? const Color(0xFFFFD7E2)
                        : i < stage
                        ? AnivioColors.muted
                        : const Color(0xFF6F666C),
                  ),
                ),
              ),
          ],
        ),
        SizedBox(height: compact ? 4 : 8),
        Row(
          children: [
            Expanded(
              child: Text(
                _watchLiveHint,
                key: const ValueKey('watchHint'),
                style: TextStyle(
                  fontFamily: AnivioFonts.arabic,
                  fontSize: 13,
                  height: 1.75,
                  color: _watchElapsedSecs >= 5
                      ? const Color(0xFFF9A8C0)
                      : const Color(0xFF6F666C),
                ),
              ),
            ),
            const SizedBox(width: 14),
            GestureDetector(
              key: const ValueKey('watchCancel'),
              onTap: _cancelWatch,
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: BoxConstraints(minHeight: compact ? 40 : 42),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x14FFFFFF)),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnivioIcon('x', size: 13, color: AnivioColors.muted),
                    SizedBox(width: 7),
                    Text(
                      'إلغاء',
                      style: TextStyle(
                        fontFamily: AnivioFonts.arabic,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: AnivioColors.muted,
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

  /// Pre-play gate (approved preview): 16:9 box with Watch/Download
  /// inside its bottom, info + chips below; download panel in place;
  /// done panel with «تم التنزيل»/«مشاهدة الآن». Real values only.
  Widget _prePlayView({required bool landscape}) {
    final ep = _ep;
    final item = _dlItem;
    final done = _dlDone;
    final preparing = _loading || _variants.isEmpty;
    final pick = _variants.isEmpty
        ? null
        : playerDownloadVariant(
            _variants,
            wantQuality: _downloads.settings.quality,
          );
    final tier = done?.quality ?? pick?.qualityKey ?? _quality;
    String sizeLabel(double mb) => mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(1)} GB'
        : '${mb.round()} MB';
    String durLabel(int secs) =>
        '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';

    Widget gateBtn({
      required Key key,
      required String label,
      required String icon,
      required bool primary,
      required VoidCallback? onTap,
      bool loading = false,
    }) {
      return Expanded(
        child: GestureDetector(
          key: key,
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Opacity(
            opacity: onTap == null && !loading ? 0.4 : 1,
            child: Container(
              height: 56,
              decoration: BoxDecoration(
                color: primary ? AnivioColors.accent : const Color(0xB8101013),
                borderRadius: BorderRadius.circular(16),
                border: primary
                    ? null
                    : Border.all(color: const Color(0x3DFFFFFF)),
                boxShadow: primary
                    ? const [
                        BoxShadow(
                          color: Color(0x6BE11D48),
                          blurRadius: 28,
                          offset: Offset(0, 12),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (loading)
                    const SakuraLoading.inline(size: 26)
                  else
                    AnivioIcon(
                      icon,
                      size: 21,
                      color: primary
                          ? const Color(0xFFFFFFFF)
                          : AnivioColour.accent2,
                      filled: icon == 'play',
                    ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AnivioFonts.arabic,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    Widget panelBtn(
      String label,
      String icon,
      VoidCallback onTap, {
      bool cancel = false,
      Key? key,
    }) {
      return Expanded(
        child: GestureDetector(
          key: key,
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            height: 46,
            decoration: BoxDecoration(
              color: cancel
                  ? const Color(0x00000000)
                  : AnivioColors.surfaceRaised,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: cancel
                    ? const Color(0x80FB7185)
                    : const Color(0x1FFFFFFF),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnivioIcon(
                  icon,
                  size: 17,
                  color: cancel
                      ? AnivioColour.accent2
                      : const Color(0xFFFFFFFF),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioFonts.arabic,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                      color: cancel
                          ? AnivioColour.accent2
                          : const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget boxBottom;
    if (item != null) {
      final percent = (item.progress * 100).round();
      boxBottom = Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 16),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0x38FFFFFF))),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                if (!item.failed && !item.paused && item.sizeMB <= 0)
                  const SakuraLoading.inline(size: 24)
                else
                  AnivioIcon('download', size: 19, color: AnivioColour.accent2),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    item.failed
                        ? (item.error ?? 'تعذّر التنزيل')
                        : item.paused
                        ? 'التنزيل متوقف مؤقتًا'
                        : 'جارٍ التحميل…',
                    key: const ValueKey('downloadProgress'),
                    style: const TextStyle(
                      fontFamily: AnivioFonts.arabic,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: AnivioColors.ink,
                    ),
                  ),
                ),
                Text(
                  '$percent%',
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: AnivioFonts.latin,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: AnivioColors.ink,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                // Unknown total: the sakura by the label carries the
                // wait; the bar itself only ever shows real progress.
                value: item.sizeMB > 0 ? item.progress : 0,
                minHeight: 6,
                color: AnivioColors.accent,
                backgroundColor: const Color(0x33FFFFFF),
              ),
            ),
            const SizedBox(height: 9),
            Text(
              [
                'الحلقة ${ep?.number ?? _startEpisode}',
                if (tier != null && tier != 'auto') tier,
                if (item.sizeMB > 0)
                  '${item.downloadedMB.toStringAsFixed(1)} / ${item.sizeEstimated ? '≈' : ''}${item.sizeMB.round()} MB',
              ].join(' · '),
              style: const TextStyle(
                fontFamily: AnivioFonts.arabic,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: AnivioColors.muted,
              ),
            ),
            const SizedBox(height: 13),
            Row(
              children: [
                panelBtn(
                  item.paused || item.failed ? 'استئناف' : 'إيقاف مؤقت',
                  item.paused || item.failed ? 'play' : 'pause',
                  _toggleDownloadPause,
                  key: const ValueKey('downloadPause'),
                ),
                const SizedBox(width: 9),
                panelBtn(
                  'إلغاء',
                  'x',
                  _cancelDownload,
                  cancel: true,
                  key: const ValueKey('downloadCancel'),
                ),
              ],
            ),
          ],
        ),
      );
    } else if (_downloaded && !_watchLoading) {
      boxBottom = Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 16),
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: Color(0x38FFFFFF))),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: SizedBox(
                width: 44,
                height: 44,
                child: const Center(
                  child: AnivioIcon('check', size: 22, color: AnivioColors.ok),
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'تم التنزيل',
              key: ValueKey('downloadedLabel'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: AnivioFonts.arabic,
                fontSize: 16.5,
                fontWeight: FontWeight.w900,
                color: AnivioColors.ink,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                gateBtn(
                  key: const ValueKey('watchButton'),
                  label: 'مشاهدة الآن',
                  icon: 'play',
                  primary: true,
                  onTap: _watch,
                ),
              ],
            ),
          ],
        ),
      );
    } else if (_watchLoading) {
      // The approved loading button takes the whole row; stages,
      // hint and cancel overlay the cover above it.
      boxBottom = _watchLoadingButton();
    } else {
      boxBottom = Row(
        children: [
          gateBtn(
            key: const ValueKey('watchButton'),
            label: 'مشاهدة',
            icon: 'play',
            primary: true,
            onTap: _watch,
          ),
          const SizedBox(width: 10),
          gateBtn(
            key: const ValueKey('downloadEpisode'),
            label: 'تنزيل',
            icon: 'download',
            primary: false,
            onTap: preparing ? null : _downloadCurrent,
          ),
        ],
      );
    }

    final cover = widget.args?.cover ?? '';
    Widget chip(String icon, String label) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: AnivioColors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnivioIcon(icon, size: 15, color: AnivioColour.accent2),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                fontFamily: AnivioFonts.arabic,
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: Color(0xFFDDD9DE),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      color: AnivioColors.background,
      child: Stack(
        children: [
          Positioned.fill(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: SizedBox(
                      width: landscape
                          ? ((MediaQuery.of(context).size.height - 150) *
                                    16 /
                                    9)
                                .clamp(
                                  0.0,
                                  MediaQuery.of(context).size.width - 32,
                                )
                          : null,
                      child: AspectRatio(
                        aspectRatio: 16 / 9,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(22),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (cover.startsWith('http'))
                                CachedNetworkImage(
                                  imageUrl: cover,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 780,
                                  errorWidget: (_, _, _) => const ColoredBox(
                                    color: Color(0xFF160A24),
                                  ),
                                )
                              else
                                const ColoredBox(color: Color(0xFF160A24)),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    // Darker while the watch stages
                                    // overlay the cover, so their
                                    // preview colours stay readable
                                    // on any poster.
                                    colors: _watchLoading
                                        ? const [
                                            Color(0x73000000),
                                            Color(0x66000000),
                                            Color(0xCC000000),
                                          ]
                                        : const [
                                            Color(0x2E000000),
                                            Color(0x14000000),
                                            Color(0xB8000000),
                                          ],
                                    stops: const [0, 0.45, 1],
                                  ),
                                ),
                              ),
                              // While a watch tap is queued/opening,
                              // the button itself carries the wait
                              // (preview) — no second sakura centre.
                              if (preparing && !_watchLoading)
                                const Center(
                                  child: SakuraLoading(
                                    size: 72,
                                    petalCount: 22,
                                    label: 'نجهّز الحلقة…',
                                  ),
                                ),
                              // Stages/hint/cancel directly above
                              // the loading button, inside the
                              // cover: below it they would fall
                              // outside the portrait 16:9 box.
                              if (_watchLoading)
                                Positioned(
                                  left: 16,
                                  right: 16,
                                  bottom: 92,
                                  child: LayoutBuilder(
                                    builder: (context, box) => _watchStagesView(
                                      compact: box.maxWidth < 310,
                                    ),
                                  ),
                                )
                              else if (_watchHint != null && item == null)
                                Positioned(
                                  left: 16,
                                  right: 16,
                                  bottom: 82,
                                  child: Text(
                                    _watchHint!,
                                    key: const ValueKey('watchHint'),
                                    style: const TextStyle(
                                      fontFamily: AnivioFonts.arabic,
                                      fontSize: 13,
                                      height: 1.75,
                                      color: Color(0xFFB8B0B6),
                                    ),
                                  ),
                                ),
                              Positioned(
                                left: 16,
                                right: 16,
                                bottom: 16,
                                child: boxBottom,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 20, 4, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          _title,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.right,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontFamily: AnivioFonts.latin,
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                            color: AnivioColors.ink,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'الحلقة ${ep?.number ?? _startEpisode} · مترجمة عربي',
                          style: const TextStyle(
                            fontFamily: AnivioFonts.arabic,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AnivioColors.muted,
                          ),
                        ),
                        const SizedBox(height: 15),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (ep?.durationSeconds != null)
                              chip(
                                'clock',
                                'المدة ${durLabel(ep!.durationSeconds!)}',
                              ),
                            if (tier != null && tier != 'auto')
                              chip('gauge', 'الجودة $tier'),
                            if (done != null && done.sizeMB > 0)
                              chip(
                                'download',
                                'الحجم ${sizeLabel(done.sizeMB)}',
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // RTL identity: back sits at the start side (right) in a
          // glass circle, like every other screen — not top-left.
          PositionedDirectional(
            top: 8 + (landscape ? MediaQuery.paddingOf(context).top : 0),
            start: 12,
            child: GestureDetector(
              key: const ValueKey('prePlayBack'),
              onTap: widget.onBack,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: const Color(0x8C101013),
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0x29FFFFFF)),
                ),
                child: const Center(
                  child: AnivioIcon(
                    'chevron-right',
                    size: 21,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topButton(String name, {Key? key, VoidCallback? onTap}) {
    return GlassCircleButton(
      key: key,
      onTap: onTap,
      symbol: AnivioSfSymbols.names[name] ?? name,
      label: name,
      fallback: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: AnivioIcon(name, size: 23, color: const Color(0xFFFFFFFF)),
          ),
        ),
      ),
    );
  }

  Widget _seekButton(
    String name, {
    required VoidCallback onTap,
    bool compact = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: compact ? 58 : 54,
        height: compact ? 58 : 54,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnivioIcon(
              name,
              size: compact ? 41 : 38,
              color: const Color(0xFFFFFFFF),
            ),
            const Align(
              alignment: Alignment(0, 0.12),
              child: Text(
                '10',
                style: TextStyle(
                  fontFamily: AnivioType.latinFace,
                  fontSize: AnivioType.s11,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _unavailableView() {
    // Reserve the chrome that stays up in this state (top row above,
    // Episodes/gear pill below) so the retry button is never under
    // the pill, and scale down rather than overflow on short boxes
    // or large text.
    return LayoutBuilder(
      builder: (context, box) => Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 52, 24, 62),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: (box.maxWidth - 48).clamp(0, 520).toDouble(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnivioIcon(
                    'circle-alert',
                    size: 40,
                    color: AnivioColour.accent2,
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'لا توجد ترجمة عربية لهذا العمل بعد',
                    key: ValueKey('playerUnavailable'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Anivio يعرض الأعمال المترجمة للعربية فقط، وهذا العمل ما وصلته ترجمة عربية حتى الآن.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13.5,
                      height: 1.7,
                      fontWeight: FontWeight.w500,
                      color: Color(0xFFCFCCD2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _pillButton('حاول مجددًا', primary: true, onTap: _retry),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _errorView() {
    final lower = _lowerQuality;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 26),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 300),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: SizedBox(
                  width: 72,
                  height: 72,
                  child: Center(
                    child: AnivioIcon(
                      'wifi-off',
                      size: 32,
                      color: AnivioColour.accent2,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'انقطع الاتصال',
                key: ValueKey('playerError'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 19,
                  fontWeight: FontWeight.w900,
                  color: Color(0xFFFFFFFF),
                ),
              ),
              const SizedBox(height: 7),
              Text(
                'تعذّر تحميل الحلقة. موضعك محفوظ عند ${_fmt((_pendingResume != null && _pendingResume! > _b.position) ? _pendingResume! : _b.position)}',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 14,
                  height: 1.8,
                  fontWeight: FontWeight.w500,
                  color: AnivioColors.muted,
                ),
              ),
              const SizedBox(height: 18),
              GestureDetector(
                onTap: _retry,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  height: 48,
                  decoration: BoxDecoration(
                    color: AnivioColors.accent,
                    borderRadius: BorderRadius.circular(15),
                  ),
                  child: const Center(
                    child: Text(
                      'إعادة المحاولة',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ),
              if (lower != null) ...[
                const SizedBox(height: 9),
                GestureDetector(
                  onTap: () {
                    setState(() => _failed = false);
                    _switchQuality(lower.qualityKey);
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    height: 48,
                    decoration: BoxDecoration(
                      color: AnivioColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(color: const Color(0x1FFFFFFF)),
                    ),
                    child: const Center(
                      child: Text(
                        'جرّب جودة أقل',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w900,
                          color: AnivioColors.ink,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _pillButton(
    String label, {
    required bool primary,
    required VoidCallback onTap,
  }) {
    return GlassPillButton(
      onTap: onTap,
      title: label,
      prominent: primary,
      height: 46,
      fontSize: 14,
      fallback: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 46),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 11),
          decoration: BoxDecoration(
            color: primary ? AnivioColour.accent : const Color(0x26FFFFFF),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Center(
            widthFactor: 1,
            child: Text(
              label,
              style: const TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14,
                fontWeight: FontWeight.w900,
                color: Color(0xFFFFFFFF),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _upNextCard({double bottomInset = 0}) {
    final next = _eps[_i + 1];
    return Positioned(
      left: 16,
      right: 16,
      bottom: 92 + bottomInset,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 18),
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: Color(0x24FFFFFF)),
            bottom: BorderSide(color: Color(0x24FFFFFF)),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'الحلقة التالية',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          color: AnivioColour.accent2,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        'الحلقة ${next.number}',
                        style: const TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          color: Color(0xFFFFFFFF),
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        next.durationSeconds != null
                            ? '$_title · ${next.durationSeconds! ~/ 60} دقيقة'
                            : _title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          color: AnivioColors.muted,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 52,
                  height: 52,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      SizedBox(
                        width: 52,
                        height: 52,
                        child: CircularProgressIndicator(
                          value: Prefs.autoplayNext
                              ? (_upNextIn / 5).clamp(0.0, 1.0)
                              : 1,
                          strokeWidth: 3,
                          color: AnivioColors.accent,
                          backgroundColor: const Color(0x33FFFFFF),
                        ),
                      ),
                      Text(
                        Prefs.autoplayNext ? '$_upNextIn' : '',
                        style: const TextStyle(
                          fontFamily: AnivioType.latinFace,
                          color: Color(0xFFFFFFFF),
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 15),
            GestureDetector(
              onTap: () => _go(_i + 1),
              behavior: HitTestBehavior.opaque,
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: AnivioColors.accent,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Center(
                  child: Text(
                    'تشغيل الآن',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w900,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 9),
            GestureDetector(
              onTap: _dismissUpNext,
              behavior: HitTestBehavior.opaque,
              child: Container(
                height: 48,
                decoration: BoxDecoration(
                  color: AnivioColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: const Color(0x1FFFFFFF)),
                ),
                child: const Center(
                  child: Text(
                    'إلغاء',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w900,
                      color: AnivioColors.ink,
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

  Widget _finishOverlay({double bottomInset = 0}) {
    // Continuation lookup is AniList-keyed; no card for a
    // synthetic/Jikan negative id.
    if (_mediaId == null || _mediaId! <= 0) return const SizedBox.shrink();
    return Positioned(
      left: 16,
      right: 16,
      bottom: 92 + bottomInset,
      child: ContinueMangaCard(
        anime: Media(
          _title,
          widget.args?.cover ?? '',
          id: _mediaId,
          episodes: _eps.length,
        ),
        onOpenReader: widget.onOpenReader,
        onOpenDetails: widget.onOpenDetails,
        onDismiss: () => setState(() => _finished = false),
        forceDark: true,
      ),
    );
  }

  Widget _lockOverlay() {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final safe = MediaQuery.paddingOf(context);
    return Positioned.fill(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Stack(
          children: [
            // Unlock sits in the top corner where the lock button was,
            // never bottom-centre: that is the subtitle zone, and the
            // pill covered the Arabic line while locked (Hamza's
            // screenshots, 2026-12-20).
            Positioned(
              top: safe.top + (landscape ? 12 : 8),
              right: safe.right + (landscape ? 18 : 12) + 44,
              child: Semantics(
                button: true,
                label: 'فتح القفل',
                child: GestureDetector(
                  key: const ValueKey('unlockButton'),
                  onTap: () {
                    setState(() => _locked = false);
                    _showToast('فُتح قفل المشغّل');
                    _armChromeTimer();
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xC7101013),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: const Color(0x2EFFFFFF)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        AnivioIcon(
                          'unlock',
                          size: 17,
                          color: AnivioColour.accent2,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'فتح القفل',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            color: Color(0xFFFFFFFF),
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ],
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

  Widget _body() {
    final ep = _ep;
    final cur = _current;
    // Portrait page content under the video. The player page is
    // always dark, so this panel is a solid dark surface with light
    // text in both themes — never the glass panel, which washed out
    // to grey over the black page in the light theme.
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_resumePromptVisible && !_failed && !_unavailable) ...[
            _resumeCard(landscape: false),
            const SizedBox(height: 14),
          ],
          Container(
            padding: const EdgeInsets.fromLTRB(2, 18, 2, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  ep == null ? 'الحلقة $_startEpisode' : 'الحلقة ${ep.number}',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s21,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  [
                    if (cur?.hardsub == true)
                      'ترجمة عربية مدمجة'
                    else if (cur != null)
                      'ترجمة بواسطة الإضافات',
                    if (_b.duration > Duration.zero)
                      '${_b.duration.inMinutes} دقيقة',
                    if (_isLocal) 'منزّلة على جهازك',
                  ].join(' · '),
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s13_5,
                    color: Color(0xFFA7A3AB),
                  ),
                ),
                if (_finished && _mediaId != null && _mediaId! > 0) ...[
                  const SizedBox(height: 16),
                  ContinueMangaCard(
                    anime: Media(
                      _title,
                      widget.args?.cover ?? '',
                      id: _mediaId,
                      episodes: _eps.length,
                    ),
                    onOpenReader: widget.onOpenReader,
                    onOpenDetails: widget.onOpenDetails,
                    onDismiss: () => setState(() => _finished = false),
                    forceDark: true,
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.only(top: 24, bottom: 14),
                  child: Row(
                    children: [
                      Text(
                        'التعليقات',
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s19,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                      const Spacer(),
                      if (_commentList != null)
                        Text(
                          '${_commentList!.length}',
                          textDirection: TextDirection.ltr,
                          style: TextStyle(
                            fontFamily: AnivioType.latinFace,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFA7A3AB),
                          ),
                        ),
                    ],
                  ),
                ),
                ..._commentsBody(),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _commentsBody() {
    if (_mediaId == null) {
      return [
        Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            'التعليقات غير متاحة لهذا العمل.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              color: Color(0xFFA7A3AB),
            ),
          ),
        ),
      ];
    }
    if (_commentsFailed) {
      return [
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'تعذّر تحميل التعليقات.',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 13.5,
                    color: Color(0xFFA7A3AB),
                  ),
                ),
              ),
              _pillButton('حاول مجددًا', primary: false, onTap: _loadComments),
            ],
          ),
        ),
      ];
    }
    final list = _commentList;
    if (list == null) {
      return [
        Padding(
          padding: EdgeInsets.only(bottom: 16),
          child: Text(
            'نحمّل التعليقات…',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              color: Color(0xFFA7A3AB),
            ),
          ),
        ),
      ];
    }
    return [
      if (list.isEmpty)
        Padding(
          padding: EdgeInsets.only(bottom: 8),
          child: Text(
            'لا تعليقات على هذه الحلقة بعد — كن أول من يعلّق.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              color: Color(0xFFA7A3AB),
            ),
          ),
        ),
      for (final c in list) _commentRow(c),
      const SizedBox(height: 8),
      if (_comments.signedIn)
        Row(
          children: [
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: const Color(0x0FFFFFFF),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: const Color(0x1FFFFFFF)),
                ),
                child: Center(
                  child: AnivioAutoDirection(
                    controller: _commentDraft,
                    child: TextField(
                      controller: _commentDraft,
                      maxLength: 1000,
                      buildCounter: (
                        _, {
                        required currentLength,
                        required isFocused,
                        maxLength,
                      }) => null,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _postComment(),
                      cursorColor: AnivioColour.accent,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14,
                        color: Color(0xFFFFFFFF),
                      ),
                      decoration: InputDecoration.collapsed(
                        hintText: 'أضف تعليق…',
                        hintStyle: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 14,
                          color: Color(0xFF8E8A94),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 9),
            GestureDetector(
              key: const ValueKey('postComment'),
              onTap: _postComment,
              behavior: HitTestBehavior.opaque,
              child: Container(
                width: 48,
                height: 48,
                decoration: const BoxDecoration(
                  color: AnivioColour.accent,
                  shape: BoxShape.circle,
                ),
                child: Transform.flip(
                  flipX: true,
                  child: const Center(
                    child: AnivioIcon(
                      'send',
                      size: 18,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ],
        )
      else
        Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: Text(
            'سجّل دخولك عشان تعلّق على الحلقة.',
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              color: Color(0xFFA7A3AB),
            ),
          ),
        ),
      const SizedBox(height: 10),
    ];
  }

  Widget _commentRow(EpisodeComment c) {
    final mine = c.userId == _comments.me && c.userId.isNotEmpty;
    final initial = c.username.trim().isEmpty
        ? '؟'
        : c.username.trim().characters.first;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 13),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: AnivioColour.accent,
            ),
            child: mine
                ? const ClipOval(child: CurrentAvatar())
                : Center(
                    child: Text(
                      initial,
                      style: const TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s15,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFFFFFFFF),
                      ),
                    ),
                  ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        c.username.isEmpty ? 'مستخدم' : c.username,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s13_5,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFFFFFFFF),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _when(c.createdAt),
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s12,
                        fontWeight: FontWeight.w500,
                        color: Color(0xFF8E8A94),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  c.body,
                  style: const TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: AnivioType.s13_5,
                    height: 1.65,
                    color: Color(0xFFCFCCD2),
                  ),
                ),
              ],
            ),
          ),
          if (!mine)
            AdminShieldButton(
              source: adminRepo,
              size: 40,
              iconSize: 17,
              onTap: () => showAdminSheet(
                context,
                source: adminRepo,
                targetUserId: c.userId,
                targetName: c.username.isEmpty ? 'مستخدم' : c.username,
                deleteKind: 'episode_comment',
                deleteId: c.id,
                deleteLabel: 'حذف التعليق',
                onDeleted: () {
                  if (!mounted) return;
                  setState(() {
                    _commentList = [
                      for (final x in _commentList ?? const <EpisodeComment>[])
                        if (x.id != c.id) x,
                    ];
                  });
                },
                onMessage: _showToast,
              ),
            ),
          if (mine)
            GestureDetector(
              onTap: () async {
                try {
                  await _comments.remove(c.id);
                  await _loadComments();
                } catch (_) {
                  _showToast('تعذّر حذف التعليق');
                }
              },
              behavior: HitTestBehavior.opaque,
              child: SizedBox(
                width: 40,
                height: 40,
                child: Center(
                  child: AnivioIcon(
                    'trash-2',
                    size: 17,
                    color: Color(0xFF8E8A94),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _when(DateTime at) {
    final diff = DateTime.now().difference(at);
    if (diff.inMinutes < 1) return 'الآن';
    if (diff.inMinutes < 60) return 'قبل ${diff.inMinutes} دقيقة';
    if (diff.inHours < 24) return 'قبل ${diff.inHours} ساعة';
    if (diff.inDays < 30) return 'قبل ${diff.inDays} يوم';
    return '${at.year}/${at.month}/${at.day}';
  }

  // ---------------------------------------------------------------- sheets

  Widget _backdrop() {
    return Positioned.fill(
      child: GestureDetector(
        onTap: () {
          setState(() => _sheet = null);
          _armChromeTimer();
        },
        child: const ColoredBox(color: Color(0x8C000000)),
      ),
    );
  }

  Widget _sheetView() {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final title = switch (_sheet) {
      _Sheet.gear => 'إعدادات المشغّل',
      _Sheet.quality => 'الجودة',
      _Sheet.speed => 'سرعة التشغيل',
      _Sheet.episodes => 'الحلقات',
      _Sheet.together => 'شاهد مع أصدقائك',
      _Sheet.captions => 'التحكم بالترجمة',
      _Sheet.tracking => 'تفضيلات التتبع',
      null => '',
    };
    if (_sheet == _Sheet.together) return _partyPanel(landscape);
    final media = MediaQuery.of(context);
    final screenW = media.size.width;
    final inset = landscape ? ((screenW - 580) / 2).clamp(0.0, 400.0) : 0.0;
    // Built outside AnivioSheetLayer, so lift it above the keyboard
    // the same way the layer does.
    final keyboard = media.viewInsets.bottom;
    final available =
        media.size.height -
        keyboard -
        (landscape ? 10 : 0) -
        (keyboard > 0 ? media.viewPadding.top + 12 : 0);
    return Positioned(
      left: inset,
      right: inset,
      bottom: (landscape ? 10 : 0) + keyboard,
      // No entrance wrapper here: AnivioSheetDrag's own full-height
      // slide is the one motion (this Tween used to stack a second
      // fade+rise over it with glass off).
      child: AnivioSheetDrag(
        onDismiss: () {
          setState(() => _sheet = null);
          _armChromeTimer();
        },
        child: AnivioSheetKeyboardReveal(
          child: Builder(
            builder: (context) {
              final sheet = Container(
                constraints: BoxConstraints(
                  maxHeight: (media.size.height * (landscape ? 0.94 : 0.78))
                      .clamp(0.0, available < 0 ? 0.0 : available),
                ),
                decoration: BoxDecoration(
                  color: nativeGlassActive
                      ? const Color(0xF218181E)
                      : const Color(0xF018181E),
                  borderRadius: landscape
                      ? BorderRadius.circular(28)
                      : const BorderRadius.vertical(top: Radius.circular(28)),
                  border: Border.all(color: const Color(0x1AFFFFFF)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(0, 12, 0, 14),
                      child: SizedBox(
                        width: 44,
                        height: 5,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color(0xFF3C3C45),
                            borderRadius: BorderRadius.all(Radius.circular(99)),
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              title,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: AnivioColour.ink,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () {
                              setState(() => _sheet = null);
                              _armChromeTimer();
                            },
                            behavior: HitTestBehavior.opaque,
                            child: SizedBox(
                              width: 36,
                              height: 36,
                              child: Center(
                                child: AnivioIcon(
                                  'x',
                                  size: 16,
                                  color: AnivioColour.muted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      // Episodes is a lazy ListView.builder of its own
                      // (a long series must not build every row to open
                      // the sheet); the small sheets keep the scroll view.
                      child: _sheet == _Sheet.episodes
                          ? _episodesBody(landscape: landscape)
                          : SingleChildScrollView(
                              padding: EdgeInsets.fromLTRB(
                                20,
                                0,
                                20,
                                landscape ? 20 : 30,
                              ),
                              child: switch (_sheet) {
                                _Sheet.gear => _gearBody(),
                                _Sheet.quality => _qualityBody(),
                                _Sheet.speed => _speedBody(),
                                _Sheet.episodes => const SizedBox.shrink(),
                                _Sheet.captions => _captionsBody(),
                                _Sheet.tracking => _trackingBody(),
                                _Sheet.together => const SizedBox.shrink(),
                                null => const SizedBox.shrink(),
                              },
                            ),
                    ),
                  ],
                ),
              );
              return NativeGlassBackground(
                radius: 28,
                fallback: sheet,
                child: sheet,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _optRow({
    required String label,
    String? sub,
    String? value,
    String? icon,
    bool on = false,
    Key? key,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: Color(0x1AFFFFFF))),
        ),
        child: Row(
          children: [
            if (icon != null) ...[
              AnivioIcon(icon, size: 20, color: AnivioColour.accent2),
              const SizedBox(width: 12),
            ],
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
                      color: on
                          ? AnivioColour.accent2
                          : const Color(0xFFDDD9DE),
                    ),
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      style: const TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AnivioColors.faint,
                      ),
                    ),
                ],
              ),
            ),
            if (value != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    style: const TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AnivioColors.faint,
                    ),
                  ),
                  const SizedBox(width: 5),
                  AnivioIcon(
                    'chevron-left',
                    size: 16,
                    color: AnivioColors.faint,
                  ),
                ],
              ),
            if (on) AnivioIcon('check', size: 20, color: AnivioColour.accent2),
          ],
        ),
      ),
    );
  }

  /// Gear sheet (preview): two option rows opening sub-sheets.
  /// Quality + speed only; tiers real, never provider names.
  Widget _gearBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _optRow(
          label: 'الجودة',
          icon: 'gauge',
          value: _quality == 'auto' ? 'تلقائي' : (_quality ?? 'تلقائي'),
          key: const ValueKey('gearQuality'),
          onTap: () => setState(() => _sheet = _Sheet.quality),
        ),
        _optRow(
          label: 'السرعة',
          icon: 'play',
          value: _b.rate == 1 ? '1×' : '${_b.rate}×',
          key: const ValueKey('gearSpeed'),
          onTap: () => setState(() => _sheet = _Sheet.speed),
        ),
      ],
    );
  }

  Widget _qualityBody() {
    String desc(String k) => switch (k) {
      'auto' => 'حسب سرعة اتصالك',
      '1080p' => 'أعلى وضوح',
      '720p' => 'وضوح عالٍ',
      '480p' => 'توفير بيانات',
      _ => '',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final k in _qualityKeys)
          _optRow(
            label: k == 'auto' ? 'تلقائي' : k,
            sub: desc(k).isEmpty ? null : desc(k),
            on: _quality == k,
            key: ValueKey('quality$k'),
            onTap: () => _switchQuality(k),
          ),
      ],
    );
  }

  Widget _speedBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final r in _speeds)
          _optRow(
            label: r == 1
                ? '1×'
                : '${r == r.truncateToDouble() ? r.toInt() : r}×',
            sub: r == 1 ? 'السرعة العادية' : null,
            on: _b.rate == r,
            key: ValueKey('speed$r'),
            onTap: () => setState(() {
              Prefs.setDefaultSpeed(r);
              _b.setRate(r);
            }),
          ),
      ],
    );
  }

  Widget _appleToggle(bool value, ValueChanged<bool> onChanged) =>
      AnivioAppleSwitch(value: value, onChanged: onChanged);

  Widget _menuRow({
    required String icon,
    required String label,
    String? sub,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool last = false,
  }) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 13),
        decoration: BoxDecoration(
          border: last
              ? null
              : const Border(bottom: BorderSide(color: Color(0xFF1E1E24))),
        ),
        child: Row(
          children: [
            AnivioIcon(icon, size: 20, color: AnivioColour.accent2),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    style: const TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFE8E5EA),
                    ),
                  ),
                  if (sub != null)
                    Text(
                      sub,
                      style: const TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        height: 1.55,
                        color: AnivioColors.faint,
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(
              height: 44,
              child: Center(child: _appleToggle(value, onChanged)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _menuBox(List<Widget> rows) {
    return Container(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x1AFFFFFF))),
      ),
      child: Column(children: rows),
    );
  }

  /// Tracking preferences (preview): four Apple toggles, wired to Prefs.
  Widget _trackingBody() {
    return _menuBox([
      _menuRow(
        icon: 'check',
        label: 'تعليم كمُشاهدة عند 90%',
        value: Prefs.markWatched90,
        onChanged: (v) => setState(() => Prefs.setMarkWatched90(v)),
      ),
      _menuRow(
        icon: 'history',
        label: 'مزامنة التقدم',
        value: Prefs.syncProgress,
        onChanged: (v) => setState(() => Prefs.setSyncProgress(v)),
      ),
      _menuRow(
        icon: 'play',
        label: 'تشغيل تلقائي للحلقة التالية',
        sub: 'بعدّاد 5 ثوانٍ',
        value: Prefs.autoplayNext,
        onChanged: (v) => setState(() => Prefs.setAutoplayNext(v)),
      ),
      _menuRow(
        icon: 'skip-forward',
        label: 'تخطي المقدمة تلقائيًا',
        value: Prefs.skipIntro,
        onChanged: (v) {
          setState(() => Prefs.setSkipIntro(v));
          // Turning auto-skip on mid-opening skips it now.
          _maybeAutoSkipIntro();
        },
        last: true,
      ),
    ]);
  }

  /// Subtitle control (preview): show toggle, size/background sliders,
  /// position segmented. Hardsub is burned in — said honestly.
  Widget _captionsBody() {
    final cur = _current;
    final hardsub = cur?.hardsub ?? true;
    Widget sliderRow(
      String icon,
      String label,
      String value,
      double v,
      double min,
      double max,
      ValueChanged<double> onChanged,
    ) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(4, 13, 4, 5),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                AnivioIcon(icon, size: 18, color: AnivioColour.accent2),
                const SizedBox(width: 9),
                Text(
                  label,
                  style: const TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFFE8E5EA),
                  ),
                ),
                const Spacer(),
                Text(
                  value,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFamily: AnivioFonts.latin,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AnivioColors.muted,
                  ),
                ),
              ],
            ),
            SliderTheme(
              data: SliderThemeData(
                activeTrackColor: AnivioColors.accent,
                inactiveTrackColor: const Color(0xFF2C2C34),
                thumbColor: const Color(0xFFFFFFFF),
                trackHeight: 5,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 12),
              ),
              child: nativeGlassActive && !hardsub
                  ? SizedBox(
                      height: 44,
                      child: NativeGlassSlider(
                        value: ((v - min) / (max - min)).clamp(0.0, 1.0),
                        rtl: false,
                        onChanged: (t) => onChanged(min + t * (max - min)),
                      ),
                    )
                  : Slider(
                      value: v,
                      min: min,
                      max: max,
                      onChanged: hardsub ? null : onChanged,
                    ),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _menuBox([
          _menuRow(
            icon: 'captions',
            label: 'إظهار الترجمة',
            // Honest states: hardsub is burned in and cannot hide;
            // softsub off is the user's own choice and the episode
            // then plays without Arabic subtitles — never claimed
            // as Arabic while off.
            sub: hardsub
                ? 'مدمجة في الفيديو — ما تنخفاش'
                : _subsOn
                ? 'ترجمة عربية'
                : 'مطفية باختيارك — الحلقة تشتغل بلا ترجمة عربية',
            value: hardsub ? true : _subsOn,
            onChanged: (v) async {
              if (hardsub || cur == null) return;
              setState(() => _subsOn = v);
              Prefs.setShowSubtitles(v);
              try {
                await _applySub(cur);
              } on _SubtitleLoadException {
                if (mounted) setState(() => _subsOn = false);
                Prefs.setShowSubtitles(false);
                _showToast('تعذّر تحميل الترجمة العربية');
              }
            },
            last: true,
          ),
        ]),
        sliderRow(
          'type',
          'حجم الخط',
          '${_subSize.round()}',
          _subSize,
          12,
          23,
          (v) => setState(() {
            _subSize = v;
            Prefs.setSubtitleSize(v);
            _b.setSubtitleStyle(size: _subSize, bg: _subBg, pos: _subPos);
          }),
        ),
        sliderRow(
          'square',
          'خلفية الترجمة',
          '${(_subBg * 100).round()}%',
          _subBg,
          0,
          0.92,
          (v) => setState(() {
            _subBg = v;
            _b.setSubtitleStyle(size: _subSize, bg: _subBg, pos: _subPos);
          }),
        ),
        const SizedBox(height: 10),
        GlassSegmented(
          labels: const ['أسفل', 'الوسط', 'أعلى'],
          selected: _subPos,
          enabled: !hardsub,
          height: 44,
          onPick: (i) => setState(() {
            _subPos = i;
            _b.setSubtitleStyle(size: _subSize, bg: _subBg, pos: _subPos);
          }),
        ),
      ],
    );
  }

  /// Episodes sheet body: lazy rows (only the visible window builds,
  /// however long the series), parked at the current episode on open
  /// via [_episodesScroll]. Row design/texts are the approved ones.
  Widget _episodesBody({required bool landscape}) {
    final padding = EdgeInsets.fromLTRB(20, 0, 20, landscape ? 20 : 30);
    if (_eps.isEmpty) {
      return Padding(
        padding: padding,
        child: Text(
          'لا حلقات متاحة بعد.',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14,
            color: AnivioColour.muted,
          ),
        ),
      );
    }
    final cover = widget.args?.cover ?? '';
    return ListView.builder(
      controller: _episodesScroll,
      padding: padding,
      itemCount: _eps.length,
      // Offscreen rows (and their thumbs) are disposed, not kept.
      addAutomaticKeepAlives: false,
      itemBuilder: (context, k) => GestureDetector(
        key: ValueKey('episode${_eps[k].number}'),
        onTap: () => _go(k),
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 12),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: Color(0x1AFFFFFF))),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: SizedBox(
                  width: 82,
                  height: 50,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (cover.startsWith('http'))
                        CachedNetworkImage(
                          imageUrl: cover,
                          fit: BoxFit.cover,
                          // 82 logical wide: cache at 2x display
                          // size, not full cover width.
                          memCacheWidth: 164,
                          errorWidget: (_, _, _) =>
                              const ColoredBox(color: Color(0xFF2A0A18)),
                        )
                      else
                        const ColoredBox(color: Color(0xFF2A0A18)),
                      const Center(
                        child: AnivioIcon(
                          'play',
                          size: 17,
                          color: Color(0xFFFFFFFF),
                          filled: true,
                        ),
                      ),
                      PositionedDirectional(
                        start: 7,
                        bottom: 4,
                        child: Text(
                          'EP ${_eps[k].number}',
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(
                            fontFamily: AnivioFonts.latin,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFFFFFFF),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'الحلقة ${_eps[k].number}',
                      style: const TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w900,
                        color: AnivioColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _isWatched(_eps[k].number)
                          ? 'اكتملت'
                          : _resumeSecs[_eps[k].number] != null
                          ? 'توقفت عند ${_fmt(Duration(seconds: _resumeSecs[_eps[k].number]!))}'
                          : _eps[k].durationSeconds != null
                          ? '${_eps[k].durationSeconds! ~/ 60} دقيقة'
                          : 'لم تبدأ',
                      style: const TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 12.5,
                        color: AnivioColors.faint,
                      ),
                    ),
                    if (_resumeSecs[_eps[k].number] != null &&
                        _eps[k].durationSeconds != null) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: LinearProgressIndicator(
                          value:
                              (_resumeSecs[_eps[k].number]! /
                                      _eps[k].durationSeconds!)
                                  .clamp(0.0, 1.0),
                          minHeight: 5,
                          color: AnivioColors.accent,
                          backgroundColor: const Color(0xFF2A2A31),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: _isWatched(_eps[k].number)
                          ? const Color(0x2434D399)
                          : k == _i
                          ? const Color(0x24E11D48)
                          : AnivioColors.surfaceRaised,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _isWatched(_eps[k].number)
                          ? 'شوهدت'
                          : k == _i
                          ? 'جارٍ المشاهدة'
                          : _resumeSecs[_eps[k].number] != null
                          ? 'أكمل'
                          : 'لم تبدأ',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: _isWatched(_eps[k].number)
                            ? AnivioColors.ok
                            : k == _i
                            ? AnivioColour.accent2
                            : AnivioColors.faint,
                      ),
                    ),
                  ),
                  if (_downloads.completedFor(
                        DownloadKind.episode,
                        _title,
                        _eps[k].number,
                        mediaId: _mediaId,
                      ) !=
                      null) ...[
                    const SizedBox(height: 5),
                    AnivioIcon(
                      'download',
                      size: 15,
                      color: AnivioColour.accent2,
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---- Watch party (rooms 0007) ----

  void _partyBroadcastSoon() {
    if (!_partyHost) return;
    // Let the engine settle into the new state first.
    Timer(const Duration(milliseconds: 350), _partyBroadcast);
  }

  Future<void> _partyBroadcast() async {
    final room = _partyRoom;
    if (room == null || !_partyHost) return;
    try {
      await _rooms.broadcast(
        room.id,
        playing: _b.playing,
        positionSeconds: _b.position.inSeconds,
        episode: _currentEpisode,
      );
    } catch (_) {}
  }

  bool _partyPollBusy = false;

  void _partyStartPoll() {
    _partyPoll?.cancel();
    _partyPoll = Timer.periodic(const Duration(seconds: 3), (_) async {
      // A slow tick must not stack duplicate room/message requests on
      // top of itself; the next tick catches up.
      if (_partyPollBusy) return;
      _partyPollBusy = true;
      try {
        await _partyPollTick();
      } finally {
        _partyPollBusy = false;
      }
    });
  }

  Future<void> _partyPollTick() async {
    final room = _partyRoom;
    if (room == null) return;
    var episode = room.episode;
    if (_partyHost) {
      episode = _currentEpisode;
      if (room.episode != episode && mounted) {
        setState(() => _partyRoom = room.copyWith(episode: episode));
      }
      await _partyBroadcast();
    } else {
      try {
        final fresh = await _rooms.room(room.id);
        if (!mounted || _partyRoom?.id != room.id) return;
        if (fresh == null) {
          // Host left and closed the room: say so, stop following.
          _partyPoll?.cancel();
          setState(() {
            _partyRoom = null;
            _partyMessages = const [];
          });
          _showToast('انقفلت الغرفة — المضيف غادر');
          return;
        }
        episode = fresh.episode;
        setState(() => _partyRoom = fresh.copyWith(joined: true));
        _partyFollow(fresh);
      } catch (_) {}
    }
    try {
      final messages = await _rooms.messages(room.id, episode: episode);
      // Unchanged list: skip the rebuild (this fired every 3s even
      // when nobody had said anything).
      final unchanged =
          messages.length == _partyMessages.length &&
          (messages.isEmpty || messages.last.id == _partyMessages.last.id);
      if (mounted && _partyRoom?.id == room.id && !unchanged) {
        setState(() => _partyMessages = messages);
      }
    } catch (_) {}
  }

  /// Member side: match the host's play/pause and position when the
  /// drift is real (>2.5s), never fighting small clock differences.
  void _partyFollow(Room room) {
    if (_partyHost) return;
    if (room.episode != _currentEpisode && !_partySwitchingEpisode) {
      final index = _eps.indexWhere((e) => e.number == room.episode);
      if (index >= 0) {
        _partySwitchingEpisode = true;
        unawaited(
          _go(index).whenComplete(() => _partySwitchingEpisode = false),
        );
        return;
      }
    }
    if (!_b.ready || _loading) return;
    final target = Duration(seconds: room.livePositionSeconds);
    if ((_b.position - target).abs() > const Duration(milliseconds: 2500)) {
      _b.seekTo(target);
    }
    if (room.playing && !room.hostStale && !_b.playing) {
      _b.play();
    } else if ((!room.playing || room.hostStale) && _b.playing) {
      _b.pause();
    }
  }

  /// Opened from a room (join by code / room card): join it, start
  /// the host's episode and sync to the host's live position.
  Future<void> _joinInitialRoom() async {
    final code = widget.args?.roomCode;
    if (code == null || code.isEmpty || !mounted) return;
    try {
      final room = await _rooms.joinByCode(code);
      if (!mounted) return;
      setState(() {
        _partyRoom = room;
        _partyNotReady = false;
      });
      _partyStartPoll();
      if (room.hostId != _rooms.me) {
        // Seed the resume point with the host's live position so
        // playback opens where the host is, not from the start.
        _resumeSecs[room.episode] = room.livePositionSeconds;
        _resumeBannerDismissed = true;
      }
      if (!_started && _variants.isNotEmpty) {
        await _watch();
      }
      _partyFollow(room);
      _showToast('انضممت لغرفة ${room.title}');
    } on RoomsNotReadyException {
      if (mounted) setState(() => _partyNotReady = true);
    } catch (_) {
      _showToast('ما تمّش الانضمام للغرفة، حاول مرة ثانية');
    }
  }

  Future<void> _partyCreate() async {
    if (_partyBusy) return;
    setState(() => _partyBusy = true);
    try {
      final room = await _rooms.createRoom(
        title: 'مشاهدة $_title',
        mediaId: _mediaId,
        mediaTitle: _title,
        episode: _currentEpisode,
        isPublic: _partyPublic,
        duration: _partyDuration,
      );
      if (!mounted) return;
      setState(() {
        _partyRoom = room;
        _partyNotReady = false;
      });
      _partyStartPoll();
      await _partyBroadcast();
      _showToast('انفتحت الغرفة — رمزها ${room.code}');
    } on RoomsNotReadyException {
      if (mounted) setState(() => _partyNotReady = true);
    } catch (_) {
      _showToast('ما تمّش فتح الغرفة، حاول مرة ثانية');
    } finally {
      if (mounted) setState(() => _partyBusy = false);
    }
  }

  Future<void> _partyJoin() async {
    final code = _partyCode.text.trim();
    if (code.isEmpty || _partyBusy) {
      if (code.isEmpty) _showToast('اكتب رمز الغرفة');
      return;
    }
    setState(() => _partyBusy = true);
    try {
      final room = await _rooms.joinByCode(code);
      if (!mounted) return;
      setState(() {
        _partyRoom = room;
        _partyNotReady = false;
      });
      _partyCode.clear();
      _partyStartPoll();
      _partyFollow(room);
      _showToast('انضممت لغرفة ${room.title}');
    } on RoomsNotReadyException {
      if (mounted) setState(() => _partyNotReady = true);
    } catch (e) {
      _showToast(
        '$e'.contains('ما لقينا')
            ? 'ما لقينا غرفة بهذا الرمز — تأكد منه'
            : 'ما تمّش الانضمام، حاول مرة ثانية',
      );
    } finally {
      if (mounted) setState(() => _partyBusy = false);
    }
  }

  Future<void> _partyLeave() async {
    final room = _partyRoom;
    final wasHost = _partyHost;
    _partyPoll?.cancel();
    if (mounted) {
      setState(() {
        _partyRoom = null;
        _partyMessages = const [];
      });
    }
    if (room != null) {
      try {
        await _rooms.leave(room);
        if (wasHost) _showToast('انقفلت الغرفة');
      } catch (_) {}
    }
  }

  Future<void> _partySend() async {
    final room = _partyRoom;
    final text = _partyDraft.text.trim();
    if (room == null || text.isEmpty) return;
    // The thread is the episode actually being watched: for the
    // host that is the current episode (room.episode lagged behind
    // after a switch and sent messages to the wrong thread).
    final episode = _partyHost ? _currentEpisode : room.episode;
    try {
      await _rooms.sendMessage(room.id, text, episode: episode);
      _partyDraft.clear();
      final messages = await _rooms.messages(room.id, episode: episode);
      if (mounted) setState(() => _partyMessages = messages);
    } catch (_) {
      _showToast('ما تمّش الإرسال، حاول مرة ثانية');
    }
  }

  Widget _partyButton(
    String label,
    VoidCallback? onTap, {
    bool primary = false,
    bool busy = false,
  }) {
    if (!busy) {
      return GlassPillButton(
        onTap: onTap,
        title: label,
        prominent: primary,
        height: 50,
        fallback: GestureDetector(
          onTap: onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            constraints: const BoxConstraints(minHeight: 50),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
            decoration: BoxDecoration(
              color: primary ? AnivioColour.accent : AnivioColors.surfaceRaised,
              borderRadius: BorderRadius.circular(15),
              border: Border.all(color: const Color(0x1FFFFFFF)),
            ),
            child: Center(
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
                        color: AnivioColors.ink,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 50),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        decoration: BoxDecoration(
          color: primary ? AnivioColour.accent : AnivioColors.surfaceRaised,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: const Color(0x1FFFFFFF)),
        ),
        child: Center(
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
                    color: AnivioColors.ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _partyField(
    TextEditingController controller,
    String hint, {
    bool message = false,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 50),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: AnivioColors.surfaceRaised,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: const Color(0x1FFFFFFF)),
      ),
      alignment: Alignment.center,
      child: AnivioAutoDirection(
        controller: controller,
        child: TextField(
          controller: controller,
          maxLength: message ? 1000 : null,
          buildCounter: (
            _, {
            required currentLength,
            required isFocused,
            maxLength,
          }) => null,
          textInputAction: message ? TextInputAction.send : null,
          onSubmitted: message ? (_) => _partySend() : null,
          cursorColor: AnivioColour.accent,
          style: const TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
            color: AnivioColors.ink,
          ),
          decoration: InputDecoration.collapsed(
            hintText: hint,
            hintStyle: const TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: AnivioColors.muted,
            ),
          ),
        ),
      ),
    );
  }

  /// Party panel body as slivers so room messages build lazily
  /// (SliverList.builder) instead of every message on panel open /
  /// poll rebuild. Same texts, order and spacing as the column was.
  List<Widget> _partySlivers() {
    const titleStyle = TextStyle(
      fontFamily: AnivioType.arabicFace,
      fontSize: 22,
      fontWeight: FontWeight.w900,
      color: AnivioColors.ink,
    );
    const bodyStyle = TextStyle(
      fontFamily: AnivioType.arabicFace,
      fontSize: 14.5,
      height: 1.85,
      fontWeight: FontWeight.w500,
      color: AnivioColors.muted,
    );
    if (!_rooms.configured || !_rooms.signedIn) {
      return const [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('سجّل دخولك أولًا', style: titleStyle),
              SizedBox(height: 9),
              Text(
                'المشاهدة الجماعية مربوطة بحسابك في Anivio — سجّل دخولك وارجع هنا.',
                style: bodyStyle,
              ),
            ],
          ),
        ),
      ];
    }
    if (_partyNotReady) {
      return const [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'الغرف تستنى تفعيل الخادم',
                key: ValueKey('togetherNotReady'),
                style: titleStyle,
              ),
              SizedBox(height: 9),
              Text(
                'المشاهدة الجماعية جاهزة في التطبيق، وتستنى تفعيل الخادم '
                'عشان تنفتح.',
                style: bodyStyle,
              ),
            ],
          ),
        ),
      ];
    }
    final room = _partyRoom;
    if (room == null) {
      return [
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('شاهدوا مع بعض', style: titleStyle),
              const SizedBox(height: 18),
              GlassSegmented(
                labels: const ['خاصة بالرمز', 'عامة'],
                selected: _partyPublic ? 1 : 0,
                height: 46,
                onPick: (i) => setState(() => _partyPublic = i == 1),
              ),
              const SizedBox(height: 14),
              const Text(
                'مدة الغرفة (تنحذف بروحها بعدها)',
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                  color: AnivioColors.ink,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (label, value) in [
                    ('ساعة', Duration(hours: 1)),
                    ('6 ساعات', Duration(hours: 6)),
                    ('يوم', Duration(days: 1)),
                    ('3 أيام', Duration(days: 3)),
                    ('أسبوع', Duration(days: 7)),
                  ])
                    GlassChip(
                      label: label,
                      on: _partyDuration == value,
                      height: 40,
                      onTap: () => setState(() => _partyDuration = value),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                _partyPublic ? 'الغرفة العامة تظهر لكل المستخدمين في المجتمع.' : 'الغرفة الخاصة ما تظهرش في القائمة — يدخلها بس اللي عنده الرمز.',
                style: bodyStyle,
              ),
              const SizedBox(height: 14),
              _partyButton(
                _partyBusy ? 'جارٍ فتح الغرفة…' : 'افتح غرفة لهذه الحلقة',
                _partyBusy ? null : _partyCreate,
                primary: true,
                busy: _partyBusy,
              ),
              const SizedBox(height: 12),
              _partyField(_partyCode, 'رمز الغرفة'),
              const SizedBox(height: 10),
              _partyButton('انضم بالرمز', _partyBusy ? null : _partyJoin),
            ],
          ),
        ),
      ];
    }
    return [
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(room.title, style: titleStyle, maxLines: 2),
            const SizedBox(height: 9),
            Text(
              'الرمز ${room.code} · ${room.memberCount} في الغرفة · '
              'الحلقة ${room.episode}'
              ' · ${room.isPublic ? 'عامة' : 'خاصة'}'
              '${room.expiryLabel.isEmpty ? '' : ' · ${room.expiryLabel}'}'
              '${_partyHost ? ' · أنت المضيف، تشغيلك يمشي على الكل' : ' · أنت تتبع المضيف'}'
              '${room.episode != _currentEpisode ? '\nالغرفة على الحلقة ${room.episode} وأنت على $_currentEpisode — بدّل الحلقة عشان تتزامنوا.' : ''}',
              style: bodyStyle,
            ),
            const SizedBox(height: 12),
            _partyButton('انسخ رمز الغرفة وشاركه', () async {
              await Clipboard.setData(ClipboardData(text: room.code));
              _showToast('اننسخ رمز الغرفة ${room.code}');
            }),
            const SizedBox(height: 18),
            Row(
              children: [
                const Expanded(child: Text('محادثة الغرفة', style: titleStyle)),
                AdminShieldButton(
                  source: adminRepo,
                  onTap: () => showAdminSheet(
                    context,
                    source: adminRepo,
                    targetUserId: room.hostId,
                    targetName: 'مضيف الغرفة',
                    deleteKind: 'room',
                    deleteId: room.id,
                    deleteLabel: 'حذف الغرفة',
                    onDeleted: () {
                      if (!mounted) return;
                      setState(() {
                        _partyRoom = null;
                        _partyMessages = const [];
                      });
                    },
                    onMessage: _showToast,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 9),
            if (_partyMessages.isEmpty)
              const Text(
                'لا رسائل بعد — ابدأ الكلام مع اللي يشاهدوا معاك.',
                style: bodyStyle,
              ),
          ],
        ),
      ),
      SliverList.builder(
        itemCount: _partyMessages.length,
        addAutomaticKeepAlives: false,
        itemBuilder: (context, index) {
          final m = _partyMessages[index];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      m.author,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                        color: AnivioColour.accent2,
                      ),
                    ),
                  ),
                  if (m.userId != _rooms.me)
                    AdminShieldButton(
                      source: adminRepo,
                      size: 32,
                      iconSize: 16,
                      onTap: () => showAdminSheet(
                        context,
                        source: adminRepo,
                        targetUserId: m.userId,
                        targetName: m.author,
                        deleteKind: 'room_message',
                        deleteId: m.id,
                        deleteLabel: 'حذف الرسالة',
                        onDeleted: () {
                          if (!mounted) return;
                          setState(() {
                            _partyMessages = [
                              for (final x in _partyMessages)
                                if (x.id != m.id) x,
                            ];
                          });
                        },
                        onMessage: _showToast,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(m.body, style: bodyStyle),
              const SizedBox(height: 12),
            ],
          );
        },
      ),
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: _partyField(
                    _partyDraft,
                    'علّق على الحلقة ${_partyHost ? _currentEpisode : room.episode}…',
                    message: true,
                  ),
                ),
                const SizedBox(width: 10),
                _partyButton('إرسال', _partySend, primary: true),
              ],
            ),
            const SizedBox(height: 14),
            _partyButton('غادر الغرفة', _partyLeave),
          ],
        ),
      ),
    ];
  }

  /// Watch-party side panel (preview layout), wired to rooms
  /// (0007): create/join, host broadcast, member follow, room chat.
  /// Until the migration is pasted it shows the honest waiting state.
  Widget _partyPanel(bool landscape) {
    final media = MediaQuery.of(context);
    final w = media.size.width;
    return Positioned(
      top: 0,
      // The room-code and chat fields live at the panel's bottom:
      // shrink the panel to the space above the keyboard instead of
      // letting the keyboard cover them.
      bottom: media.viewInsets.bottom,
      right: 0,
      width: landscape
          ? (w * 0.46).clamp(0.0, 360.0)
          : (w * 0.84).clamp(0.0, 332.0),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 320),
        curve: const Cubic(0.2, 0.9, 0.3, 1),
        builder: (context, t, child) => nativeGlassActive
            ? child!
            : Transform.translate(
                offset: Offset(70 * (1 - t), 0),
                child: child,
              ),
        child: Container(
          padding: EdgeInsets.fromLTRB(21, landscape ? 28 : 54, 21, 30),
          decoration: const BoxDecoration(
            color: Color(0xFF101014),
            borderRadius: BorderRadius.horizontal(left: Radius.circular(26)),
            border: Border(left: BorderSide(color: Color(0x17FFFFFF))),
          ),
          child: AnivioSheetKeyboardReveal(
            child: CustomScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'شاهد مع أصدقائك',
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                                color: AnivioColors.ink,
                              ),
                            ),
                          ),
                          GestureDetector(
                            onTap: () {
                              setState(() => _sheet = null);
                              _armChromeTimer();
                            },
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              height: 40,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 17,
                              ),
                              decoration: BoxDecoration(
                                color: AnivioColors.surfaceRaised,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: const Color(0x1FFFFFFF),
                                ),
                              ),
                              child: const Center(
                                child: Text(
                                  'إغلاق',
                                  style: TextStyle(
                                    fontFamily: AnivioType.arabicFace,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w900,
                                    color: AnivioColors.ink,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      Row(
                        textDirection: TextDirection.ltr,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          for (var i = 0; i < 3; i++) ...[
                            // Invite circles really copy the room
                            // code (they were decorative before).
                            GestureDetector(
                              key: ValueKey('partyInvite$i'),
                              onTap: () async {
                                final room = _partyRoom;
                                if (room == null) {
                                  _showToast('افتح غرفة أولًا عشان تدعو');
                                  return;
                                }
                                await Clipboard.setData(
                                  ClipboardData(text: room.code),
                                );
                                _showToast('اننسخ رمز الغرفة ${room.code}');
                              },
                              behavior: HitTestBehavior.opaque,
                              child: Container(
                                width: 54,
                                height: 54,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0xFF45454F),
                                    width: 2,
                                  ),
                                ),
                                child: const Center(
                                  child: Text(
                                    '+',
                                    style: TextStyle(
                                      fontSize: 23,
                                      color: Color(0xFF8F8B96),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 11),
                          ],
                        ],
                      ),
                      const SizedBox(height: 18),
                    ],
                  ),
                ),
                ..._partySlivers(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _toastView() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(999),
        boxShadow: const [
          BoxShadow(
            color: Color(0x80000000),
            blurRadius: 34,
            offset: Offset(0, 14),
          ),
        ],
      ),
      child: Text(
        _toast!,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 13.5,
          fontWeight: FontWeight.w900,
          color: Color(0xFF111111),
        ),
      ),
    );
  }
}

/// Engine stand-in when media_kit cannot start: every open fails, so
/// the player's honest error state shows.
class _UnavailableBackend extends PlayerBackend {
  String? _error;
  @override
  Future<void> open(PlayableStream s) async {
    _error = 'engine unavailable';
    notifyListeners();
  }

  @override
  bool get ready => false;
  @override
  bool get playing => false;
  @override
  bool get buffering => false;
  @override
  String? get error => _error;
  @override
  double get rate => 1;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get duration => Duration.zero;
  @override
  bool get completed => false;
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> seekTo(Duration d) async {}
  @override
  Future<void> setRate(double r) async {}
  @override
  Future<void> setSubtitle(SubtitleTrack? t) async {}
  @override
  Widget view(PlayerChrome chrome) => videoSurface();
}
