// Shared fakes for the Phase 4 player/reader/downloads/AI wiring.
// None touches the network, the engine, or secure storage.
import 'package:flutter/widgets.dart';

import 'package:anivio/data/api/api_client.dart';
import 'package:anivio/data/api/backend_client.dart';
import 'package:anivio/data/mia_preferences.dart';
import 'package:anivio/data/mia_repository.dart';
import 'package:anivio/data/typed_models.dart';
import 'package:anivio/player/player_backend.dart';
import 'package:anivio/player/stream_source.dart';

/// Stream source answering from fields: episode numbers and the
/// variants every episode serves (or a per-episode override / error).
class FakeStreamSource implements StreamSource {
  List<int> episodeNumbers = const [1, 2, 3];
  List<PlayableStream> variants = const [];
  Object? episodesError;
  Object? streamsError;
  final List<int> streamsAsked = [];

  @override
  Future<List<Episode>> episodes(String animeId) async {
    if (episodesError != null) throw episodesError!;
    return [for (final n in episodeNumbers) Episode(id: 'fake|$n', number: n)];
  }

  @override
  Future<List<PlayableStream>> streams(Episode episode) async {
    streamsAsked.add(episode.number);
    if (streamsError != null) throw streamsError!;
    return variants;
  }
}

PlayableStream fakeVariant(
  String quality, {
  String? url,
  bool hardsub = true,
  bool isM3u8 = false,
  Map<String, String> headers = const {},
  List<SubtitleTrack> subtitles = const [],
  String provider = 'fake',
  bool ipBound = false,
}) => PlayableStream(
  url: url ?? 'https://cdn.example/$quality.mp4',
  audio: AudioKind.sub,
  quality: quality,
  isM3u8: isM3u8,
  hardsub: hardsub,
  headers: headers,
  subtitles: subtitles,
  provider: provider,
  ipBound: ipBound,
);

/// Player engine double: records opens/seeks/subtitles, lets tests
/// drive position/duration/completion/error.
class FakePlayerBackend extends PlayerBackend {
  final List<PlayableStream> opened = [];
  final List<Duration> seeks = [];
  final List<SubtitleTrack?> subtitlesSet = [];
  final Set<String> failUrls = {};
  bool _playing = false;
  bool _ready = false;
  final bool _buffering = false;
  bool _completed = false;
  String? _error;
  double _rate = 1;
  Duration _position = Duration.zero;
  Duration _duration = const Duration(minutes: 24);

  @override
  Future<void> open(PlayableStream s) async {
    opened.add(s);
    if (failUrls.contains(s.url)) {
      _error = 'boom';
      _ready = false;
      _playing = false;
    } else {
      _error = null;
      _ready = true;
      _playing = true;
      _completed = false;
      _position = Duration.zero;
    }
    notifyListeners();
  }

  void setPosition(Duration d) {
    _position = d;
    notifyListeners();
  }

  void setDuration(Duration d) {
    _duration = d;
    _ready = d > Duration.zero;
    notifyListeners();
  }

  void complete() {
    _completed = true;
    _playing = false;
    _position = _duration;
    notifyListeners();
  }

  void fail(String message) {
    _error = message;
    notifyListeners();
  }

  @override
  bool get ready => _ready;
  @override
  bool get playing => _playing;
  @override
  bool get buffering => _buffering;
  @override
  String? get error => _error;
  @override
  double get rate => _rate;
  @override
  Duration get position => _position;
  @override
  Duration get duration => _duration;
  @override
  bool get completed => _completed;

  @override
  Future<void> play() async {
    _playing = true;
    notifyListeners();
  }

  @override
  Future<void> pause() async {
    _playing = false;
    notifyListeners();
  }

  @override
  Future<void> seekTo(Duration d) async {
    seeks.add(d);
    _position = d;
    if (d < _duration) _completed = false;
    notifyListeners();
  }

  @override
  Future<void> setRate(double r) async {
    _rate = r;
    notifyListeners();
  }

  @override
  Future<void> setSubtitle(SubtitleTrack? t) async {
    subtitlesSet.add(t);
  }

  @override
  Widget view(PlayerChrome chrome) => const SizedBox.expand();
}

/// Mia repository double: answers from fields, records questions.
class FakeMiaRepo extends MiaRepository {
  FakeMiaRepo({bool signedIn = false})
    : _signedIn = signedIn,
      super(
        BackendClient(ApiClient()),
        tokenProvider: () async => signedIn ? 'test-jwt' : null,
        signedIn: () => signedIn,
      );

  final bool _signedIn;
  @override
  bool get signedIn => _signedIn;

  String reply = 'رد تجريبي';
  MiaReply? structuredReply;

  /// When non-empty, replies are popped in order (retry flows).
  final List<MiaReply> replyQueue = [];
  Object? error;
  final List<String> questions = [];
  final List<String?> intents = [];
  final List<MiaScreenContext?> contexts = [];
  final List<List<MiaProgress>?> progressOverrides = [];
  final List<MiaResponseStyle?> styles = [];
  final List<bool?> useLibraryFlags = [];
  final List<bool?> allowRevealFlags = [];
  final List<MiaReveal?> reveals = [];
  final List<String> confirmedTokens = [];
  MiaConfirmResult confirmResult = const MiaConfirmResult(
    status: 'confirmed',
    executed: false,
    undoToken: 'undo-1',
  );

  @override
  Future<MiaReply> chat(
    String message, {
    String? conversationId,
    String? intent,
    MiaScreenContext? screenContext,
    MiaReveal? reveal,
    List<MiaProgress>? progressOverride,
    MiaResponseStyle? style,
    bool? useLibrary,
    bool? allowReveal,
  }) async {
    questions.add(message);
    intents.add(intent);
    contexts.add(screenContext);
    progressOverrides.add(progressOverride);
    styles.add(style);
    useLibraryFlags.add(useLibrary);
    allowRevealFlags.add(allowReveal);
    reveals.add(reveal);
    if (error != null) throw error!;
    if (replyQueue.isNotEmpty) return replyQueue.removeAt(0);
    return structuredReply ??
        MiaReply(conversationId: 'c1', text: reply, guest: !_signedIn);
  }

  @override
  Future<MiaConfirmResult> confirmAction(String token) async {
    confirmedTokens.add(token);
    if (error != null) throw error!;
    return confirmResult;
  }
}
