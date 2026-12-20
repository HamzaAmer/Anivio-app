/// Data models for user-installed subtitle addons (Stremio addon
/// protocol, subtitles resource only).
///
/// An addon is a remote HTTP service the user adds by link. It never
/// runs code in the app: the app reads its `manifest.json`, asks its
/// `/subtitles/{type}/{id}.json` endpoint for subtitle files, and
/// downloads the file it declares. Only Arabic subtitles are ever
/// shown; an English file is used solely as the input to the optional
/// auto-translate-to-Arabic path and is never displayed as-is.
library;

/// Why an install-by-link attempt was refused. [messageAr] is the only
/// user-facing text: plain Arabic, no provider names, no raw codes.
enum AddonInstallFailure {
  invalidUrl('الرابط غير صحيح. تأكد من نسخه كاملاً ثم حاول مرة أخرى.'),
  notHttps('الرابط غير آمن. استخدم رابطاً يبدأ بـ https.'),
  unreachable(
    'تعذّر الوصول إلى الإضافة. تأكد من الرابط ومن اتصالك ثم حاول مرة أخرى.',
  ),
  badManifest('هذا الرابط لا يعود لإضافة ترجمة صالحة.'),
  noSubtitlesResource('هذه الإضافة لا توفّر ترجمات.'),
  tooLarge('ردّ الإضافة أكبر من المسموح، فتم إيقافه.');

  const AddonInstallFailure(this.messageAr);
  final String messageAr;
}

class AddonInstallException implements Exception {
  const AddonInstallException(this.failure, [this.detail = '']);
  final AddonInstallFailure failure;

  /// Internal diagnostic only (status code, parse error). Never shown.
  final String detail;
  @override
  String toString() => 'AddonInstallException(${failure.name} $detail)';
}

/// One entry of a manifest `resources` array. Stremio allows a plain
/// string (`"subtitles"`, inheriting the manifest-level [types] and
/// [idPrefixes]) or an object (`{name, types, idPrefixes}`) narrowing
/// that one resource.
class AddonResource {
  const AddonResource({required this.name, this.types, this.idPrefixes});
  final String name;
  final List<String>? types;
  final List<String>? idPrefixes;

  Map<String, dynamic> toJson() => {
    'name': name,
    if (types != null) 'types': types,
    if (idPrefixes != null) 'idPrefixes': idPrefixes,
  };

  static AddonResource? fromJson(dynamic j) {
    if (j is String) return j.isEmpty ? null : AddonResource(name: j);
    if (j is Map && j['name'] is String && (j['name'] as String).isNotEmpty) {
      return AddonResource(
        name: j['name'] as String,
        types: _stringList(j['types']),
        idPrefixes: _stringList(j['idPrefixes']),
      );
    }
    return null;
  }
}

List<String>? _stringList(dynamic j) {
  if (j is! List) return null;
  final out = [
    for (final e in j)
      if (e is String && e.isNotEmpty) e,
  ];
  return out;
}

/// Parsed `manifest.json`. Only the fields the engine needs are kept;
/// unknown fields are ignored, never executed or rendered as markup.
class AddonManifest {
  const AddonManifest({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    required this.resources,
    required this.types,
    this.idPrefixes,
    this.logo,
    this.configurable = false,
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final List<AddonResource> resources;
  final List<String> types;
  final List<String>? idPrefixes;

  /// Optional logo URL from the manifest. Display-only in a future
  /// settings screen; the engine never fetches it.
  final String? logo;

  /// `behaviorHints.configurable`: the addon expects configuration in
  /// its URL path (the pasted link already carries it). Surfaced in the
  /// pre-install review so the user sees what they are adding.
  final bool configurable;

  AddonResource? get subtitlesResource {
    for (final r in resources) {
      if (r.name == 'subtitles') return r;
    }
    return null;
  }

  bool get offersSubtitles => subtitlesResource != null;

  /// Types the subtitles resource answers for (resource-level override
  /// wins over the manifest-level list).
  List<String> get subtitleTypes => subtitlesResource?.types ?? types;

  /// Id prefixes the subtitles resource answers for; null/empty means
  /// the addon accepts any id.
  List<String>? get subtitleIdPrefixes =>
      subtitlesResource?.idPrefixes ?? idPrefixes;

  /// Whether this addon should be asked for [type] + [contentId] at
  /// all, per its own declared types/idPrefixes.
  bool accepts(String type, String contentId) {
    if (!offersSubtitles) return false;
    if (!subtitleTypes.contains(type)) return false;
    final prefixes = subtitleIdPrefixes;
    if (prefixes == null || prefixes.isEmpty) return true;
    return prefixes.any(contentId.startsWith);
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'description': description,
    'resources': [for (final r in resources) r.toJson()],
    'types': types,
    if (idPrefixes != null) 'idPrefixes': idPrefixes,
    if (logo != null) 'logo': logo,
    'configurable': configurable,
  };

  /// Strict parse for install validation: id/name/version/resources/
  /// types must be present and well-typed, otherwise null.
  static AddonManifest? tryParse(dynamic j) {
    if (j is! Map) return null;
    final id = j['id'];
    final name = j['name'];
    final version = j['version'];
    if (id is! String || id.trim().isEmpty) return null;
    if (name is! String || name.trim().isEmpty) return null;
    if (version is! String || version.trim().isEmpty) return null;
    final rawResources = j['resources'];
    if (rawResources is! List || rawResources.isEmpty) return null;
    final resources = <AddonResource>[];
    for (final r in rawResources) {
      final parsed = AddonResource.fromJson(r);
      if (parsed != null) resources.add(parsed);
    }
    if (resources.isEmpty) return null;
    final types = _stringList(j['types']);
    if (types == null || types.isEmpty) return null;
    final hints = j['behaviorHints'];
    return AddonManifest(
      id: id.trim(),
      name: name.trim(),
      version: version.trim(),
      description: j['description'] is String ? j['description'] as String : '',
      resources: resources,
      types: types,
      idPrefixes: _stringList(j['idPrefixes']),
      logo: j['logo'] is String && (j['logo'] as String).startsWith('https://')
          ? j['logo'] as String
          : null,
      configurable: hints is Map && hints['configurable'] == true,
    );
  }

  /// Lenient parse for our own persisted copy (written by [toJson]).
  static AddonManifest? fromStoredJson(dynamic j) {
    final m = tryParse(j);
    if (m == null || j is! Map) return m;
    return AddonManifest(
      id: m.id,
      name: m.name,
      version: m.version,
      description: m.description,
      resources: m.resources,
      types: m.types,
      idPrefixes: m.idPrefixes,
      logo: m.logo,
      configurable: j['configurable'] == true,
    );
  }
}

/// An addon the user installed: where it lives plus the manifest as it
/// was at install time (refreshed only by re-installing).
class InstalledSubtitleAddon {
  const InstalledSubtitleAddon({
    required this.manifestUrl,
    required this.manifest,
    required this.installedAt,
    this.enabled = true,
  });

  /// Normalized https URL of `manifest.json`. May carry a configuration
  /// path segment; it is stored on-device only and never shared.
  final String manifestUrl;
  final AddonManifest manifest;
  final DateTime installedAt;
  final bool enabled;

  String get id => manifest.id;
  String get name => manifest.name;

  /// Base URL resource endpoints hang off: manifest URL minus the
  /// trailing `manifest.json`.
  String get baseUrl => manifestUrl.endsWith('/manifest.json')
      ? manifestUrl.substring(0, manifestUrl.length - 'manifest.json'.length)
      : '$manifestUrl/';

  /// Host shown in the pre-install review ("from example.com").
  String get host => Uri.tryParse(manifestUrl)?.host ?? '';

  InstalledSubtitleAddon copyWith({bool? enabled}) => InstalledSubtitleAddon(
    manifestUrl: manifestUrl,
    manifest: manifest,
    installedAt: installedAt,
    enabled: enabled ?? this.enabled,
  );

  Map<String, dynamic> toJson() => {
    'manifestUrl': manifestUrl,
    'manifest': manifest.toJson(),
    'installedAt': installedAt.toIso8601String(),
    'enabled': enabled,
  };

  static InstalledSubtitleAddon? fromJson(dynamic j) {
    if (j is! Map) return null;
    final url = j['manifestUrl'];
    if (url is! String || !url.startsWith('https://')) return null;
    final manifest = AddonManifest.fromStoredJson(j['manifest']);
    if (manifest == null || !manifest.offersSubtitles) return null;
    return InstalledSubtitleAddon(
      manifestUrl: url,
      manifest: manifest,
      installedAt:
          DateTime.tryParse('${j['installedAt'] ?? ''}') ?? DateTime.now(),
      enabled: j['enabled'] != false,
    );
  }
}

/// What to ask addons for: a content type plus every id form the app
/// knows for the work/episode. Addons declare which id prefixes they
/// answer (IMDb `tt…`, `kitsu:…`, `mal:…`, …); the engine only sends
/// an addon ids it declared. Episode ids follow the Stremio form
/// `{showId}:{season}:{episode}` (kitsu/mal/anilist use
/// `{prefix}:{id}:{episode}` with no season).
class SubtitleQuery {
  const SubtitleQuery({
    required this.type,
    required this.candidateIds,
    this.anilistId,
    this.episode,
  });

  /// Stremio content type: 'series' for episodes, 'movie' for films.
  final String type;
  final List<String> candidateIds;

  /// Episode identity for the backend's per-episode translation
  /// cache. Never sent to addons.
  final int? anilistId;
  final int? episode;

  /// Builds the candidate id list from whichever external ids are
  /// known. Any may be null; unknown ids are simply not offered, so an
  /// addon that needs an id the app does not have is skipped honestly
  /// instead of being sent a made-up id.
  factory SubtitleQuery.episode({
    required int episode,
    int season = 1,
    String? imdbId,
    int? kitsuId,
    int? malId,
    int? anilistId,
  }) {
    return SubtitleQuery(
      type: 'series',
      anilistId: anilistId,
      episode: episode,
      candidateIds: [
        if (imdbId != null && imdbId.isNotEmpty) '$imdbId:$season:$episode',
        if (kitsuId != null) 'kitsu:$kitsuId:$episode',
        if (malId != null) 'mal:$malId:$episode',
        if (anilistId != null) 'anilist:$anilistId:$episode',
      ],
    );
  }

  /// Work-level query for a trailer: the work itself, not an episode.
  /// Episode ids are deliberately never offered here — an episode's
  /// subtitle file does not match the trailer's timing or content,
  /// and presenting it as the trailer's subtitle would be wrong.
  /// [type] is 'movie' (the Stremio work-level form most addons
  /// declare) or 'series' with bare work ids, for addons that only
  /// declare series; the trailer search asks both forms and merges.
  factory SubtitleQuery.trailer({
    String type = 'movie',
    String? imdbId,
    int? kitsuId,
    int? malId,
    int? anilistId,
  }) {
    return SubtitleQuery(
      type: type,
      anilistId: anilistId,
      candidateIds: [
        if (imdbId != null && imdbId.isNotEmpty) imdbId,
        if (kitsuId != null) 'kitsu:$kitsuId',
        if (malId != null) 'mal:$malId',
        if (anilistId != null) 'anilist:$anilistId',
      ],
    );
  }
}

/// Normalizes an addon-reported language tag to 'ar', 'en', or the
/// lowercased base tag. Addons report ISO 639-1 (`ar`), 639-2 (`ara`,
/// `eng`), regional forms (`ar-EG`, `en_US`), or plain names.
String normalizeSubtitleLang(String raw) {
  var s = raw.trim().toLowerCase().replaceAll('_', '-');
  if (s.contains('-')) s = s.split('-').first;
  return switch (s) {
    'ar' || 'ara' || 'arabic' || 'العربية' => 'ar',
    'en' || 'eng' || 'english' => 'en',
    _ => s,
  };
}

/// One subtitle file an installed addon declared for a query.
class SubtitleEntry {
  const SubtitleEntry({
    required this.id,
    required this.url,
    required this.lang,
    required this.addonId,
    required this.addonName,
  });

  final String id;

  /// https URL exactly as declared by the installed addon. The engine
  /// fetches only URLs an installed addon declared in its subtitles
  /// response — never a URL from anywhere else.
  final String url;

  /// Normalized language ('ar', 'en', …) via [normalizeSubtitleLang].
  final String lang;
  final String addonId;

  /// Internal only; provider/addon names are not shown in the player.
  final String addonName;

  bool get isArabic => lang == 'ar';
  bool get isEnglish => lang == 'en';

  @override
  String toString() => 'SubtitleEntry($lang, $addonId, $id)';
}

/// A recommended addon for the (preview-pending) settings section.
/// Installing one goes through the exact same fetch/validate/review
/// path as a pasted link; this list only pre-fills the link.
class RecommendedSubtitleAddon {
  const RecommendedSubtitleAddon({
    required this.name,
    required this.manifestUrl,
    required this.descriptionAr,
    this.requiresIdNote = '',
  });
  final String name;
  final String manifestUrl;

  /// Short Arabic description for the review sheet. Wording rule: no
  /// internal details, nothing beyond what the addon does for the user.
  final String descriptionAr;

  /// Internal note on which content ids this addon answers for, so the
  /// integration knows when it can actually return results.
  final String requiresIdNote;
}
