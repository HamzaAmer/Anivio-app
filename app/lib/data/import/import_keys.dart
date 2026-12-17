// Public repo: NO embedded third-party client credentials here, ever.
//
// Slayer/Witcher sync keys are supplied at build time only, as
// --dart-define values read in anime_slayer_client.dart /
// anime_witcher_client.dart:
//   --dart-define=SLAYER_CLIENT_SECRET=...
//   --dart-define=WITCHER_FIREBASE_API_KEY=...
// CI passes them from the GitHub Actions repository secrets of the
// same names (see .github/workflows/build.yml); local builds pass
// them from the environment via tool/build.sh. See
// docs/import-setup.md for where each value comes from.
//
// These embedded fallbacks stay empty in the public tree. Without
// the build defines, those two import providers honestly report
// "not configured" in the sync screen; Anime Cloud needs no key.
String get embeddedSlayerClientSecret => '';
String get embeddedWitcherApiKey => '';
