import 'models.dart';

/// Typed models added next to the existing [Media], [Detail] and [Chapter].
/// They are introduced incrementally: screens keep using the old classes,
/// new code (player, chapter sources) uses these. `Chapter` (models.dart) is already typed.

class AnimeSummary {
  const AnimeSummary({
    required this.id,
    required this.title,
    required this.cover,
    this.year,
    this.episodes,
  });
  final String id;
  final String title;
  final String cover;
  final int? year, episodes;
}

class Episode {
  const Episode({
    required this.id,
    required this.number,
    this.title = '',
    this.durationSeconds,
  });
  final String id;
  final int number;
  final String title;
  final int? durationSeconds;
}

class AnimeDetails {
  const AnimeDetails({
    required this.summary,
    required this.synopsis,
    this.genres = const [],
    this.episodes = const [],
  });
  final AnimeSummary summary;
  final String synopsis;
  final List<String> genres;
  final List<Episode> episodes;
}

class MangaWork {
  const MangaWork({required this.id, required this.title, this.cover = ''});
  final String id, title, cover;
}

class ChapterPage {
  const ChapterPage({
    required this.index,
    required this.url,
    this.headers = const {},
    this.width,
    this.height,
  });
  final int index;
  final String url;

  /// True pixel size when the backend provides it (page_dimensions);
  /// null until then — the reader learns it from the decoded image
  /// and caches it per URL (reader_engine.dart).
  final int? width, height;

  double? get aspect =>
      (width != null && height != null && width! > 0 && height! > 0)
      ? width! / height!
      : null;

  /// Request headers the page needs (e.g. Referer for scraped sources).
  /// Empty when the URL loads without special headers (MangaDex).
  final Map<String, String> headers;
}

/// The signed-in account's profile row (usernames, 0004).
class UserProfile {
  const UserProfile({
    required this.id,
    this.username,
    this.displayName = '',
    this.avatar = 'p01',
    this.locale = 'ar',
  });
  final String id;
  final String? username;
  final String displayName, avatar, locale;

  factory UserProfile.fromRow(Map<String, dynamic> r) => UserProfile(
    id: r['id'] as String,
    username: r['username'] as String?,
    displayName: (r['display_name'] ?? '') as String,
    avatar: (r['avatar_url'] ?? 'p01') as String,
    locale: (r['locale'] ?? 'ar') as String,
  );
}

extension MediaTyped on Media {
  AnimeSummary toSummary() => AnimeSummary(
    id: '${id ?? ''}',
    title: name,
    cover: cover,
    year: year,
    episodes: episodes,
  );
}

extension DetailTyped on Detail {
  AnimeDetails toDetails(Media m) => AnimeDetails(
    summary: m.toSummary(),
    synopsis: synopsis,
    genres: genres,
    episodes: [
      for (var i = 1; i <= episodes; i++)
        Episode(id: '${m.id ?? ''}:$i', number: i),
    ],
  );
}
