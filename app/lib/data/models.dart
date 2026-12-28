/// Plain data models shared by repositories and screens.
class Media {
  const Media(
    this.name,
    this.cover, {
    this.meta = '',
    this.progress = 0,
    this.banner,
    this.year,
    this.episodes,
    this.id,
    this.manga = false,
    this.genres = const [],
    this.startDate,
    this.chapters,
    this.country,
    this.format,
    this.kind,
    this.coverMedium,
    this.coverExtraLarge,
    this.altTitles = const [],
    this.idMal,
  });
  final bool manga;

  /// Positive: AniList id. Negative above -1,000,000,000: Jikan MAL
  /// id. At or below that bound: this app's synthetic backend-only
  /// id (see search_merge.dart). Null only when no identity is known.
  final int? id;
  final String? banner;
  final int? year;
  final int? episodes;

  /// AniList genre names (English, as the API spells them), when fetched.
  final List<String> genres;

  /// First release date, when the source states one (upcoming works).
  /// Null when unknown or only partly known — never invented.
  final DateTime? startDate;

  /// Chapter count for manga/manhwa, when the source states one.
  final int? chapters;

  /// Country of origin ('JP', 'KR', …): KR manga is manhwa.
  final String? country;

  /// AniList format ('TV', 'MOVIE', 'MANGA', …), when fetched.
  final String? format;

  /// Source-stated comic kind ('manga' | 'manhwa' | 'manhua'), when a
  /// catalog states it. A long-strip web comic (TBATE) is manhwa in
  /// the Arabic catalogs even though its country is not KR, so the
  /// country alone cannot classify it.
  final String? kind;

  Media withKind(String? kind) => Media(
    name,
    cover,
    meta: meta,
    progress: progress,
    banner: banner,
    year: year,
    episodes: episodes,
    id: id,
    manga: manga,
    genres: genres,
    startDate: startDate,
    chapters: chapters,
    country: country,
    format: format,
    kind: kind ?? this.kind,
    coverMedium: coverMedium,
    coverExtraLarge: coverExtraLarge,
    altTitles: altTitles,
    idMal: idMal,
  );

  /// 'anime' | 'manga' | 'manhwa' — KR manga is manhwa, from the
  /// real country of origin, never guessed from the title.
  String get medium => !manga
      ? 'anime'
      : (kind == 'manhwa' || country == 'KR' ? 'manhwa' : 'manga');
  final String name;

  /// Large cover (AniList `large`, ~230px): grids and details.
  final String cover;

  /// Medium cover (AniList `medium`, ~100px) when fetched: small
  /// thumbnails only — it blurs at grid size on a retina screen.
  final String? coverMedium;

  /// Extra-large cover (AniList `extraLarge`, ~460px) when fetched:
  /// the full-width home hero only — `large` (~230px) stretched
  /// across the screen read as low quality (Hamza).
  final String? coverExtraLarge;
  final String meta;
  final double progress;

  /// Other names this work is known by (AniList romaji/english title
  /// when it is not [name], plus synonyms), when the fetching query
  /// asked for them. Import matching needs them: source apps list
  /// romaji titles ("Bleach: Sennen Kessen-hen") while [name] is the
  /// English title ("BLEACH: Thousand-Year Blood War"), so comparing
  /// against [name] alone can never match those works. Empty when the
  /// query did not fetch them — never invented.
  final List<String> altTitles;

  /// MyAnimeList id (AniList `idMal`), when fetched. Null otherwise.
  final int? idMal;
}

class WatchLink {
  const WatchLink(this.site, this.url);
  final String site;
  final String url;
}

class Detail {
  const Detail(
    this.synopsis,
    this.genres,
    this.episodes, {
    this.links = const [],
    this.altTitle,
    this.synonyms = const [],
  });
  final String synopsis;
  final List<String> genres;
  final int episodes;
  final List<WatchLink> links;

  /// AniList romaji title for this title, when it differs from the display
  /// (English) title. The player tries it as an alternate backend search
  /// title: the Arabic backend lists many shows under their romaji title,
  /// so the English title alone often has no Arabic exact match.
  final String? altTitle;

  /// AniList synonyms (alternate romanizations, abbreviations, other
  /// release titles) plus the native title when it has Latin/Arabic
  /// letters. Arabic providers sometimes list a work under one of
  /// these instead of the English or romaji title, so the resolver
  /// pools them as extra search candidates when the first two miss.
  final List<String> synonyms;
}

class Chapter {
  const Chapter(
    this.id,
    this.number,
    this.title,
    this.pages, {
    this.language = '',
  });
  final String id;
  final String number;
  final String title;
  final int pages;

  /// Language of this chapter ('ar' or 'en'). '' when the source did not
  /// say (older/mock sources). Merged chapter lists carry both languages,
  /// so the reader can label each chapter and filter by language instead
  /// of silently showing one language's partial list as the whole series.
  final String language;

  /// Title with bare "Chapter N" / "Nchapter" source labels removed:
  /// rows already say «الفصل N», so the raw label only duplicates it
  /// in English («الفصل 1 · Chapter 1», «الفصل 0 - 0chapter»).
  String get displayTitle {
    final t = title.trim();
    final n = RegExp.escape(number);
    final bare = RegExp(
      '^(chapter|chap|ch\\.?|الفصل)?\\s*[-:.#]?\\s*$n\$'
      '|^$n\\s*[-:.#]?\\s*(chapter|chap|ch\\.?|الفصل)\$',
      caseSensitive: false,
    );
    if (bare.hasMatch(t)) return '';
    // «1194 - كل شيء يتغير» / «الفصل 1194 - ...» (Hamza): the row
    // already says «الفصل N», so a leading number prefix duplicates it.
    return t.replaceFirst(
      RegExp(
        '^(chapter|chap|ch\\.?|الفصل)?\\s*[-:.#]?\\s*$n\\s*[-:.–—]\\s*',
        caseSensitive: false,
      ),
      '',
    );
  }
}

/// Which service answered a catalog request. Shown in the UI when it is
/// not the primary one.
enum CatalogSource { anilist, jikan, mock }

class CatalogSnapshot {
  const CatalogSnapshot({
    required this.trending,
    required this.popular,
    required this.source,
  });
  final List<Media> trending;
  final List<Media> popular;
  final CatalogSource source;
}

/// One released episode from the airing schedule.
class AiredEpisode {
  const AiredEpisode(this.media, this.episode, this.at);
  final Media media;
  final int episode;
  final DateTime at;
}

/// The four AniList seasons. Winter is Jan-Mar, spring Apr-Jun, summer
/// Jul-Sep, fall Oct-Dec.
enum SeasonKind { winter, spring, summer, fall }

extension SeasonKindX on SeasonKind {
  /// The AniList GraphQL enum value.
  String get api => name.toUpperCase();

  /// English label, e.g. for "Fall 2026".
  String get label => switch (this) {
    SeasonKind.winter => 'Winter',
    SeasonKind.spring => 'Spring',
    SeasonKind.summer => 'Summer',
    SeasonKind.fall => 'Fall',
  };

  /// Arabic label for the selector chips.
  String get arabic => switch (this) {
    SeasonKind.winter => 'شتاء',
    SeasonKind.spring => 'ربيع',
    SeasonKind.summer => 'صيف',
    SeasonKind.fall => 'خريف',
  };
}

/// The season a date falls in.
SeasonKind seasonOf(DateTime d) => switch (d.month) {
  <= 3 => SeasonKind.winter,
  <= 6 => SeasonKind.spring,
  <= 9 => SeasonKind.summer,
  _ => SeasonKind.fall,
};

/// One character of a work, with the voice actor AniList lists first
/// (Japanese for anime; manga characters have none).
class CharacterInfo {
  const CharacterInfo({
    required this.name,
    this.image,
    this.role = '',
    this.voiceActor,
    this.voiceActorImage,
  });
  final String name;
  final String? image;

  /// AniList role: 'MAIN', 'SUPPORTING' or 'BACKGROUND'.
  final String role;
  final String? voiceActor;
  final String? voiceActorImage;
}

/// One staff member of a work.
class StaffInfo {
  const StaffInfo({required this.name, this.role = '', this.image});
  final String name;

  /// AniList role text as the API spells it (English).
  final String role;
  final String? image;
}

/// One AniList community tag with its relevance rank (0-100): the
/// share of voters who agreed the tag applies. Content
/// classification rows are derived from these, never invented.
class ContentTag {
  const ContentTag(this.name, this.rank);
  final String name;
  final int rank;
}

/// A related work (prequel / sequel / side story / spin-off …) as
/// AniList states the relation. [relationType] is the API enum.
class RelatedWork {
  const RelatedWork(this.media, this.relationType);
  final Media media;
  final String relationType;
}

/// Everything the details screen shows about one work, from AniList.
/// Every field is what the API returned; null/empty means AniList does
/// not state it and the screen leaves it out rather than inventing it.
/// [id] is null for a title-based backend-only work (in the Arabic
/// catalog, not resolved on AniList): title/cover are what the
/// backend stated and chapters resolve by title. The screen's
/// library/rating/comment key is its synthetic negative id, which
/// is never sent to AniList.
class RichDetail {
  const RichDetail({
    this.id,
    required this.title,
    this.altTitle,
    this.synonyms = const [],
    this.englishTitle,
    this.titleVariants = const [],
    this.synopsis = '',
    this.genres = const [],
    this.episodes,
    this.nextAiringEpisode,
    this.chapters,
    this.volumes,
    this.duration,
    this.format,
    this.country,
    this.kind,
    this.status,
    this.source,
    this.season,
    this.seasonYear,
    this.startDate,
    this.endDate,
    this.averageScore,
    this.meanScore,
    this.popularity,
    this.favourites,
    this.isAdult = false,
    this.cover,
    this.banner,
    this.studios = const [],
    this.characters = const [],
    this.staff = const [],
    this.similar = const [],
    this.tags = const [],
    this.related = const [],
    this.trailerId,
    this.trailerSite,
    this.trailerThumbnail,
    this.scoreDistribution = const {},
    this.statusDistribution = const {},
  });
  final int? id;
  final String title;

  /// Romaji title when it differs from [title] (backend search alt).
  final String? altTitle;

  /// AniList synonyms + native title (see [Detail.synonyms]): extra
  /// backend search candidates when English/romaji match nothing.
  final List<String> synonyms;
  final String? englishTitle;

  /// Every name AniList gives this work (English, romaji, native,
  /// synonyms), for Arabic-source resolution: the Arabic catalogs list
  /// works under whichever name they use, so matching tries them all.
  final List<String> titleVariants;
  final String synopsis;
  final List<String> genres;
  final int? episodes;
  final int? nextAiringEpisode;
  final int? chapters;
  final int? volumes;

  /// Episode length in minutes (anime).
  final int? duration;
  final String? format;

  /// Country of origin ('JP', 'KR', …): KR manga is manhwa.
  final String? country;

  /// Source-stated comic kind ('manga' | 'manhwa' | 'manhua').
  final String? kind;

  bool get isManhwa => kind == 'manhwa' || country == 'KR';

  /// AniList status: FINISHED, RELEASING, NOT_YET_RELEASED, CANCELLED, HIATUS.
  final String? status;

  /// AniList source: MANGA, ORIGINAL, LIGHT_NOVEL, …
  final String? source;
  final String? season;
  final int? seasonYear;
  final DateTime? startDate;
  final DateTime? endDate;

  /// 0–100 AniList scores.
  final int? averageScore;
  final int? meanScore;
  final int? popularity;
  final int? favourites;
  final bool isAdult;
  final String? cover;
  final String? banner;
  final List<String> studios;
  final List<CharacterInfo> characters;
  final List<StaffInfo> staff;

  /// Recommended/similar works (English title + rating on the poster).
  final List<Media> similar;

  /// AniList community tags with voter rank, for content
  /// classification. Empty when the source states none.
  final List<ContentTag> tags;

  /// Related works (seasons/parts) in AniList relation order.
  final List<RelatedWork> related;

  /// Official trailer as AniList states it: video id + site
  /// ('youtube' / 'dailymotion') + thumbnail. Null when none.
  final String? trailerId;
  final String? trailerSite;
  final String? trailerThumbnail;

  /// Vote counts by score bucket (10..100 in tens), AniList stats.
  final Map<int, int> scoreDistribution;

  /// User-list counts by status (COMPLETED, CURRENT, PLANNING, DROPPED,
  /// PAUSED, REPEATING), AniList stats.
  final Map<String, int> statusDistribution;

  /// Episodes actually aired: total when finished, next-1 while
  /// releasing. Null when AniList does not say — never invented.
  int? get airedEpisodes {
    if (status == 'RELEASING' && nextAiringEpisode != null) {
      return nextAiringEpisode! - 1;
    }
    if (status == 'NOT_YET_RELEASED') return 0;
    return episodes;
  }

  int get voteCount => scoreDistribution.values.fold(0, (a, b) => a + b);

  /// This (title-based) detail enriched with a resolved catalog
  /// twin's real metadata — statistics, characters, similar works,
  /// classification — while keeping this work's own identity: the
  /// synthetic id stays null here (the screen keys library/rating/
  /// comments by it), and the title/cover the user opened stay.
  /// Nothing is invented: every filled field is the twin's stated
  /// fact, and an empty twin field leaves this one untouched.
  RichDetail withMetadataFrom(RichDetail twin) => RichDetail(
    title: title,
    altTitle: altTitle ?? twin.altTitle,
    synonyms: synonyms.isNotEmpty ? synonyms : twin.synonyms,
    englishTitle: englishTitle ?? twin.englishTitle,
    titleVariants: titleVariants.isNotEmpty
        ? titleVariants
        : twin.titleVariants,
    synopsis: synopsis.isNotEmpty ? synopsis : twin.synopsis,
    genres: genres.isNotEmpty ? genres : twin.genres,
    episodes: episodes ?? twin.episodes,
    nextAiringEpisode: nextAiringEpisode ?? twin.nextAiringEpisode,
    chapters: chapters ?? twin.chapters,
    volumes: volumes ?? twin.volumes,
    duration: duration ?? twin.duration,
    format: format ?? twin.format,
    country: country ?? twin.country,
    kind: kind ?? twin.kind,
    status: status ?? twin.status,
    source: source ?? twin.source,
    season: season ?? twin.season,
    seasonYear: seasonYear ?? twin.seasonYear,
    startDate: startDate ?? twin.startDate,
    endDate: endDate ?? twin.endDate,
    averageScore: averageScore ?? twin.averageScore,
    meanScore: meanScore ?? twin.meanScore,
    popularity: popularity ?? twin.popularity,
    favourites: favourites ?? twin.favourites,
    isAdult: isAdult || twin.isAdult,
    cover: cover ?? twin.cover,
    banner: banner ?? twin.banner,
    studios: studios.isNotEmpty ? studios : twin.studios,
    characters: characters.isNotEmpty ? characters : twin.characters,
    staff: staff.isNotEmpty ? staff : twin.staff,
    similar: similar.isNotEmpty ? similar : twin.similar,
    tags: tags.isNotEmpty ? tags : twin.tags,
    related: related.isNotEmpty ? related : twin.related,
    trailerId: trailerId ?? twin.trailerId,
    trailerSite: trailerSite ?? twin.trailerSite,
    trailerThumbnail: trailerThumbnail ?? twin.trailerThumbnail,
    scoreDistribution: scoreDistribution.isNotEmpty
        ? scoreDistribution
        : twin.scoreDistribution,
    statusDistribution: statusDistribution.isNotEmpty
        ? statusDistribution
        : twin.statusDistribution,
  );
}
