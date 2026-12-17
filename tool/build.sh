#!/bin/sh
# Builds Anivio with the Supabase credentials passed as --dart-define flags.
#
# The values come from the ENVIRONMENT ONLY. They are never hardcoded here,
# never written to a file, and never committed. Without them the app builds
# but sign-in is disabled at runtime ("Supabase not configured").
#
# Usage:
#   SUPABASE_URL=https://your-project.supabase.co \
#   SUPABASE_ANON_KEY=your-anon-key \
#   sh tool/build.sh [apk|appbundle|ios]
#
# Optional: SLAYER_CLIENT_SECRET and WITCHER_FIREBASE_API_KEY, also from the
# environment only, are forwarded as --dart-define when set. They configure
# the Anime Slayer / Anime Witcher watch-history import providers; when
# unset those providers report "not configured" in the import screen.
# Never hardcode a value here and never commit one. See
# docs/import-setup.md for where each value comes from.
#
# Defaults to apk. For ios the build is unsigned (--no-codesign); sign it
# in Xcode for a device or store build.
set -eu

cd "$(dirname "$0")/../app"

# Optional --dart-define flags for the import providers (empty when unset).
OPTIONAL_DEFINES=""
if [ -n "${SLAYER_CLIENT_SECRET:-}" ]; then
  OPTIONAL_DEFINES="$OPTIONAL_DEFINES --dart-define=SLAYER_CLIENT_SECRET=$SLAYER_CLIENT_SECRET"
fi
if [ -n "${WITCHER_FIREBASE_API_KEY:-}" ]; then
  OPTIONAL_DEFINES="$OPTIONAL_DEFINES --dart-define=WITCHER_FIREBASE_API_KEY=$WITCHER_FIREBASE_API_KEY"
fi

# Warn, but do not fail, when the optional import-provider defines are
# missing: the build still works, but Slayer/Witcher import shows
# "not configured" on the device and the user cannot tell why from the
# app alone. See docs/import-setup.md for where each value comes from.
if [ -z "${SLAYER_CLIENT_SECRET:-}" ]; then
  echo "warning: SLAYER_CLIENT_SECRET is unset — Anime Slayer import will show \"not configured\" in this build (see docs/import-setup.md)." >&2
fi
if [ -z "${WITCHER_FIREBASE_API_KEY:-}" ]; then
  echo "warning: WITCHER_FIREBASE_API_KEY is unset — Anime Witcher import will show \"not configured\" in this build (see docs/import-setup.md)." >&2
fi

if [ -z "${SUPABASE_URL:-}" ] || [ -z "${SUPABASE_ANON_KEY:-}" ]; then
  echo "error: SUPABASE_URL and SUPABASE_ANON_KEY must be set in the environment." >&2
  echo "example:" >&2
  echo "  SUPABASE_URL=https://your-project.supabase.co SUPABASE_ANON_KEY=your-anon-key sh tool/build.sh apk" >&2
  echo "Get both values from the Supabase dashboard: Project Settings > API." >&2
  exit 1
fi

TARGET="${1:-apk}"
case "$TARGET" in
  apk|appbundle)
    # shellcheck disable=SC2086: OPTIONAL_DEFINES is intentionally word-split.
    flutter build "$TARGET" \
      --dart-define=SUPABASE_URL="$SUPABASE_URL" \
      --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
      $OPTIONAL_DEFINES
    ;;
  ios)
    # shellcheck disable=SC2086: OPTIONAL_DEFINES is intentionally word-split.
    flutter build ios --no-codesign \
      --dart-define=SUPABASE_URL="$SUPABASE_URL" \
      --dart-define=SUPABASE_ANON_KEY="$SUPABASE_ANON_KEY" \
      $OPTIONAL_DEFINES
    ;;
  *)
    echo "error: unknown target '$TARGET' (want apk, appbundle or ios)." >&2
    exit 1
    ;;
esac
