// Public build: no embedded third-party client credentials.
// Provide them at build time only:
//   --dart-define=SLAYER_CLIENT_SECRET=...
//   --dart-define=WITCHER_FIREBASE_API_KEY=...
// Without them, those import providers report as not configured.
String get embeddedSlayerClientSecret => '';
String get embeddedWitcherApiKey => '';
