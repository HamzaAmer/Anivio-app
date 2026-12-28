// Community, rebuilt from the design reference.
//
// Reference: docs/design/reference.html (main), <section
// data-screen="community">, rendered at 402x874. Tokens:
// app/lib/design/anivio_tokens.dart. Icons: app/lib/design/anivio_icons.dart.
//
// The reference's phone carries `glass-off`, so every surface here is the
// reference's flat fallback, not its glass gradient: .app-head, .composer,
// .post, .chip and .icon-btn are #141418 with a #26262e border, .live-card is
// #1e1218 with a crimson border, and the tag and action pills are #1d1d23.
// No colour gradients: the five post avatars are the base colour of each
// gradient the reference paints on them.
//
// Data: real Supabase posts/replies/likes through [CommunitySource]
// and work rooms / watch party through [RoomsSource] (migration
// 0007). Until 0007 is pasted in the Supabase dashboard the rooms
// section shows an honest waiting state; discussions stay real.
// There is no post-category column, so no category chips are faked.
//
// Scope: the community section only. The bottom navigation, the AI button and
// the toast are shell chrome in the reference, so they are not built here; the
// section keeps its own bottom padding.
import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart'
    show
        InputDecoration,
        Material,
        TextCapitalization,
        TextField,
        TextInputAction;

import '../data/app_state.dart'
    show adminRepo, communityRepo, notificationsTick, roomsRepo, tabRetapTick, userTick;
import '../data/notification_preferences.dart';
import '../data/repositories/admin_repository.dart'
    show moderationErrorAr;
import '../data/repositories/community_repository.dart';
import '../data/repositories/rooms_repository.dart';
import '../design/anivio_icons.dart';
import '../design/anivio_palette.dart';
import '../design/anivio_tokens.dart';
import '../design/anivio_text_direction.dart';
import '../design/anivio_motion.dart';
import '../design/anivio_sheet.dart';
import '../design/anivio_design_system.dart';
import '../glass/native_glass.dart';
import '../design/sakura_loading.dart';
import '../design/sakura_refresh.dart';
import '../data/rewards.dart' show RewardsRepository;
import 'admin_actions.dart' show AdminShieldButton, showAdminSheet;
import 'leaderboard_card.dart' show LeaderboardCard;
import 'nav_args.dart';
import 'real_data_widgets.dart';
import 'rewards_widgets.dart'
    show CosmeticsBuilder, FramedAvatar, TitleBadge;

/// Field/pill fill kept for inputs and sheets (fields and chips
/// are allowed in the no-cards preview; cards are not).
Color get _pill => anivioTone(0xFF1D1D23);
Color get _pillBorder => anivioTone(0xFF2E2E37);

/// Approved no-cards preview hairline: white .09 on dark,
/// ink .10 on light — rows sit directly on the background.
Color get _hairline =>
    anivioLightMode ? const Color(0x1A171216) : const Color(0x17FFFFFF);
Color get _postBody => anivioTone(0xFFE3DFE5);
Color get _avatarRing => anivioTone(0x47FFFFFF);

class ReferenceCommunityScreen extends StatefulWidget {
  const ReferenceCommunityScreen({
    super.key,
    this.source,
    this.roomsSource,
    this.onOpenLogin,
    this.onOpenNotifications,
    this.onOpenPlayer,
    this.focusPostId,
    this.focusEpoch = 0,
  });

  /// Community data. Null uses the Supabase repository; tests fake it.
  final CommunitySource? source;

  /// Rooms data. Null uses the Supabase repository; tests fake it.
  final RoomsSource? roomsSource;

  /// Signed-out prompt button.
  final VoidCallback? onOpenLogin;

  /// The header bell.
  final VoidCallback? onOpenNotifications;

  /// Opens the player on a room's episode, joined and synced.
  final OpenPlayer? onOpenPlayer;

  /// Post to open (from a notification), with an epoch so the
  /// same post can be re-opened on a later notification tap.
  final String? focusPostId;
  final int focusEpoch;

  @override
  State<ReferenceCommunityScreen> createState() =>
      _ReferenceCommunityScreenState();
}

class _ReferenceCommunityScreenState extends State<ReferenceCommunityScreen>
    with WidgetsBindingObserver {
  final TextEditingController _draft = TextEditingController();
  final TextEditingController _replyDraft = TextEditingController();

  CommunitySource get _source => widget.source ?? communityRepo;
  RoomsSource get _rooms => widget.roomsSource ?? roomsRepo;

  List<Post>? _posts;
  bool _failed = false;

  /// Endless discussions: feed pages append on scroll.
  final ScrollController _scroll = ScrollController();
  bool _feedMoreBusy = false;
  bool _feedMoreFailed = false;
  bool _feedEnded = false;
  int _feedFetched = 0;
  static const int _feedPer = 50;
  bool _publishing = false;
  bool _bellDot = false;

  /// Generation guards: a slow earlier load never overwrites a
  /// newer one (account switch, refresh, reconnect).
  int _feedGen = 0;
  int _roomsGen = 0;
  int _repliesGen = 0;
  bool _joinBusy = false;
  bool _leavingRoom = false;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _wasOffline = false;

  /// Authors this user blocked: their posts/replies stay hidden.
  Set<String> _blocked = const {};

  /// Destructive confirmation (delete post / block author).
  ({String title, String body, String label, Future<void> Function() run})?
  _confirm;

  /// Report sheet target.
  Post? _reportPost;
  String? _toast;
  Timer? _toastTimer;

  /// Replies sheet state.
  Post? _sheetPost;
  List<Reply>? _replies;
  bool _repliesFailed = false;
  bool _repliesMoreBusy = false;
  bool _repliesMoreFailed = false;
  bool _repliesEnded = false;
  int _repliesFetched = 0;
  static const int _repliesPer = 30;
  bool _replying = false;

  /// Rooms (0007): null = loading, [_roomsNotReady] = migration not
  /// pasted yet (honest waiting state), [_roomsFailed] = real error.
  List<Room>? _roomList;
  bool _roomsNotReady = false;
  bool _roomsFailed = false;
  bool _creatingRoom = false;
  Room? _openRoom;
  List<RoomMessage>? _roomMessages;
  bool _sendingRoomMessage = false;
  Timer? _roomPoll;
  bool _roomPollBusy = false;
  final TextEditingController _roomTitle = TextEditingController();
  final TextEditingController _roomWork = TextEditingController();
  final TextEditingController _roomEpisode = TextEditingController(text: '1');
  final TextEditingController _roomCode = TextEditingController();
  final TextEditingController _roomDraft = TextEditingController();
  bool _createRoomOpen = false;

  /// Creator's choice; private (code-only) by default.
  bool _roomPublic = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    userTick.addListener(_onUserTick);
    notificationsTick.addListener(_loadBell);
    tabRetapTick.addListener(_onTabRetap);
    _scroll.addListener(_onScroll);
    _connectivitySub = Connectivity().onConnectivityChanged.listen((r) {
      final offline = r.every((e) => e == ConnectivityResult.none);
      if (_wasOffline && !offline && mounted) {
        // Reconnected: refresh everything instead of stale lists.
        _load();
        _loadBell();
        _loadRooms();
      }
      _wasOffline = offline;
    });
    _load();
    _loadBell();
    _loadRooms();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Room polling pauses in the background; returning refreshes
    // immediately instead of waiting for the next tick.
    if (state == AppLifecycleState.resumed) {
      if (_openRoom != null) {
        _startRoomPoll();
        unawaited(_loadRoomMessages());
        unawaited(_refreshOpenRoom());
      }
      _loadBell();
    } else {
      _roomPoll?.cancel();
      _roomPoll = null;
    }
  }

  @override
  void didUpdateWidget(ReferenceCommunityScreen old) {
    super.didUpdateWidget(old);
    if (widget.focusEpoch != old.focusEpoch && widget.focusPostId != null) {
      unawaited(_focusPost(widget.focusPostId!));
    }
  }

  /// Open the exact post a notification named: from the loaded
  /// feed when present, else fetched by id and prepended.
  Future<void> _focusPost(String postId) async {
    for (final p in _posts ?? const <Post>[]) {
      if (p.id == postId) {
        _openReplies(p);
        return;
      }
    }
    try {
      final post = await _source.postById(postId);
      if (!mounted || post == null) {
        if (mounted) _showToast('المنشور هذا ما عادش موجود');
        return;
      }
      setState(() => _posts = [post, ...?_posts]);
      _openReplies(post);
    } catch (_) {
      if (mounted) _showToast('ما قدرناش نفتحوا المنشور، حاول مرة ثانية');
    }
  }

  void _onTabRetap() {
    if (tabRetapTick.value.tab != 2 || !_scroll.hasClients) return;
    _scroll.animateTo(
      0,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySub?.cancel();
    tabRetapTick.removeListener(_onTabRetap);
    notificationsTick.removeListener(_loadBell);
    userTick.removeListener(_onUserTick);
    _scroll.dispose();
    _draft.dispose();
    _replyDraft.dispose();
    _roomPoll?.cancel();
    _roomTitle.dispose();
    _roomWork.dispose();
    _roomEpisode.dispose();
    _roomCode.dispose();
    _roomDraft.dispose();
    _toastTimer?.cancel();
    super.dispose();
  }

  void _onUserTick() {
    _load();
    _loadBell();
    _loadRooms();
  }

  Future<bool> _load() async {
    final gen = ++_feedGen;
    if (!_source.configured || !_source.signedIn) {
      if (mounted) setState(() => _posts = const []);
      return true;
    }
    setState(() => _failed = false);
    try {
      final results = await Future.wait([
        _source.feed(limit: _feedPer),
        _source.blockedUserIds().catchError((_) => const <String>{}),
      ]);
      if (!mounted || gen != _feedGen) return false;
      final posts = results[0] as List<Post>;
      setState(() {
        _blocked = results[1] as Set<String>;
        _posts = [
          for (final p in posts)
            if (!_blocked.contains(p.userId)) p,
        ];
        _feedFetched = posts.length;
        _feedEnded = posts.length < _feedPer;
        _feedMoreFailed = false;
      });
      return true;
    } catch (_) {
      if (mounted && gen == _feedGen) setState(() => _failed = true);
      return false;
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels >= pos.maxScrollExtent - 800) _loadMoreFeed();
  }

  Future<void> _loadMoreFeed() async {
    final posts = _posts;
    if (posts == null ||
        posts.isEmpty ||
        _feedMoreBusy ||
        _feedEnded ||
        _feedMoreFailed) {
      return;
    }
    final gen = _feedGen;
    setState(() => _feedMoreBusy = true);
    try {
      final more = await _source.feed(offset: _feedFetched, limit: _feedPer);
      if (!mounted || gen != _feedGen) return;
      setState(() {
        _feedFetched += more.length;
        if (more.length < _feedPer) _feedEnded = true;
        final have = {for (final p in _posts!) p.id};
        _posts = [
          ..._posts!,
          for (final p in more)
            if (!_blocked.contains(p.userId) && have.add(p.id)) p,
        ];
      });
    } catch (_) {
      if (mounted && gen == _feedGen) {
        setState(() => _feedMoreFailed = true);
      }
    } finally {
      if (mounted && gen == _feedGen) {
        setState(() => _feedMoreBusy = false);
      }
    }
  }

  Future<void> _loadBell() async {
    if (!_source.signedIn) {
      if (mounted && _bellDot) setState(() => _bellDot = false);
      return;
    }
    try {
      final prefs = await NotificationPreferences.load();
      if (!prefs.allows('community')) {
        if (mounted) setState(() => _bellDot = false);
        return;
      }
      final notes = await _source.notifications();
      if (mounted) {
        setState(
          () => _bellDot = notes.any((n) => !n.read && n.postId != null),
        );
      }
    } catch (_) {}
  }

  void _showToast(String message) {
    _toastTimer?.cancel();
    setState(() => _toast = message);
    _toastTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  Future<void> _publish() async {
    final text = _draft.text.trim();
    if (text.isEmpty || _publishing) return;
    if (!_source.signedIn) {
      _showToast('سجّل دخولك عشان تنشر');
      return;
    }
    setState(() => _publishing = true);
    try {
      await _source.createPost(text);
      _draft.clear();
      await _load();
      _showToast('نُشر منشورك');
      unawaited(RewardsRepository.instance.earn(
          'comment', 'post:${DateTime.now().microsecondsSinceEpoch}'));
    } catch (e) {
      _showToast(moderationErrorAr(e) ?? 'ما تمّش النشر، حاول مرة ثانية');
    } finally {
      if (mounted) setState(() => _publishing = false);
    }
  }

  Future<void> _toggleLike(Post post) async {
    final on = !post.liked;
    setState(() {
      _posts = [
        for (final p in _posts ?? const <Post>[])
          p.id == post.id
              ? p.copyWith(liked: on, likes: p.likes + (on ? 1 : -1))
              : p,
      ];
    });
    try {
      await _source.setLike(post.id, on);
    } catch (_) {
      // Revert the optimistic flip; the server did not take it.
      if (mounted) {
        setState(() {
          _posts = [
            for (final p in _posts ?? const <Post>[])
              p.id == post.id
                  ? p.copyWith(liked: !on, likes: p.likes + (on ? -1 : 1))
                  : p,
          ];
        });
        _showToast('ما تمّش الإعجاب، حاول مرة ثانية');
      }
    }
  }

  Future<void> _deletePost(Post post) async {
    try {
      await _source.deletePost(post.id);
      if (mounted) {
        setState(
          () => _posts = [
            for (final p in _posts ?? const <Post>[])
              if (p.id != post.id) p,
          ],
        );
        _showToast('حُذف المنشور');
      }
    } catch (_) {
      _showToast('ما تمّش الحذف، حاول مرة ثانية');
    }
  }

  void _openReplies(Post post) {
    _repliesGen++;
    setState(() {
      _sheetPost = post;
      _replies = null;
      _repliesFailed = false;
      _repliesMoreFailed = false;
      _repliesEnded = false;
      _repliesFetched = 0;
    });
    _loadReplies();
  }

  Future<void> _loadReplies() async {
    final post = _sheetPost;
    if (post == null) return;
    final gen = _repliesGen;
    try {
      final replies = await _source.replies(post.id, limit: _repliesPer);
      if (!mounted || _sheetPost?.id != post.id || gen != _repliesGen) {
        return;
      }
      setState(() {
        _replies = [
          for (final r in replies)
            if (!_blocked.contains(r.userId)) r,
        ];
        _repliesFetched = replies.length;
        _repliesEnded = replies.length < _repliesPer;
        _repliesFailed = false;
      });
    } catch (_) {
      if (mounted && gen == _repliesGen) {
        setState(() => _repliesFailed = true);
      }
    }
  }

  /// Endless replies: next page on sheet scroll, deduped by id,
  /// honest end, retry footer on failure.
  Future<void> _loadMoreReplies() async {
    final post = _sheetPost;
    if (post == null ||
        _replies == null ||
        _repliesMoreBusy ||
        _repliesEnded ||
        _repliesMoreFailed) {
      return;
    }
    final gen = _repliesGen;
    setState(() => _repliesMoreBusy = true);
    try {
      final more = await _source.replies(
        post.id,
        offset: _repliesFetched,
        limit: _repliesPer,
      );
      if (!mounted || _sheetPost?.id != post.id || gen != _repliesGen) {
        return;
      }
      setState(() {
        _repliesFetched += more.length;
        if (more.length < _repliesPer) _repliesEnded = true;
        final have = {for (final r in _replies!) r.id};
        _replies = [
          ..._replies!,
          for (final r in more)
            if (!_blocked.contains(r.userId) && have.add(r.id)) r,
        ];
      });
    } catch (_) {
      if (mounted && gen == _repliesGen) {
        setState(() => _repliesMoreFailed = true);
      }
    } finally {
      if (mounted && gen == _repliesGen) {
        setState(() => _repliesMoreBusy = false);
      }
    }
  }

  Future<void> _addReply() async {
    final post = _sheetPost;
    final text = _replyDraft.text.trim();
    if (post == null || text.isEmpty || _replying) return;
    setState(() => _replying = true);
    try {
      await _source.addReply(post.id, text);
      _replyDraft.clear();
      await _loadReplies();
      unawaited(_load());
      unawaited(RewardsRepository.instance.earn(
          'comment', 'reply:${DateTime.now().microsecondsSinceEpoch}'));
    } catch (e) {
      _showToast(moderationErrorAr(e) ?? 'ما تمّش الرد، حاول مرة ثانية');
    } finally {
      if (mounted) setState(() => _replying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _source.signedIn;
    final configured = _source.configured;
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Material(
        color: const Color(0x00000000),
        child: Stack(
          children: [
            Positioned.fill(
              child: SakuraRefresh(
                onRefresh: () async {
                  final results = await Future.wait([_load(), _loadRooms()]);
                  unawaited(_loadBell());
                  return results.every((ok) => ok);
                },
                // Slivers: rooms and posts are lazy builders now —
                // as eager Column children every accumulated post
                // rebuilt on each append, like and toast. Same
                // padding (18/10/18/122), controller and refresh.
                child: CustomScrollView(
                  controller: _scroll,
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.only(
                        top: 10,
                        left: 18,
                        right: 18,
                      ),
                      sliver: SliverList.list(
                        children: [
                          _head(),
                          if (!configured)
                            const StatePanel(
                              icon: 'triangle-alert',
                              title: 'المجتمع مش مضبوط في هذا الإصدار',
                              body: 'إعدادات الخادم ناقصة في هذا البناء، فالمجتمع غير متاح توا.',
                            )
                          else if (!signedIn)
                            StatePanel(
                              icon: 'users',
                              title: 'سجّل دخولك عشان تدخل المجتمع',
                              body: 'المنشورات والردود والإعجاب مربوطة بحسابك في Anivio.',
                              actionLabel: widget.onOpenLogin == null
                                  ? null
                                  : 'تسجيل الدخول',
                              onAction: widget.onOpenLogin,
                            )
                          else ...[
                            // لوحة المتصدرين في أعلى المجتمع
                            // (approved preview placement).
                            const LeaderboardCard(),
                            _composer(),
                            _sectionTitle('غرف الأعمال'),
                          ],
                        ],
                      ),
                    ),
                    if (configured && signedIn) ...[
                      ..._roomsSlivers(),
                      _pad(
                        SliverToBoxAdapter(
                          child: _sectionTitle('آخر النقاشات'),
                        ),
                      ),
                      ..._feedSlivers(),
                    ],
                    const SliverToBoxAdapter(child: SizedBox(height: 122)),
                  ],
                ),
              ),
            ),
            if (_sheetPost != null) _repliesSheet(),
            if (_createRoomOpen) _createRoomSheet(),
            if (_openRoom != null) _roomSheet(),
            if (_reportPost != null) _reportSheet(),
            if (_confirm != null) _confirmSheet(),
            PositionedDirectional(
              start: 18,
              end: 18,
              bottom: 110,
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

  /// Horizontal page padding around a section sliver.
  Widget _pad(Widget sliver) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    sliver: sliver,
  );

  // ---- Rooms (0007): list / create / join / chat ----

  Future<bool> _loadRooms() async {
    final gen = ++_roomsGen;
    if (!_rooms.configured || !_rooms.signedIn) {
      // Real empty state, not a skeleton that never resolves.
      if (mounted) setState(() => _roomList = const []);
      return true;
    }
    try {
      final rooms = await _rooms.rooms();
      if (mounted && gen == _roomsGen) {
        setState(() {
          _roomList = rooms;
          _roomsNotReady = false;
          _roomsFailed = false;
        });
      }
      return true;
    } on RoomsNotReadyException {
      if (mounted && gen == _roomsGen) {
        setState(() => _roomsNotReady = true);
      }
      return false;
    } catch (_) {
      if (mounted && gen == _roomsGen) {
        setState(() => _roomsFailed = true);
      }
      return false;
    }
  }

  Future<void> _createRoom() async {
    final title = _roomTitle.text.trim();
    final work = _roomWork.text.trim();
    final episode = int.tryParse(_roomEpisode.text.trim()) ?? 0;
    if (_creatingRoom) return;
    if (title.isEmpty || work.isEmpty || episode < 1) {
      _showToast('عبّي اسم الغرفة والعمل ورقم الحلقة');
      return;
    }
    setState(() => _creatingRoom = true);
    try {
      final room = await _rooms.createRoom(
        title: title,
        mediaTitle: work,
        episode: episode,
        isPublic: _roomPublic,
      );
      if (!mounted) return;
      setState(() => _createRoomOpen = false);
      _roomTitle.clear();
      _roomWork.clear();
      _roomEpisode.text = '1';
      await _loadRooms();
      _openRoomSheet(room);
      _showToast('انفتحت الغرفة — رمزها ${room.code}');
    } on RoomsNotReadyException {
      if (mounted) setState(() => _roomsNotReady = true);
      _showToast('الغرف تستنى تفعيل الخادم');
    } catch (_) {
      _showToast('ما تمّش فتح الغرفة، حاول مرة ثانية');
    } finally {
      if (mounted) setState(() => _creatingRoom = false);
    }
  }

  Future<void> _joinByCode() async {
    if (_joinBusy) return;
    final code = _roomCode.text.trim();
    if (code.isEmpty) {
      _showToast('اكتب رمز الغرفة');
      return;
    }
    setState(() => _joinBusy = true);
    try {
      final room = await _rooms.joinByCode(code);
      _roomCode.clear();
      await _loadRooms();
      // Joining by code goes straight into the host's episode,
      // synced to the host position — not a comments sheet.
      if (!_openRoomInPlayer(room)) _openRoomSheet(room);
    } on RoomsNotReadyException {
      if (mounted) setState(() => _roomsNotReady = true);
      _showToast('الغرف تستنى تفعيل الخادم');
    } catch (e) {
      _showToast(
        '$e'.contains('ما لقينا')
            ? 'ما لقينا غرفة بهذا الرمز — تأكد منه'
            : 'ما تمّش الانضمام، حاول مرة ثانية',
      );
    } finally {
      if (mounted) setState(() => _joinBusy = false);
    }
  }

  /// Open the room's episode in the player with the room joined;
  /// the player syncs playback to the host. False when navigation
  /// is unavailable (tests), so the caller falls back to the sheet.
  bool _openRoomInPlayer(Room room) {
    final open = widget.onOpenPlayer;
    if (open == null || room.mediaTitle.trim().isEmpty) return false;
    _closeRoomSheet();
    open(
      PlayerArgs(
        mediaId: room.mediaId,
        title: room.mediaTitle,
        episode: room.episode,
        roomCode: room.code,
      ),
    );
    return true;
  }

  Future<void> _openRoomSheet(Room room) async {
    if (_joinBusy) return;
    if (!room.joined) {
      setState(() => _joinBusy = true);
      try {
        await _rooms.join(room);
        room = room.copyWith(joined: true);
        unawaited(_loadRooms());
      } catch (_) {
        _showToast('ما تمّش الانضمام، حاول مرة ثانية');
        return;
      } finally {
        if (mounted) setState(() => _joinBusy = false);
      }
    }
    if (!mounted) return;
    setState(() {
      _openRoom = room;
      _roomMessages = null;
    });
    await _loadRoomMessages();
    _startRoomPoll();
  }

  void _startRoomPoll() {
    _roomPoll?.cancel();
    if (_openRoom == null) return;
    _roomPoll = Timer.periodic(const Duration(seconds: 4), (_) {
      // Skip a tick while the previous one is still on the wire, so a
      // slow network never stacks duplicate room/message requests.
      if (_roomPollBusy) return;
      _roomPollBusy = true;
      Future.wait([_loadRoomMessages(), _refreshOpenRoom()])
          .whenComplete(() => _roomPollBusy = false);
    });
  }

  Future<void> _refreshOpenRoom() async {
    final room = _openRoom;
    if (room == null) return;
    try {
      final fresh = await _rooms.room(room.id);
      if (mounted && fresh != null && _openRoom?.id == room.id) {
        setState(() => _openRoom = fresh.copyWith(joined: true));
      }
    } catch (_) {}
  }

  Future<void> _loadRoomMessages() async {
    final room = _openRoom;
    if (room == null) return;
    try {
      final messages = await _rooms.messages(room.id, episode: room.episode);
      // Unchanged list: skip the rebuild (this fired every 4s even
      // when nobody had said anything).
      final prev = _roomMessages;
      final unchanged =
          prev != null &&
          messages.length == prev.length &&
          (messages.isEmpty || messages.last.id == prev.last.id);
      if (mounted && _openRoom?.id == room.id && !unchanged) {
        setState(() => _roomMessages = messages);
      }
    } catch (_) {
      if (mounted && _roomMessages == null) {
        setState(() => _roomMessages = const []);
      }
    }
  }

  Future<void> _sendRoomMessage() async {
    final room = _openRoom;
    final text = _roomDraft.text.trim();
    if (room == null || text.isEmpty || _sendingRoomMessage) return;
    setState(() => _sendingRoomMessage = true);
    try {
      await _rooms.sendMessage(room.id, text, episode: room.episode);
      _roomDraft.clear();
      await _loadRoomMessages();
    } catch (_) {
      _showToast('ما تمّش الإرسال، حاول مرة ثانية');
    } finally {
      if (mounted) setState(() => _sendingRoomMessage = false);
    }
  }

  Future<void> _leaveRoom() async {
    final room = _openRoom;
    if (room == null || _leavingRoom) return;
    setState(() => _leavingRoom = true);
    try {
      await _rooms.leave(room);
    } catch (_) {
      // Honest: still joined on the server. Keep the sheet open
      // so the user can retry instead of believing they left.
      if (mounted) {
        setState(() => _leavingRoom = false);
        _showToast('ما تمّتش المغادرة، ما زلت في الغرفة — حاول مرة ثانية');
      }
      return;
    }
    _roomPoll?.cancel();
    if (mounted) {
      setState(() {
        _openRoom = null;
        _leavingRoom = false;
      });
    }
    await _loadRooms();
  }

  void _closeRoomSheet() {
    _roomPoll?.cancel();
    setState(() => _openRoom = null);
  }

  String _clock(int seconds) {
    final m = seconds ~/ 60, s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  List<Widget> _roomsSlivers() {
    if (_roomsNotReady) {
      return [
        _pad(
          const SliverToBoxAdapter(
            child: StatePanel(
              icon: 'users',
              title: 'غرف الأعمال تستنى تفعيل الخادم',
              body:
                  'الغرف والمشاهدة الجماعية جاهزة في التطبيق، وتستنى تفعيل '
                  'الخادم عشان تنفتح. النقاشات تحت شغالة.',
            ),
          ),
        ),
      ];
    }
    if (_roomsFailed) {
      return [
        _pad(
          SliverToBoxAdapter(
            child: StatePanel.error(
              onRetry: () {
                setState(() => _roomsFailed = false);
                _loadRooms();
              },
            ),
          ),
        ),
      ];
    }
    final rooms = _roomList;
    return [
      _pad(
        SliverList.list(
          children: [
            // Watch-party entry — create or join by code, directly
            // on the background (no-cards preview).
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 9,
                        height: 9,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: AnivioColour.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'المشاهدة الجماعية',
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: AnivioColour.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: GlassPillButton(
                          onTap: () => setState(() => _createRoomOpen = true),
                          title: 'افتح غرفة',
                          prominent: true,
                          height: 50,
                          fontSize: 15,
                          fallback: AnivioPressable(
                            onTap: () => setState(() => _createRoomOpen = true),
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 50),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 13,
                              ),
                              decoration: BoxDecoration(
                                color: AnivioColour.accent,
                                borderRadius: BorderRadius.circular(
                                  AnivioShape.r_btn,
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  'افتح غرفة',
                                  style: TextStyle(
                                    fontFamily: AnivioType.arabicFace,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                    color: anivioTone(0xFFFFFFFF),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 50),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: _pill,
                            borderRadius: BorderRadius.circular(
                              AnivioShape.r_btn,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: TextField(
                            controller: _roomCode,
                            textCapitalization: TextCapitalization.characters,
                            textInputAction: TextInputAction.go,
                            onSubmitted: (_) => _joinByCode(),
                            cursorColor: AnivioColour.accent,
                            style: TextStyle(
                              fontFamily: AnivioType.latinFace,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: AnivioColour.ink,
                            ),
                            decoration: InputDecoration.collapsed(
                              hintText: 'رمز الغرفة',
                              hintStyle: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 14.5,
                                fontWeight: FontWeight.w500,
                                color: AnivioColour.faint,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      AnivioPressable(
                        onTap: _joinByCode,
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 50),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 13,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(
                              AnivioShape.r_btn,
                            ),
                            border: Border.all(color: _hairline, width: 1.5),
                          ),
                          child: Text(
                            'انضم',
                            style: TextStyle(
                              fontFamily: AnivioType.arabicFace,
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              color: AnivioColour.ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 13),
          ],
        ),
      ),
      if (rooms == null)
        _pad(
          const SliverToBoxAdapter(
            child: SakuraLoading(size: 56, minHeight: 150),
          ),
        )
      else if (rooms.isEmpty)
        _pad(
          const SliverToBoxAdapter(
            child: StatePanel(
              icon: 'users',
              title: 'لا غرف مفتوحة توا',
              body: 'كن أول من يفتح غرفة ويشارك رمزها مع أصدقائه.',
            ),
          ),
        )
      else
        _pad(
          SliverList.builder(
            itemCount: rooms.length,
            itemBuilder: (_, i) => _roomCard(rooms[i]),
          ),
        ),
    ];
  }

  Widget _roomCard(Room room) {
    final host = room.hostId == _rooms.me && room.hostId.isNotEmpty;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  room.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.ink,
                  ),
                ),
              ),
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
                      _roomList = [
                        for (final r in _roomList ?? const <Room>[])
                          if (r.id != room.id) r,
                      ];
                      if (_openRoom?.id == room.id) _openRoom = null;
                    });
                  },
                  onMessage: _showToast,
                ),
              ),
              if (room.playing)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: AnivioColour.accent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'مباشر',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${room.mediaTitle} · الحلقة ${room.episode} · '
            '${room.memberCount} في الغرفة'
            // The code is the key to a private room: only the host
            // and joined members ever see it on a card.
            '${host || room.joined ? ' · الرمز ${room.code}' : ''}'
            '${host ? ' · أنت المضيف' : ''} · ${room.isPublic ? 'عامة' : 'خاصة'}',
            maxLines: 2,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 13.5,
              height: 1.7,
              color: AnivioColour.muted,
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: AnivioPressable(
              onTap: () => _openRoomSheet(room),
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 46),
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 11,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                  border: Border.all(color: _hairline, width: 1.5),
                ),
                child: Text(
                  room.joined ? 'افتح الغرفة' : 'انضم للغرفة',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.ink,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _report(Post post, String reason) async {
    setState(() => _reportPost = null);
    try {
      await _source.reportPost(post.id, reason: reason);
      _showToast('وصل بلاغك، شكراً');
    } catch (_) {
      _showToast('ما تمّش الإبلاغ، حاول مرة ثانية');
    }
  }

  Future<void> _block(Post post) async {
    try {
      await _source.blockUser(post.userId);
      if (!mounted) return;
      setState(() {
        _blocked = {..._blocked, post.userId};
        _posts = [
          for (final p in _posts ?? const <Post>[])
            if (p.userId != post.userId) p,
        ];
        if (_sheetPost?.userId == post.userId) _sheetPost = null;
      });
      _showToast('حُظر ${post.author}، ما عادش تظهر منشوراته');
    } catch (_) {
      _showToast('ما تمّش الحظر، حاول مرة ثانية');
    }
  }

  Widget _sheetRow(String label, VoidCallback onTap, {bool danger = false}) {
    return AnivioPressable(
      semanticLabel: label,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: rdPanel2,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: rdSurfaceBorder),
        ),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            label,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: AnivioType.s15,
              fontWeight: FontWeight.w900,
              color: danger ? AnivioColour.accent2 : AnivioColour.ink,
            ),
          ),
        ),
      ),
    );
  }

  Widget _reportSheet() {
    final post = _reportPost!;
    return _sheetShell(
      onDismiss: () => setState(() => _reportPost = null),
      children: [
        Text(
          'منشور ${post.author}',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s18,
            fontWeight: FontWeight.w900,
            color: AnivioColour.ink,
          ),
        ),
        const SizedBox(height: 16),
        _sheetRow('إبلاغ: محتوى مسيء', () => _report(post, 'محتوى مسيء')),
        const SizedBox(height: 9),
        _sheetRow('إبلاغ: حرق أحداث', () => _report(post, 'حرق أحداث')),
        const SizedBox(height: 9),
        _sheetRow('إبلاغ: إزعاج أو سبام', () => _report(post, 'سبام')),
        const SizedBox(height: 9),
        _sheetRow(
          'حظر ${post.author}',
          () => setState(() {
            _reportPost = null;
            _confirm = (
              title: 'حظر ${post.author}؟',
              body: 'ما عادش تظهر منشوراته وردوده عندك.',
              label: 'حظر',
              run: () => _block(post),
            );
          }),
          danger: true,
        ),
        const SizedBox(height: 9),
        _sheetRow('إلغاء', () => setState(() => _reportPost = null)),
      ],
    );
  }

  Widget _confirmSheet() {
    final confirm = _confirm!;
    return _sheetShell(
      onDismiss: () => setState(() => _confirm = null),
      children: [
        Text(
          confirm.title,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s18,
            fontWeight: FontWeight.w900,
            color: AnivioColour.ink,
          ),
        ),
        const SizedBox(height: 10),
        Text(
          confirm.body,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s14_5,
            height: 1.8,
            color: AnivioColour.muted,
          ),
        ),
        const SizedBox(height: 20),
        _sheetRow(confirm.label, () async {
          setState(() => _confirm = null);
          await confirm.run();
        }, danger: true),
        const SizedBox(height: 9),
        _sheetRow('إلغاء', () => setState(() => _confirm = null)),
      ],
    );
  }

  Widget _sheetShell({
    required VoidCallback onDismiss,
    required List<Widget> children,
  }) {
    return _sheetShellSlivers(
      onDismiss: onDismiss,
      slivers: [SliverList.list(children: children)],
    );
  }

  /// The same sheet, with lazy slivers for its long lists (room
  /// messages). shrinkWrap keeps the sheet sized to its content
  /// up to the same 640 cap, exactly as the eager Column did.
  Widget _sheetShellSlivers({
    required VoidCallback onDismiss,
    required List<Widget> slivers,
  }) {
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: onDismiss,
        scrimColor: anivioTone(0x9E000000),
        child: Container(
          constraints: const BoxConstraints(maxHeight: 640),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            26 + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: anivioSheetFill(anivioTone(0xF018181E)),
            border: Border(top: BorderSide(color: anivioTone(0x1AFFFFFF))),
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AnivioRadius.sheet),
            ),
          ),
          child: CustomScrollView(
            shrinkWrap: true,
            slivers: [
              SliverList.list(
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
                ],
              ),
              ...slivers,
            ],
          ),
        ),
      ),
    );
  }

  Widget _roomField(
    TextEditingController controller,
    String hint, {
    bool number = false,
    TextInputAction? action,
    VoidCallback? onSubmitted,
    int? maxLength,
  }) {
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        color: rdPanel2,
        borderRadius: BorderRadius.circular(AnivioRadius.button),
        border: Border.all(color: rdSurfaceBorder),
      ),
      alignment: Alignment.center,
      child: AnivioAutoDirection(
        controller: controller,
        child: TextField(
          controller: controller,
          maxLength: maxLength,
          buildCounter: (
            _, {
            required currentLength,
            required isFocused,
            maxLength,
          }) => null,
          keyboardType: number ? TextInputType.number : TextInputType.text,
          textInputAction: action,
          onSubmitted: onSubmitted == null ? null : (_) => onSubmitted(),
          cursorColor: AnivioColour.accent,
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
            color: AnivioColour.ink,
          ),
          decoration: InputDecoration.collapsed(
            hintText: hint,
            hintStyle: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              color: AnivioColour.faint,
            ),
          ),
        ),
      ),
    );
  }

  Widget _createRoomSheet() {
    return _sheetShell(
      onDismiss: () => setState(() => _createRoomOpen = false),
      children: [
        Text(
          'افتح غرفة مشاهدة',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s18,
            fontWeight: FontWeight.w900,
            color: AnivioColour.ink,
          ),
        ),
        const SizedBox(height: 14),
        // Next/next/done: the whole form is reachable from the
        // keyboard without dismissing it to hunt for the button
        // (the sheet rides above the keyboard — AnivioSheetLayer).
        _roomField(_roomTitle, 'اسم الغرفة', action: TextInputAction.next),
        const SizedBox(height: 10),
        _roomField(
          _roomWork,
          'اسم العمل (بالإنجليزية زي ما يظهر)',
          action: TextInputAction.next,
        ),
        const SizedBox(height: 10),
        _roomField(
          _roomEpisode,
          'رقم الحلقة',
          number: true,
          action: TextInputAction.done,
          onSubmitted: () {
            if (!_creatingRoom) _createRoom();
          },
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            for (final (label, value) in [
              ('خاصة بالرمز', false),
              ('عامة', true),
            ])
              Expanded(
                child: Padding(
                  padding: EdgeInsetsDirectional.only(end: value ? 0 : 10),
                  child: AnivioPressable(
                    onTap: () => setState(() => _roomPublic = value),
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 46),
                      decoration: BoxDecoration(
                        color: _roomPublic == value
                            ? AnivioColour.accent
                            : _pill,
                        borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                        border: Border.all(color: _pillBorder),
                      ),
                      child: Center(
                        child: Text(
                          label,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: _roomPublic == value
                                ? anivioTone(0xFFFFFFFF)
                                : AnivioColour.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          _roomPublic ? 'الغرفة العامة تظهر لكل المستخدمين في المجتمع.' : 'الغرفة الخاصة ما تظهرش في القائمة — يدخلها بس اللي عنده الرمز.',
          style: TextStyle(
            fontFamily: AnivioType.arabicFace,
            fontSize: AnivioType.s13_5,
            height: 1.7,
            color: AnivioColour.muted,
          ),
        ),
        const SizedBox(height: 16),
        AnivioPressable(
          onTap: _creatingRoom ? null : _createRoom,
          behavior: HitTestBehavior.opaque,
          child: Container(
            constraints: const BoxConstraints(minHeight: 52),
            decoration: BoxDecoration(
              color: AnivioColour.accent,
              borderRadius: BorderRadius.circular(AnivioShape.r_btn),
            ),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_creatingRoom) ...[
                    const SakuraLoading.inline(size: 24),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    _creatingRoom ? 'جارٍ فتح الغرفة…' : 'افتح الغرفة',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _roomSheet() {
    final room = _openRoom!;
    final messages = _roomMessages;
    final host = room.hostId == _rooms.me && room.hostId.isNotEmpty;
    return _sheetShellSlivers(
      onDismiss: _closeRoomSheet,
      slivers: [
        SliverList.list(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    room.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: AnivioType.s18,
                      fontWeight: FontWeight.w900,
                      color: AnivioColour.ink,
                    ),
                  ),
                ),
                AnivioPressable(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: room.code));
                    _showToast('اننسخ رمز الغرفة');
                  },
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: _pill,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: _pillBorder),
                    ),
                    child: Text(
                      room.code,
                      style: TextStyle(
                        fontFamily: AnivioType.latinFace,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w900,
                        color: AnivioColour.ink,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${room.mediaTitle} · الحلقة ${room.episode} · '
              '${room.memberCount} في الغرفة${host ? ' · أنت المضيف' : ''}\n'
              '${room.playing ? 'المضيف يشغّل توا عند ${_clock(room.livePositionSeconds)}' : 'التشغيل واقف عند ${_clock(room.positionSeconds)}'}'
              ' — افتح الحلقة وتتزامن مع المضيف على طول.',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s13_5,
                height: 1.75,
                color: AnivioColour.muted,
              ),
            ),
            const SizedBox(height: 14),
            AnivioPressable(
              onTap: () => _openRoomInPlayer(room),
              behavior: HitTestBehavior.opaque,
              child: Container(
                constraints: const BoxConstraints(minHeight: 50),
                decoration: BoxDecoration(
                  color: AnivioColour.accent,
                  borderRadius: BorderRadius.circular(AnivioShape.r_btn),
                ),
                child: Center(
                  child: Text(
                    host
                        ? 'افتح الحلقة وابدأ المشاهدة'
                        : 'ادخل الحلقة مع المضيف',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: anivioTone(0xFFFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'محادثة الغرفة · الحلقة ${room.episode}',
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: AnivioType.s13_5,
                fontWeight: FontWeight.w900,
                color: AnivioColour.accent2,
              ),
            ),
            const SizedBox(height: 10),
          ],
        ),
        if (messages == null)
          const SliverToBoxAdapter(
            child: SakuraLoading(size: 52, minHeight: 140),
          )
        else if (messages.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'لا رسائل بعد — ابدأ الكلام عن الحلقة.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: AnivioType.s13_5,
                  color: AnivioColour.muted,
                ),
              ),
            ),
          )
        else
          SliverList.builder(
            itemCount: messages.length,
            itemBuilder: (_, i) {
              final m = messages[i];
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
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
                                  _roomMessages = [
                                    for (final x
                                        in _roomMessages ??
                                            const <RoomMessage>[])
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
                    Text(
                      m.body,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        height: 1.7,
                        color: _postBody,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        SliverList.list(
          children: [
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: _roomField(
                    _roomDraft,
                    'علّق على الحلقة…',
                    action: TextInputAction.send,
                    onSubmitted: _sendRoomMessage,
                    maxLength: 1000,
                  ),
                ),
                const SizedBox(width: 10),
                AnivioPressable(
                  onTap: _sendingRoomMessage ? null : _sendRoomMessage,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: AnivioColour.accent,
                      borderRadius: BorderRadius.circular(AnivioRadius.button),
                    ),
                    child: Center(
                      child: AnivioIcon(
                        'send',
                        size: 20,
                        color: anivioTone(0xFFFFFFFF),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: AnivioPressable(
                onTap: _leaveRoom,
                behavior: HitTestBehavior.opaque,
                child: Text(
                  'غادر الغرفة',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 14,
                    fontWeight: FontWeight.w900,
                    color: AnivioColour.accent2,
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  List<Widget> _feedSlivers() {
    if (_failed) {
      return [
        _pad(SliverToBoxAdapter(child: StatePanel.error(onRetry: _load))),
      ];
    }
    final posts = _posts;
    if (posts == null) {
      return [
        _pad(
          const SliverToBoxAdapter(
            child: SakuraLoading(
              size: 72,
              minHeight: 313,
              label: 'جارٍ التحميل…',
            ),
          ),
        ),
      ];
    }
    if (posts.isEmpty) {
      return [
        _pad(
          const SliverToBoxAdapter(
            child: StatePanel(
              icon: 'message-circle',
              title: 'لا نقاشات بعد',
              body: 'كن أول من يفتح نقاشًا عن آخر حلقة شفتها.',
            ),
          ),
        ),
      ];
    }
    return [
      _pad(
        SliverList.builder(
          itemCount: posts.length,
          itemBuilder: (_, i) => _post(posts[i]),
        ),
      ),
      if (_feedMoreFailed)
        _pad(
          SliverToBoxAdapter(
            child: StatePanel.error(
              onRetry: () {
                setState(() => _feedMoreFailed = false);
                _loadMoreFeed();
              },
            ),
          ),
        )
      else if (_feedMoreBusy)
        _pad(
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 8, bottom: 16),
              child: Center(
                child: SakuraLoading.inline(
                  size: 24,
                  label: 'جارٍ تحميل المزيد…',
                ),
              ),
            ),
          ),
        )
      else if (_feedEnded && posts.isNotEmpty)
        _pad(
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: 8, bottom: 16),
              child: Text('وصلت لآخر النقاشات', textAlign: TextAlign.center),
            ),
          ),
        ),
    ];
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

  Widget _repliesSheet() {
    final post = _sheetPost!;
    final replies = _replies;
    return Positioned.fill(
      child: AnivioSheetLayer(
        onDismiss: () => setState(() => _sheetPost = null),
        scrimColor: anivioTone(0x9E000000),
        child: Container(
          constraints: const BoxConstraints(maxHeight: 640),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            26 + MediaQuery.paddingOf(context).bottom,
          ),
          decoration: BoxDecoration(
            color: anivioSheetFill(anivioTone(0xF018181E)),
            border: Border(top: BorderSide(color: anivioTone(0x1AFFFFFF))),
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AnivioRadius.sheet),
            ),
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.pixels >= n.metrics.maxScrollExtent - 400) {
                _loadMoreReplies();
              }
              return false;
            },
            // Lazy replies: shrinkWrap keeps the sheet sized to
            // its content up to the same 640 cap; the scroll
            // notification above still drives load-more.
            child: CustomScrollView(
              shrinkWrap: true,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverList.list(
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
                      'الردود',
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s18,
                        fontWeight: FontWeight.w900,
                        color: AnivioColour.ink,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      post.body,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: AnivioType.s13_5,
                        height: 1.75,
                        color: AnivioColour.muted,
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                ),
                if (_repliesFailed)
                  SliverToBoxAdapter(
                    child: StatePanel.error(
                      onRetry: () {
                        setState(() => _repliesFailed = false);
                        _loadReplies();
                      },
                    ),
                  )
                else if (replies == null)
                  const SliverToBoxAdapter(
                    child: SakuraLoading(size: 52, minHeight: 140),
                  )
                else if (replies.isEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'لا ردود بعد — كن أول من يرد.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: AnivioType.s13_5,
                          color: AnivioColour.muted,
                        ),
                      ),
                    ),
                  )
                else ...[
                  SliverList.builder(
                    itemCount: replies.length,
                    itemBuilder: (_, i) => _replyRow(replies[i]),
                  ),
                  if (_repliesMoreFailed)
                    SliverToBoxAdapter(
                      child: StatePanel.error(
                        onRetry: () {
                          setState(() => _repliesMoreFailed = false);
                          _loadMoreReplies();
                        },
                      ),
                    )
                  else if (_repliesMoreBusy)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Center(
                          child: SakuraLoading.inline(
                            size: 24,
                            label: 'جارٍ تحميل المزيد…',
                          ),
                        ),
                      ),
                    )
                  else if (_repliesEnded && replies.isNotEmpty)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'وصلت لآخر الردود',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
                SliverList.list(
                  children: [
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 50),
                            padding: const EdgeInsets.symmetric(horizontal: 15),
                            decoration: BoxDecoration(
                              color: rdPanel2,
                              borderRadius: BorderRadius.circular(
                                AnivioRadius.button,
                              ),
                              border: Border.all(color: rdSurfaceBorder),
                            ),
                            alignment: Alignment.center,
                            child: AnivioAutoDirection(
                              controller: _replyDraft,
                              child: TextField(
                                controller: _replyDraft,
                                maxLength: 1000,
                                buildCounter: (
                                  _, {
                                  required currentLength,
                                  required isFocused,
                                  maxLength,
                                }) => null,
                                textInputAction: TextInputAction.send,
                                onSubmitted: (_) => _addReply(),
                                cursorColor: AnivioColour.accent,
                                style: TextStyle(
                                  fontFamily: AnivioType.arabicFace,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w500,
                                  color: AnivioColour.ink,
                                ),
                                decoration: InputDecoration.collapsed(
                                  hintText: 'اكتب ردك…',
                                  hintStyle: TextStyle(
                                    fontFamily: AnivioType.arabicFace,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w500,
                                    color: AnivioColour.faint,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        AnivioPressable(
                          onTap: _replying ? null : _addReply,
                          behavior: HitTestBehavior.opaque,
                          child: Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: AnivioColour.accent,
                              borderRadius: BorderRadius.circular(
                                AnivioRadius.button,
                              ),
                            ),
                            child: Center(
                              child: AnivioIcon(
                                'send',
                                size: 20,
                                color: anivioTone(0xFFFFFFFF),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _replyRow(Reply r) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: CosmeticsBuilder(
                  userId: r.userId,
                  builder: (cosmetics) => Row(
                    children: [
                      Flexible(
                        child: Text(
                          r.author,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: AnivioType.arabicFace,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w900,
                            color: cosmetics.nameColour ?? AnivioColour.ink,
                          ),
                        ),
                      ),
                      if (cosmetics.title != null) ...[
                        const SizedBox(width: 6),
                        TitleBadge(cosmetics.title!, small: true),
                      ],
                    ],
                  ),
                ),
              ),
              if (r.userId != _source.me)
                AdminShieldButton(
                  source: adminRepo,
                  onTap: () => showAdminSheet(
                    context,
                    source: adminRepo,
                    targetUserId: r.userId,
                    targetName: r.author,
                    deleteKind: 'reply',
                    deleteId: r.id,
                    deleteLabel: 'حذف الرد',
                    onDeleted: () {
                      if (!mounted) return;
                      setState(() {
                        _replies = [
                          for (final x in _replies ?? const <Reply>[])
                            if (x.id != r.id) x,
                        ];
                      });
                    },
                    onMessage: _showToast,
                  ),
                ),
              Text(
                relativeTimeAr(r.createdAt),
                style: TextStyle(
                  fontFamily: AnivioType.arabicFace,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AnivioColour.faint,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            r.body,
            style: TextStyle(
              fontFamily: AnivioType.arabicFace,
              fontSize: 14,
              height: 1.8,
              color: _postBody,
            ),
          ),
        ],
      ),
    );
  }

  /// .app-head: the name, the line under it and the bell with its dot.
  Widget _head() {
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'المجتمع',
                  style: TextStyle(
                    fontFamily: AnivioType.arabicFace,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    height: 1.35,
                    color: AnivioColour.ink,
                  ),
                ),
                Text(
                  'الناس تحكي على الأنمي وكل الأعمال',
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
          AnivioPressable(
            onTap: widget.onOpenNotifications,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: AnivioIcon(
                        'bell',
                        size: 22,
                        color: anivioWhiteInDark,
                      ),
                    ),
                  ),
                  if (_bellDot)
                    PositionedDirectional(
                      top: 10,
                      start: 11,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: AnivioColour.accent,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0x00000000),
                            width: 2,
                          ),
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

  /// .composer: the user's avatar, the input and the publish button.
  Widget _composer() {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 14),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: _avatarRing),
            ),
            child: ClipOval(
              // Narrow listener: history changes (every watched
              // episode, rating, avatar edit) used to rebuild the
              // whole community page — rooms, every post, all of
              // it — when only this avatar reads the store here.
              child: CurrentAvatar(),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 42),
              child: Center(
                child: AnivioAutoDirection(
                  controller: _draft,
                  child: TextField(
                    controller: _draft,
                    maxLength: 1000,
                    buildCounter: (
                      _, {
                      required currentLength,
                      required isFocused,
                      maxLength,
                    }) => null,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _publish(),
                    cursorColor: AnivioColour.accent,
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: AnivioColour.ink,
                    ),
                    decoration: InputDecoration.collapsed(
                      hintText: 'شن رايك في آخر حلقة؟',
                      hintStyle: TextStyle(
                        fontFamily: AnivioType.arabicFace,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: AnivioColour.faint,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 11),
          AnivioPressable(
            onTap: _publish,
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: const BoxConstraints(minHeight: 42),
              padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 10),
              decoration: BoxDecoration(
                color: AnivioColour.accent,
                borderRadius: BorderRadius.circular(AnivioShape.r_btn),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_publishing) ...[
                    const SakuraLoading.inline(size: 22),
                    const SizedBox(width: 7),
                  ],
                  Text(
                    _publishing ? 'جارٍ النشر…' : 'انشر',
                    style: TextStyle(
                      fontFamily: AnivioType.arabicFace,
                      fontSize: 15,
                      fontWeight: FontWeight.w900,
                      color: anivioTone(0xFFFFFFFF),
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

  /// .sec-head: the section title.
  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 14),
      child: Text(
        title,
        style: TextStyle(
          fontFamily: AnivioType.arabicFace,
          fontSize: 19,
          fontWeight: FontWeight.w900,
          height: 1.2,
          color: AnivioColour.ink,
        ),
      ),
    );
  }

  /// .post: one discussion card.
  Widget _post(Post p) {
    final mine = p.userId == _source.me && p.userId.isNotEmpty;
    final initial = p.author.trim().isEmpty ? '؟' : p.author.trim()[0];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _hairline)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CosmeticsBuilder(
                userId: p.userId,
                builder: (cosmetics) => FramedAvatar(
                  size: 41,
                  frameId: cosmetics.frame,
                  child: Container(
                    color: _avatarColour(p.userId),
                    child: mine
                        ? const CurrentAvatar()
                        : Center(
                            child: Text(
                              initial,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: anivioTone(0xFFFFFFFF),
                              ),
                            ),
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: CosmeticsBuilder(
                  userId: p.userId,
                  builder: (cosmetics) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              p.author,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontFamily: AnivioType.arabicFace,
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                height: 1.2,
                                color:
                                    cosmetics.nameColour ?? AnivioColour.ink,
                              ),
                            ),
                          ),
                          if (cosmetics.title != null) ...[
                            const SizedBox(width: 6),
                            TitleBadge(cosmetics.title!, small: true),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        relativeTimeAr(p.createdAt),
                        style: TextStyle(
                          fontFamily: AnivioType.arabicFace,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          height: 1.2,
                          color: AnivioColour.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (!mine)
                AdminShieldButton(
                  source: adminRepo,
                  onTap: () => showAdminSheet(
                    context,
                    source: adminRepo,
                    targetUserId: p.userId,
                    targetName: p.author,
                    deleteKind: 'post',
                    deleteId: p.id,
                    deleteLabel: 'حذف المنشور',
                    onDeleted: () {
                      if (!mounted) return;
                      setState(() {
                        _posts = [
                          for (final x in _posts ?? const <Post>[])
                            if (x.id != p.id) x,
                        ];
                        if (_sheetPost?.id == p.id) _sheetPost = null;
                      });
                    },
                    onMessage: _showToast,
                  ),
                ),
              if (!mine && _source.signedIn)
                AnivioPressable(
                  semanticLabel: 'إبلاغ أو حظر',
                  expandHitTarget: true,
                  onTap: () => setState(() => _reportPost = p),
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: AnivioIcon(
                        'ellipsis-vertical',
                        size: 17,
                        color: AnivioColour.faint,
                      ),
                    ),
                  ),
                ),
              if (mine)
                AnivioPressable(
                  semanticLabel: 'حذف منشوري',
                  expandHitTarget: true,
                  onTap: () => setState(
                    () => _confirm = (
                      title: 'حذف المنشور؟',
                      body: 'بينحذف منشورك هذا وردوده نهائياً.',
                      label: 'حذف',
                      run: () => _deletePost(p),
                    ),
                  ),
                  child: SizedBox(
                    width: 36,
                    height: 36,
                    child: Center(
                      child: AnivioIcon(
                        'trash-2',
                        size: 17,
                        color: AnivioColour.faint,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 13, bottom: 4),
            child: Text(
              p.body,
              style: TextStyle(
                fontFamily: AnivioType.arabicFace,
                fontSize: 14.5,
                height: 1.85,
                fontWeight: FontWeight.w500,
                color: _postBody,
              ),
            ),
          ),
          Container(
            margin: const EdgeInsets.only(top: 6),
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                _action(
                  icon: 'heart',
                  label: '${p.likes}',
                  on: p.liked,
                  onTap: () => _toggleLike(p),
                ),
                const SizedBox(width: 6),
                _action(
                  icon: 'message-circle',
                  label: '${p.replies}',
                  onTap: () => _openReplies(p),
                ),
                const SizedBox(width: 6),
                _action(
                  label: 'مشاركة',
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: p.body));
                    _showToast('نُسخ نص المنشور');
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A stable flat colour per author (the reference's avatar colours).
  Color _avatarColour(String userId) {
    final colours = [
      anivioTone(0xFF38BDF8),
      anivioTone(0xFFA78BFA),
      anivioTone(0xFF34D399),
      anivioTone(0xFFFBBF24),
      AnivioColors.accentSoft,
    ];
    var hash = 0;
    for (final unit in userId.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return colours[hash % colours.length];
  }

  /// .post-actions button: an optional icon, then its label.
  Widget _action({
    String? icon,
    required String label,
    bool on = false,
    VoidCallback? onTap,
  }) {
    return AnivioPressable(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 38),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              AnivioIcon(
                icon,
                size: 18,
                color: on ? AnivioColour.accent2 : AnivioColour.muted,
                filled: on,
              ),
              const SizedBox(width: 7),
            ],
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                label,
                style: TextStyle(
                  fontFamily: icon != null
                      ? AnivioType.latinFace
                      : AnivioType.arabicFace,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: on ? AnivioColour.accent2 : AnivioColour.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
