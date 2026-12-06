#!/usr/bin/env bash
# Vendors a LochViewer release (dankez's viewer, as the SilexGIS fork builds
# it for hosts) into assets/lochviewer/.
#
# Releases are published on the shared component desk, one folder per
# version. Its lib/ folder is copied whole and unchanged: the library loads
# its own workers, fonts and chunks from beside lochviewer.js, by the names
# the build gave them. The release's checksum list is kept next to the
# version directory (outside it, so it is not bundled) and checked here.
#
# One version ships at a time: the previous directory is removed.
#
# Usage:
#   tool/refresh_lochviewer.sh <release>    (the folder name, e.g. v2.5.15-slx.4)
#   LOCHVIEWER_DESK=/path/to/desk tool/refresh_lochviewer.sh <release>
#
# Afterwards: point pubspec.yaml's assets/lochviewer/<release>/ entries and
# LochViewerAssets.version at the new directory, run
# flutter test test/services/cave_model/ and
# node tool/lochviewer/host_page_check.mjs, and commit the refresh on its own.
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <version>" >&2
  exit 2
fi

DESK="${LOCHVIEWER_DESK:-/srv/data/integration/dankez-viewer}"
VERSION="$1"
RELEASE="$DESK/releases/$VERSION"
[[ -d "$RELEASE/lib" && -f "$RELEASE/lib.SHA256SUMS" ]] || {
  echo "no release $VERSION on the desk ($RELEASE)" >&2
  exit 1
}

TARGET="assets/lochviewer/$VERSION"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -a "$RELEASE/lib/." "$STAGE/"
(cd "$STAGE" && sha256sum --quiet -c "$RELEASE/lib.SHA256SUMS")

for old in assets/lochviewer/v*; do
  [[ -e "$old" ]] || continue
  rm -rf "$old"
done
mkdir -p "$TARGET"
cp -a "$STAGE/." "$TARGET/"
cp "$RELEASE/lib.SHA256SUMS" "$TARGET.SHA256SUMS"

echo "vendored LochViewer $VERSION into $TARGET ($(find "$TARGET" -type f | wc -l) files)"
echo "pubspec.yaml needs:"
find "$TARGET" -type d | sort | sed 's|$|/|; s|^|    - |'
