# Auth redirect setup (Google + email links)

The app sends `redirect_to=anivio://login-callback` for Google OAuth,
signup confirmation, password recovery, resend and email change
(`oauthRedirect` in `app/lib/data/supabase/supabase_client.dart`).
iOS declares the `anivio` scheme in `Info.plist`; Android declares the
`anivio://login-callback` intent-filter in `AndroidManifest.xml`.

Supabase only honours `redirect_to` values on its allow list. If
`anivio://login-callback` is missing there, GoTrue silently falls back
to the project Site URL — the default `http://localhost:3000` — and the
browser lands on localhost instead of returning to the app. That was
the Android Google/email failure on 2026-12-17.

## Required dashboard settings (one time)

Supabase project `kqjijdwrndwjshvouejs` → Authentication →
URL Configuration:

- **Redirect URLs:** add `anivio://login-callback`
- **Site URL:** must not stay `http://localhost:3000`; set it to
  `anivio://login-callback` so any link without an explicit
  `redirect_to` also returns to the app instead of localhost.

Google provider must also be enabled under Authentication → Providers
with its client ID/secret, or the authorize step itself fails before
any redirect happens.
