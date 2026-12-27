#!/usr/bin/env bash
# Builds the Google Play release artifact (.aab), and optionally a
# release-signed .apk, refusing configurations that must never reach a store
# or a tester: bundled test archives, dev tooling compiled in, a
# pre-configured sync account, a stale plugin registrant, or debug signing.
#
# Two define files: build_settings.store.json is the closed-testing build
# (sample data offered as a download, crash reporting, features testers
# cannot use hidden); build_settings.store.production.json is the public
# release, which ships without crash reporting and without sample data.
#
# Usage:
#   tool/build_store_release.sh [--production] [--apk [--split-per-abi]]
#                               [--allow-empty-sentry-dsn] [--dry-run]
#
#   --production              use build_settings.store.production.json
#   --apk                     also build a release-signed APK (universal)
#   --split-per-abi           with --apk: one smaller APK per CPU architecture
#   --allow-empty-sentry-dsn  build the closed-testing bundle without crash reporting
#   --dry-run                 run every check and print the flutter commands;
#                             build nothing and do not need the upload key
#   --define-file FILE        check and build with another define file (the
#                             checks apply unchanged); a relative FILE is
#                             relative to the current directory
#
# The checks only ever name a define key. Values — the sample-archive URL, the
# DSN — are never printed: the URL points at real data.
set -euo pipefail

# Resolved before the cd to the repo root below, so --help and a relative
# --define-file work from any directory.
script="$(realpath "$0")"

die() { echo "ERROR: $*" >&2; exit 1; }
warn() { echo "WARNING: $*" >&2; }

PRODUCTION=0 APK=0 SPLIT=0 ALLOW_NO_DSN=0 DRY=0 DEFINE_FILE=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --production) PRODUCTION=1 ;;
    --apk) APK=1 ;;
    --split-per-abi) SPLIT=1 ;;
    --allow-empty-sentry-dsn) ALLOW_NO_DSN=1 ;;
    --dry-run) DRY=1 ;;
    --define-file) [ "$#" -ge 2 ] || die "--define-file needs a path"; DEFINE_FILE="$2"; shift ;;
    -h|--help) sed -n '2,/^set -euo/p' "$script" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done
[ "$SPLIT" = 0 ] || [ "$APK" = 1 ] || die "--split-per-abi only applies with --apk"

# A define file named on the command line is relative to the caller's
# directory; the default ones are relative to the repo root.
case "$DEFINE_FILE" in
  ''|/*) ;;
  *) DEFINE_FILE="$PWD/$DEFINE_FILE" ;;
esac

cd "$(dirname "$script")/.."

if [ -z "$DEFINE_FILE" ]; then
  if [ "$PRODUCTION" = 1 ]; then
    DEFINE_FILE=build_settings.store.production.json
  else
    DEFINE_FILE=build_settings.store.json
  fi
fi

command -v jq >/dev/null || die "jq not found; install it (the define file is checked with it)."
if [ "$DRY" = 0 ]; then
  command -v flutter >/dev/null || die "flutter not found on PATH."
fi
[ -f "$DEFINE_FILE" ] || die "$DEFINE_FILE not found."
jq -e 'type == "object"' "$DEFINE_FILE" >/dev/null 2>&1 \
  || die "$DEFINE_FILE is not a JSON object."

# Reads one define as text; absent and null read as empty.
define() { jq -r --arg k "$1" '(.[$k] // "") | tostring' "$DEFINE_FILE"; }

# 1. The test-archive asset directory is bundled into ALL builds; a
#    distributable build must not ship it. The check fails closed: anything
#    that is not a directory counts (a symlink is bundled like the file it
#    points at), and a listing that fails refuses the build rather than
#    reading as empty. Only names are printed, never contents.
if [ -d assets/test_archive ]; then
  leftovers="$(find -H assets/test_archive -mindepth 1 ! -type d ! -name .gitkeep -print)" \
    || die "could not list assets/test_archive - refusing to build a release that might bundle test archives."
  [ -z "$leftovers" ] \
    || die "assets/test_archive contains: $(printf '%s\n' "$leftovers" | paste -sd, - | sed 's/,/, /g') - remove these before building a release."
elif [ -e assets/test_archive ] || [ -L assets/test_archive ]; then
  die "assets/test_archive is not a directory - refusing to build a release that might bundle it."
fi

# 2. Define file: dev tools must be off. A sample-data archive may be offered
#    in the closed-testing build (SAMPLE_DATA=true), but only as an https
#    download - a bundled asset path or a dev-machine path has no place in a
#    distributable build, and the public release offers none at all.
[ "$(define DEV_TOOLS)" = false ] || die "DEV_TOOLS must be 'false' in $DEFINE_FILE."
# Google's terms do not allow the way these map layers are loaded.
[ "$(define FEATURE_GOOGLE_LAYERS)" = false ] \
  || die "FEATURE_GOOGLE_LAYERS must be 'false' in $DEFINE_FILE."

archive_url="$(define test_archive_url)"
if [ -n "$archive_url" ]; then
  [ "$PRODUCTION" = 0 ] \
    || die "test_archive_url is set in $DEFINE_FILE - the public release offers no sample data."
  case "$archive_url" in
    https://*) ;;
    *) die "test_archive_url in $DEFINE_FILE must be an https:// URL." ;;
  esac
fi
if [ "$(define SAMPLE_DATA)" = true ]; then
  [ -n "$archive_url" ] || die "SAMPLE_DATA is 'true' in $DEFINE_FILE but test_archive_url is empty."
  [ "$PRODUCTION" = 0 ] || die "SAMPLE_DATA is 'true' in $DEFINE_FILE - the public release offers no sample data."
fi

seed_keys="$(jq -r 'keys[] | select(startswith("ftp_seed_"))' "$DEFINE_FILE" | paste -sd, - | sed 's/,/, /g')"
[ -z "$seed_keys" ] \
  || die "$DEFINE_FILE sets $seed_keys - a store build must not ship a pre-configured sync account."

if [ "$PRODUCTION" = 0 ] && [ -z "$(define SENTRY_DSN)" ]; then
  if [ "$ALLOW_NO_DSN" = 1 ]; then
    warn "SENTRY_DSN is empty in $DEFINE_FILE - this build ships without crash reporting."
  else
    die "SENTRY_DSN is empty in $DEFINE_FILE - the release ships without crash reporting. Set it, or pass --allow-empty-sentry-dsn to build anyway."
  fi
fi

# 3. A plugin registrant left behind by a test build registers the test-only
#    integration_test plugin, which a release build cannot compile. Refuse
#    rather than let Gradle fail late, or ship a bundle that registers it.
registrant=android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java
if [ -f "$registrant" ] && grep -qi 'integration_test' "$registrant"; then
  die "$registrant registers integration_test (left by a test build). Delete it and build again; flutter regenerates it without the test plugin."
fi

# 4. Upload-key signing must be configured: without android/key.properties
#    Gradle falls back to the debug key, and Play rejects debug-signed
#    bundles. Only its presence is checked - nothing in it is read or shown.
#    See tool/generate_upload_keystore.ps1.
if [ ! -f android/key.properties ]; then
  msg="android/key.properties not found - generate the upload keystore first (tool/generate_upload_keystore.ps1)."
  if [ "$DRY" = 1 ]; then warn "$msg (not needed for --dry-run)"; else die "$msg"; fi
fi

echo "checks passed for $DEFINE_FILE"

run() {
  if [ "$DRY" = 1 ]; then
    printf 'would run:'; printf ' %q' "$@"; printf '\n'
  else
    "$@"
  fi
}

run flutter build appbundle --release "--dart-define-from-file=$DEFINE_FILE"

if [ "$APK" = 1 ]; then
  apk_args=(flutter build apk --release "--dart-define-from-file=$DEFINE_FILE")
  [ "$SPLIT" = 0 ] || apk_args+=(--split-per-abi)
  run "${apk_args[@]}"
fi

[ "$DRY" = 0 ] || { echo "dry run: nothing was built"; exit 0; }

echo
echo "Store artifact: build/app/outputs/bundle/release/app-release.aab"
echo "Upload via Play Console (versionCode must exceed the last upload)."
if [ "$APK" = 1 ]; then
  echo "APK artifact(s):"
  for f in build/app/outputs/flutter-apk/app-*release.apk; do
    [ -f "$f" ] && echo "  $f ($(du -h "$f" | cut -f1))"
  done
  echo "Installing over a build with a higher versionCode requires uninstalling first (wipes app data)."
fi
