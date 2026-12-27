import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../../player/stream_source.dart';
import 'cue_translator.dart';
import 'subtitle_addon_client.dart';
import 'subtitle_addon_models.dart';
import 'subtitle_addon_store.dart';
import 'subtitle_file.dart';

/// Result of asking every enabled addon for one episode. [arabic] is
/// what may be shown; [englishFallback] exists only as auto-translate
/// input and must never reach the player as-is.
class SubtitleSearchResult {
  const SubtitleSearchResult({
    required this.arabic,
    required this.englishFallback,
    required this.addonsAsked,
  });
  final List<SubtitleEntry> arabic;
  final List<SubtitleEntry> englishFallback;

  /// Enabled addons that declared they accept at least one candidate
  /// id. Zero means the query carried no id form any installed addon
  /// understands — an integration gap, not "no subtitles exist".
  final int addonsAsked;

  bool get hasArabic => arabic.isNotEmpty;
}

/// Orchestrates subtitle addons: install-by-link with pre-install
/// review, persistence, per-episode query across addons, Arabic-only
/// selection, optional English→Arabic auto-translate, and caching.
///
/// Wired in `player_reference.dart` `_applySub`: when the chosen
/// variant has no Arabic soft track and is not hardsub, the player
/// asks [arabicTrackFor] (ids resolved through the backend mapping)
/// and attaches the returned track exactly like a backend Arabic
/// track; a null answer keeps the honest failure. The CC button and
/// subtitle size/show options are untouched: the engine only
/// produces a `SubtitleTrack`. Settings UI lives in
/// `subtitle_addons_section.dart` (approved preview
/// anivio-subtitle-addons-preview).
class SubtitleAddonEngine {
  SubtitleAddonEngine({
    required this.client,
    required this.store,
    this.translator = const UnavailableCueTranslator(),
    this.queryBudget = const Duration(seconds: 20),
  });

  final SubtitleAddonClient client;
  final SubtitleAddonStore store;
  final CueTranslator translator;

  /// Overall budget for one episode query across all addons; a slow
  /// addon must not hold playback hostage.
  final Duration queryBudget;

  /// In-memory SRT cache (entry URL + kind → SRT), bounded.
  final Map<String, String> _srtCache = {};
  static const _maxCachedSrts = 24;

  /// Recommended addons for the settings section. Installing one runs
  /// the same fetch/validate/review as a pasted link. The list is
  /// deliberately short: only entries whose manifest URL is verified
  /// belong here, and additions are a product decision.
  static const recommended = <RecommendedSubtitleAddon>[
    RecommendedSubtitleAddon(
      name: 'OpenSubtitles',
      manifestUrl: 'https://opensubtitles-v3.strem.io/manifest.json',
      descriptionAr: 'أكبر مكتبة ترجمات، والعربي متوفر فيها لأعمال واجدة',
      requiresIdNote:
          'Official Stremio addon (OpenSubtitles v3); declares IMDb '
          '(tt) id prefixes for movie/series, so it answers only when '
          'the query carries an IMDb episode id.',
    ),
    RecommendedSubtitleAddon(
      name: 'SubSense',
      manifestUrl: 'https://subsense.nepiraw.com/manifest.json',
      descriptionAr: 'يبحث في مكتبات ترجمات واجدة مرة وحدة، وينفع كاحتياط',
      requiresIdNote:
          'Community aggregator; languages are chosen on its own '
          'configure page, the plain manifest serves its defaults. '
          'Arabic entries are shown, English only feeds auto-translate.',
    ),
  ];

  /// Fetches + validates a link for the pre-install review sheet.
  /// Persists nothing; show [InstalledSubtitleAddon.manifest] name,
  /// description, version and [InstalledSubtitleAddon.host], then
  /// call [installPreviewed] only on the user's confirmation.
  Future<InstalledSubtitleAddon> previewInstall(String link) =>
      client.fetchForInstall(link);

  Future<List<InstalledSubtitleAddon>> installPreviewed(
    InstalledSubtitleAddon addon,
  ) => store.install(addon);

  /// Convenience: preview + install in one step (no review). The
  /// settings UI should prefer the two-step path.
  Future<List<InstalledSubtitleAddon>> install(String link) async =>
      store.install(await client.fetchForInstall(link));

  Future<List<InstalledSubtitleAddon>> installed() => store.load();

  Future<List<InstalledSubtitleAddon>> uninstall(String addonId) =>
      store.remove(addonId);

  Future<List<InstalledSubtitleAddon>> setEnabled(
    String addonId,
    bool enabled,
  ) => store.setEnabled(addonId, enabled);

  /// Priority move (-1 up, +1 down) for the settings section.
  Future<List<InstalledSubtitleAddon>> move(String addonId, int delta) =>
      store.move(addonId, delta);

  /// Undo of a removal, back at the old priority position.
  Future<List<InstalledSubtitleAddon>> restore(
    InstalledSubtitleAddon addon,
    int index,
  ) => store.restore(addon, index);

  /// Asks every enabled addon concurrently. Per-addon failures are
  /// isolated; the whole query is bounded by [queryBudget].
  Future<SubtitleSearchResult> findSubtitles(SubtitleQuery query) async {
    final addons = [
      for (final a in await store.load())
        if (a.enabled) a,
    ];
    final askable = [
      for (final a in addons)
        if (query.candidateIds.any((id) => a.manifest.accepts(query.type, id)))
          a,
    ];
    if (askable.isEmpty) {
      return const SubtitleSearchResult(
        arabic: [],
        englishFallback: [],
        addonsAsked: 0,
      );
    }
    final perAddon = await Future.wait([
      for (final a in askable)
        client
            .querySubtitles(a, query)
            .timeout(queryBudget, onTimeout: () => const <SubtitleEntry>[])
            .catchError((_) => const <SubtitleEntry>[]),
    ]);
    final arabic = <SubtitleEntry>[];
    final english = <SubtitleEntry>[];
    final seen = <String>{};
    // Install order is the user's priority order.
    for (final entries in perAddon) {
      for (final e in entries) {
        if (!seen.add(subtitleEntryKey(e))) continue;
        if (e.isArabic) {
          arabic.add(e);
        } else if (e.isEnglish) {
          english.add(e);
        }
        // Every other language is dropped here and never surfaces.
      }
    }
    return SubtitleSearchResult(
      arabic: arabic,
      englishFallback: english,
      addonsAsked: askable.length,
    );
  }

  /// The player's entry point: an Arabic [SubtitleTrack] for [query],
  /// or null when no installed addon can provide Arabic subtitles
  /// (including the auto-translate path when [autoTranslate] is on).
  /// The track's `loadSrt` downloads, parses, verifies Arabic, and
  /// caches; it throws if the chosen file turns out unusable, so the
  /// player's existing subtitle-failure handling applies unchanged.
  Future<SubtitleTrack?> arabicTrackFor(
    SubtitleQuery query, {
    required bool autoTranslate,
  }) async {
    final result = await findSubtitles(query);
    if (result.hasArabic) {
      // Every Arabic candidate, in priority order: the first file
      // may be dead, empty or not Arabic at all — try the rest
      // before giving up (the old code took only the first).
      return SubtitleTrack(
        lang: 'ar',
        label: 'العربية',
        loadSrt: () => _firstUsable(result.arabic, _arabicSrt),
      );
    }
    if (autoTranslate && result.englishFallback.isNotEmpty) {
      return SubtitleTrack(
        lang: 'ar',
        label: 'العربية',
        loadSrt: () => _firstUsable(
          result.englishFallback,
          (e) => _translatedArabicSrt(e, query),
        ),
      );
    }
    return null;
  }

  /// An Arabic [SubtitleTrack] for one specific [entry] the user
  /// picked (the trailer CC sheet lists search results for choice,
  /// unlike the episode path which takes the first). Arabic entries
  /// load as-is after verification; an English entry is only ever
  /// auto-translate input and yields null when [autoTranslate] is
  /// off — English text itself never reaches the player.
  SubtitleTrack? trackForEntry(
    SubtitleEntry entry,
    SubtitleQuery query, {
    required bool autoTranslate,
  }) {
    if (entry.isArabic) {
      return SubtitleTrack(
        lang: 'ar',
        label: 'العربية',
        loadSrt: () => _arabicSrt(entry),
      );
    }
    if (entry.isEnglish && autoTranslate) {
      return SubtitleTrack(
        lang: 'ar',
        label: 'العربية',
        loadSrt: () => _translatedArabicSrt(entry, query),
      );
    }
    return null;
  }

  /// Translates an English SRT (e.g. the trailer's own English
  /// captions, whose timing actually matches the trailer) to
  /// Arabic. Null when translation is unavailable or unverifiable;
  /// English text itself never reaches the player.
  Future<String?> translateSrtToArabic(String srt, {int? anilistId, String sourceLang = 'en'}) async {
    final cues = parseSubtitleFile(srt);
    if (cues.isEmpty) return null;
    // Already Arabic (YouTube tlang=ar): use as-is, never re-translate.
    if (cues.any((c) => containsArabic(c.text))) return cuesToSrt(cues);
    final translated = await translator.translateCues(
      [for (final c in cues) c.text],
      anilistId: anilistId,
      sourceLang: sourceLang,
    );
    if (translated == null || translated.length != cues.length) return null;
    if (!translated.any(containsArabic)) return null;
    return cuesToSrt([
      for (var i = 0; i < cues.length; i++) cues[i].withText(translated[i]),
    ]);
  }

  /// First entry whose file actually loads and verifies; throws
  /// only when every alternative failed.
  Future<String> _firstUsable(
    List<SubtitleEntry> entries,
    Future<String> Function(SubtitleEntry) load,
  ) async {
    Object? lastError;
    for (final entry in entries) {
      try {
        return await load(entry);
      } catch (e) {
        lastError = e;
        continue;
      }
    }
    throw lastError ?? const FormatException('no usable subtitle file');
  }

  Future<String> _arabicSrt(SubtitleEntry entry) async {
    final key = 'ar:${entry.url}';
    final cached = _cacheGet(key);
    if (cached != null) return cached;
    final cues = parseSubtitleFile(await client.downloadSubtitle(entry));
    if (cues.isEmpty) {
      throw const FormatException('subtitle file has no cues');
    }
    // The addon declared Arabic; verify before showing. A file with
    // no Arabic script at all is not what it claimed to be.
    if (!cues.any((c) => containsArabic(c.text))) {
      throw const FormatException('declared Arabic file has no Arabic');
    }
    final srt = cuesToSrt(cues);
    _cachePut(key, srt);
    return srt;
  }

  Future<String> _translatedArabicSrt(
    SubtitleEntry entry,
    SubtitleQuery query,
  ) async {
    final key = 'tr:${entry.url}';
    final cached = _cacheGet(key);
    if (cached != null) return cached;
    final cues = parseSubtitleFile(await client.downloadSubtitle(entry));
    if (cues.isEmpty) {
      throw const FormatException('subtitle file has no cues');
    }
    final translated = await translator.translateCues(
      [for (final c in cues) c.text],
      anilistId: query.anilistId,
      episode: query.episode,
    );
    if (translated == null || translated.length != cues.length) {
      // Honest unavailable: never fall back to showing English.
      throw const FormatException('auto-translate unavailable');
    }
    final srt = cuesToSrt([
      for (var i = 0; i < cues.length; i++) cues[i].withText(translated[i]),
    ]);
    _cachePut(key, srt);
    return srt;
  }

  String? _cacheGet(String key) {
    final v = _srtCache.remove(key);
    if (v != null) _srtCache[key] = v; // LRU touch
    return v;
  }

  void _cachePut(String key, String srt) {
    _srtCache[key] = srt;
    while (_srtCache.length > _maxCachedSrts) {
      _srtCache.remove(_srtCache.keys.first);
    }
  }

  /// Stable cache identity for a query+entry pair, for a future
  /// persistent (on-disk) subtitle cache. Not used yet: translated
  /// SRTs are large and SharedPreferences is the wrong store for them.
  /// Identity for dedupe: same language + same file behind
  /// different signed/query URLs or addon mirrors is one entry,
  /// not five identical CC rows (Hamza's trailer sheet).
  static String subtitleEntryKey(SubtitleEntry e) {
    final uri = Uri.tryParse(e.url);
    final path = (uri?.path ?? e.url).replaceAll(RegExp(r'/+$'), '');
    final host = uri?.host ?? '';
    // Entry ids often carry the real file identity when the URL is
    // a signed redirect; prefer a stable-looking id.
    final id = e.id.trim();
    final idKey = (id.isNotEmpty && !id.startsWith('http')) ? id : '';
    return '${e.lang}|$host$path|$idKey';
  }

  static String cacheKeyFor(SubtitleEntry entry) =>
      sha256.convert(utf8.encode('${entry.addonId}|${entry.url}')).toString();
}
