#!/usr/bin/env bash
# Verify actual APKs. No release, tag, or store publication is performed.
set -euo pipefail
trap 'echo "::error::APK verification failed at line $LINENO"' ERR
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
candidate="${1:?candidate APK required}"
baseline="${2:?previous published APK required}"
report="${3:?report directory required}"
tools_dir="$(find "${ANDROID_HOME:?}/build-tools" -mindepth 1 -maxdepth 1 -type d | sort -V | tail -1)"
test -x "$tools_dir/apksigner"
test -s "$candidate"
test -s "$baseline"
mkdir -p "$report"
basename "$tools_dir" > "$report/build-tools-version.txt"
"$tools_dir/apksigner" verify --verbose --print-certs "$candidate" > "$report/candidate-signature.txt"
"$tools_dir/apksigner" verify --print-certs "$baseline" > "$report/baseline-signature.txt"
certificate() { python3 "$script_dir/android_certificate.py" "$1"; }
candidate_cert="$(certificate "$report/candidate-signature.txt")"
baseline_cert="$(certificate "$report/baseline-signature.txt")"
test -n "$candidate_cert"
test "$candidate_cert" = "$baseline_cert" || { echo '::error::Android signing certificate changed.'; exit 1; }
"$tools_dir/aapt2" dump permissions "$candidate" > "$report/permissions.txt"
grep -F "name='android.permission.INTERNET'" "$report/permissions.txt"
"$tools_dir/aapt2" dump badging "$candidate" > "$report/candidate-badging.txt"
"$tools_dir/aapt2" dump badging "$baseline" > "$report/baseline-badging.txt"
grep -F "name='com.anivio.anivio'" "$report/candidate-badging.txt"
if grep -q '^application-debuggable' "$report/candidate-badging.txt"; then
  echo '::error::Expected a non-debuggable release APK.'
  exit 1
fi
version_code() { sed -n "s/^package: .*versionCode='\([0-9]*\)'.*/\1/p" "$1"; }
candidate_code="$(version_code "$report/candidate-badging.txt")"
baseline_code="$(version_code "$report/baseline-badging.txt")"
test "$candidate_code" -gt "$baseline_code" || { echo '::error::Android versionCode must increase.'; exit 1; }
sha256sum "$candidate" | awk '{print $1 "  app-release.apk"}' > "$report/SHA256SUMS.txt"
{
  echo 'PASS: APK signature verified and certificate matches the published baseline.'
  echo "Certificate SHA-256: $candidate_cert"
  echo 'PASS: android.permission.INTERNET present in final APK.'
  echo 'PASS: package com.anivio.anivio, non-debuggable release.'
  echo "PASS: versionCode increased from $baseline_code to $candidate_code."
} | tee "$report/result.txt"
