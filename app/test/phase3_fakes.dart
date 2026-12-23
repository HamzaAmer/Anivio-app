// Shared fake data sources for the Phase 3 real-data screens. Every fake
// answers from fields and records calls; none touches the network, secure
// storage, or Supabase.
import 'package:anivio/data/arabic_source.dart';
import 'package:anivio/data/import/import_models.dart';
import 'package:anivio/data/import/import_service.dart';
import 'package:anivio/data/import/import_store.dart';
import 'package:anivio/data/models.dart';
import 'package:anivio/data/repositories/comments_repository.dart';
import 'package:anivio/data/repositories/community_repository.dart';
import 'package:anivio/data/sources/anilist_source.dart';
import 'package:anivio/data/title_match.dart';

Media fakeMedia(
  int id,
  String name, {
  String meta = '8.5',
  int? year = 2024,
  int? episodes = 12,
  int? chapters,
  bool manga = false,
  String? country,
  String? format,
  List<String> genres = const ['Action'],
  String? banner,
}) => Media(
  name,
  '',
  meta: meta,
  banner: banner,
  id: id,
  year: year,
  episodes: episodes,
  chapters: chapters,
  manga: manga,
  country: country,
  format: format,
  genres: genres,
);

RichDetail fakeDetail(
  int id,
  String title, {
  String? altTitle,
  String synopsis = 'A real synopsis from the fake source.',
  List<String> genres = const ['Action', 'Drama'],
  int? episodes = 12,
  int? chapters,
  List<Media> similar = const [],
  Map<int, int> scoreDistribution = const {80: 10, 90: 30},
  Map<String, int> statusDistribution = const {'COMPLETED': 40, 'CURRENT': 10},
  List<CharacterInfo> characters = const [],
  List<StaffInfo> staff = const [],
}) => RichDetail(
  id: id,
  title: title,
  altTitle: altTitle,
  synopsis: synopsis,
  genres: genres,
  episodes: episodes,
  chapters: chapters,
  duration: episodes == null ? null : 24,
  format: chapters == null ? 'TV' : 'MANGA',
  status: 'FINISHED',
  source: 'MANGA',
  season: 'FALL',
  seasonYear: 2024,
  averageScore: 87,
  meanScore: 85,
  popularity: 12345,
  favourites: 678,
  studios: const ['Fake Studio'],
  characters: characters,
  staff: staff,
  similar: similar,
  scoreDistribution: scoreDistribution,
  statusDistribution: statusDistribution,
);

class FakeBrowseSource implements BrowseSource {
  List<Media> browseResults = const [];
  List<Media> searchResults = const [];
  List<AiredEpisode> airedResults = const [];
  RichDetail? detail;
  final Map<int, RichDetail> detailsById = {};
  Object? browseError;
  Object? searchError;
  Object? detailError;
  Object? airedError;
  Future<List<Media>> Function({
    String sort,
    String type,
    String? country,
    String? genre,
    String? format,
    int page,
    int per,
  })?
  browseHandler;
  Future<List<Media>> Function(String q)? searchHandler;
  Future<List<Media>> Function(String q, int page, int per)? searchPageHandler;

  final List<String> calls = [];
  String? lastSort;
  String? lastType;
  String? lastCountry;
  String? lastGenre;
  String? lastFormat;
  String? lastQuery;

  @override
  Future<List<Media>> browse({
    String sort = 'POPULARITY_DESC',
    String type = 'ANIME',
    String? country,
    String? genre,
    String? format,
    int page = 1,
    int per = 24,
  }) async {
    calls.add('browse:$sort:$type:$country:$genre:$format:$page:$per');
    lastSort = sort;
    lastType = type;
    lastCountry = country;
    lastGenre = genre;
    lastFormat = format;
    final handler = browseHandler;
    if (handler != null) {
      return handler(
        sort: sort,
        type: type,
        country: country,
        genre: genre,
        format: format,
        page: page,
        per: per,
      );
    }
    final e = browseError;
    if (e != null) throw e;
    return browseResults;
  }

  @override
  Future<List<Media>> search(String q, {int page = 1, int per = 24}) async {
    calls.add('search:$q:$page:$per');
    final pageHandler = searchPageHandler;
    if (pageHandler != null) return pageHandler(q, page, per);
    lastQuery = q;
    final handler = searchHandler;
    if (handler != null) return handler(q);
    final e = searchError;
    if (e != null) throw e;
    return searchResults;
  }

  @override
  Future<RichDetail> richDetail(int id) async {
    calls.add('detail:$id');
    final e = detailError;
    if (e != null) throw e;
    final found = detailsById[id] ?? detail;
    if (found == null) throw StateError('no fake detail for $id');
    return found;
  }

  @override
  Future<List<AiredEpisode>> aired({int page = 1, int per = 20}) async {
    calls.add('aired:$page:$per');
    final e = airedError;
    if (e != null) throw e;
    return airedResults;
  }
}

class FakeArabicSource implements ArabicSource {
  final List<int> warmedEpisodes = [];

  @override
  void warmEpisode(List<TitleHit> hits, int episode) {
    warmedEpisodes.add(episode);
  }

  List<int>? episodesResult = const [1, 2, 3];
  bool episodesArabic = true;
  List<Chapter> chaptersResult = const [];
  bool chaptersComplete = true;

  @override
  bool get lastChaptersComplete => chaptersComplete;
  bool? availableResult = true;
  String? synopsisArResult;
  Object? episodesError;
  Object? chaptersError;
  final List<String> calls = [];

  @override
  Future<EpisodeListing?> episodeListing(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
    bool forceRefresh = false,
  }) async {
    final eps = await episodes(title, altTitle: altTitle, altTitles: altTitles);
    return eps == null ? null : EpisodeListing(eps, arabic: episodesArabic);
  }

  @override
  Future<List<int>?> episodes(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
  }) async {
    calls.add('episodes:$title:$altTitle');
    final e = episodesError;
    if (e != null) throw e;
    return episodesResult;
  }

  @override
  Future<List<Chapter>> chapters(
    String title, {
    bool forceRefresh = false,
    List<String> altTitles = const [],
  }) async {
    calls.add('chapters:$title');
    final e = chaptersError;
    if (e != null) throw e;
    return chaptersResult;
  }

  @override
  Future<String?> synopsisAr(
    String title, {
    String? altTitle,
    List<String> altTitles = const [],
    bool manga = false,
    String english = '',
  }) async {
    calls.add('synopsisAr:$title:$altTitle');
    return synopsisArResult;
  }

  @override
  Future<bool?> available(
    String title, {
    required bool manga,
    String? altTitle,
    List<String> altTitles = const [],
  }) async {
    calls.add('available:$title:$manga:$altTitle');
    return availableResult;
  }
}

class FakeCommunitySource implements CommunitySource {
  @override
  bool configured = true;
  @override
  bool signedIn = true;
  @override
  String me = 'me';
  String authorName = 'Me';
  List<Post> posts = [];
  final Map<String, List<Reply>> repliesByPost = {};
  List<AppNotification> notificationsList = [];
  Object? feedError;
  Object? createError;
  Object? likeError;
  Object? notificationsError;
  final List<String> calls = [];
  int _seq = 0;

  @override
  Future<List<Post>> feed({int offset = 0, int limit = 50}) async {
    calls.add('feed:$offset');
    final e = feedError;
    if (e != null) throw e;
    if (offset >= posts.length) return const [];
    final end = offset + limit > posts.length ? posts.length : offset + limit;
    return posts.sublist(offset, end);
  }

  @override
  Future<void> createPost(String body) async {
    calls.add('create:$body');
    final e = createError;
    if (e != null) throw e;
    posts = [
      Post('new-${++_seq}', me, authorName, body, DateTime.now(), 0, false, 0),
      ...posts,
    ];
  }

  @override
  Future<void> deletePost(String id) async {
    calls.add('delete:$id');
    posts = [
      for (final p in posts)
        if (p.id != id) p,
    ];
  }

  @override
  Future<void> setLike(String postId, bool on) async {
    calls.add('like:$postId:$on');
    final e = likeError;
    if (e != null) throw e;
    posts = [
      for (final p in posts)
        if (p.id == postId)
          p.copyWith(liked: on, likes: p.likes + (on ? 1 : -1))
        else
          p,
    ];
  }

  @override
  Future<List<Reply>> replies(
    String postId, {
    int offset = 0,
    int limit = 30,
  }) async {
    calls.add('replies:$postId:$offset');
    final all = repliesByPost[postId] ?? const <Reply>[];
    if (offset >= all.length) return const [];
    final end = offset + limit > all.length ? all.length : offset + limit;
    return all.sublist(offset, end);
  }

  @override
  Future<void> addReply(String postId, String body) async {
    calls.add('reply:$postId:$body');
    repliesByPost[postId] = [
      ...(repliesByPost[postId] ?? const <Reply>[]),
      Reply('reply-${++_seq}', me, authorName, body, DateTime.now()),
    ];
    posts = [
      for (final p in posts)
        if (p.id == postId) p.copyWith(replies: p.replies + 1) else p,
    ];
  }

  @override
  Future<List<AppNotification>> notifications({
    int offset = 0,
    int limit = 50,
  }) async {
    calls.add('notifications:$offset:$limit');
    final e = notificationsError;
    if (e != null) throw e;
    if (offset >= notificationsList.length) return const [];
    final end = offset + limit > notificationsList.length
        ? notificationsList.length
        : offset + limit;
    return notificationsList.sublist(offset, end);
  }

  @override
  Future<void> markAllRead() async {
    calls.add('markAllRead');
    notificationsList = [
      for (final n in notificationsList)
        AppNotification(n.id, n.kind, n.who, n.postId, true, n.createdAt),
    ];
  }

  @override
  Future<void> markRead(String id) async {
    calls.add('markRead:$id');
    notificationsList = [
      for (final n in notificationsList)
        if (n.id == id)
          AppNotification(n.id, n.kind, n.who, n.postId, true, n.createdAt)
        else
          n,
    ];
  }

  final Set<String> blocked = {};
  Object? moderationError;

  @override
  Future<Post?> postById(String id) async {
    calls.add('postById:$id');
    for (final p in posts) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  Future<void> reportPost(String postId, {String reason = ''}) async {
    calls.add('report:$postId:$reason');
    final e = moderationError;
    if (e != null) throw e;
  }

  @override
  Future<void> blockUser(String userId) async {
    calls.add('block:$userId');
    final e = moderationError;
    if (e != null) throw e;
    blocked.add(userId);
  }

  @override
  Future<Set<String>> blockedUserIds() async => {...blocked};
}

class FakeCommentsSource implements CommentsSource {
  @override
  String me = 'me';
  @override
  bool signedIn = true;
  List<EpisodeComment> comments = [];
  Object? listError;
  final List<String> calls = [];
  int _seq = 0;

  @override
  Future<List<EpisodeComment>> list(
    int mediaId,
    String kind,
    String number, {
    int page = 0,
  }) async {
    calls.add('list:$mediaId:$kind:$number:$page');
    final e = listError;
    if (e != null) throw e;
    final start = page * 20;
    if (start >= comments.length) return const [];
    final end = start + 20 > comments.length ? comments.length : start + 20;
    return comments.sublist(start, end);
  }

  @override
  Future<void> post(
    int mediaId,
    String kind,
    String number,
    String body,
  ) async {
    calls.add('post:$mediaId:$kind:$number:$body');
    comments = [
      EpisodeComment('comment-${++_seq}', me, 'Me', body, DateTime.now()),
      ...comments,
    ];
  }

  @override
  Future<void> remove(String id) async {
    calls.add('remove:$id');
    comments = [
      for (final c in comments)
        if (c.id != id) c,
    ];
  }
}

class FakeImporter implements SyncImporter {
  @override
  bool slayerConfigured = false;
  @override
  bool witcherConfigured = false;
  final Map<ImportProvider, ImportConnection> connections = {};
  ImportedHistory? history;
  List<MatchedImportItem> matched = const [];
  ImportApplyResult applyResult = const ImportApplyResult(
    appliedTitles: 1,
    appliedEpisodes: 3,
  );
  Object? connectError;
  Object? fetchError;
  final List<String> calls = [];
  List<MatchedImportItem> appliedItems = const [];

  ImportConnection _connection(ImportProvider p) =>
      connections[p] ?? ImportConnection(provider: p, connected: false);

  @override
  Future<ImportConnection> connection(ImportProvider p) async {
    calls.add('connection:${p.id}');
    return _connection(p);
  }

  @override
  Future<ImportConnection> connect(
    ImportProvider p, {
    required String login,
    required String password,
  }) async {
    calls.add('connect:${p.id}:$login:${password.isNotEmpty}');
    final e = connectError;
    if (e != null) throw e;
    final connection = ImportConnection(
      provider: p,
      connected: true,
      displayName: login,
    );
    connections[p] = connection;
    return connection;
  }

  @override
  Future<void> disconnect(ImportProvider p) async {
    calls.add('disconnect:${p.id}');
    connections[p] = ImportConnection(provider: p, connected: false);
  }

  @override
  Future<ImportedHistory> fetchHistory(ImportProvider p) async {
    calls.add('fetch:${p.id}');
    final e = fetchError;
    if (e != null) throw e;
    return history ??
        ImportedHistory(
          provider: p,
          items: const [],
          fetchedAt: DateTime.now(),
        );
  }

  @override
  Future<List<MatchedImportItem>> matchHistory(ImportedHistory history) async {
    calls.add('match:${history.provider.id}');
    return matched;
  }

  @override
  Future<ImportApplyResult> applyConfirmed(
    List<MatchedImportItem> items,
  ) async {
    calls.add('apply:${items.where((i) => i.confirmed).length}');
    appliedItems = items;
    return applyResult;
  }

  @override
  Future<void> setLastImport(
    ImportProvider p,
    DateTime when, {
    int? titles,
    int? episodes,
  }) async {
    calls.add('lastImport:${p.id}');
    final old = _connection(p);
    connections[p] = ImportConnection(
      provider: p,
      connected: old.connected,
      displayName: old.displayName,
      lastImportAt: when,
      lastImportTitles: titles ?? old.lastImportTitles,
      lastImportEpisodes: episodes ?? old.lastImportEpisodes,
      reimportEnabled: old.reimportEnabled,
    );
  }
}
