/// Subtitle addons engine (Stremio protocol, subtitles resource).
///
/// Wired into Settings → Player (approved preview
/// anivio-subtitle-addons-preview) and the player's subtitle attach
/// path. Arabic subtitles only are ever shown; an English file is
/// solely auto-translate input.
library;

export 'cue_translator.dart';
export 'subtitle_addon_client.dart';
export 'subtitle_addon_engine.dart';
export 'subtitle_addon_models.dart';
export 'subtitle_addon_store.dart';
export 'subtitle_file.dart';
