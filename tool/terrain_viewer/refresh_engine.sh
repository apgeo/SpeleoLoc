#!/usr/bin/env bash
# Vendors a release of the SilexGIS 3D engine into tool/terrain_viewer/engine/.
#
# Releases are published on a shared desk, one folder per version, and are
# copied whole and unchanged: sources, checksums, licence and notice. What the
# engine lacks is a request on that desk, never a change here.
#
# Usage:
#   tool/terrain_viewer/refresh_engine.sh <version>      (a folder name, e.g. 1.0.0)
#   SCENE3D_DESK=/path/to/desk tool/terrain_viewer/refresh_engine.sh <version>
#
# Afterwards: read engine/RELEASE.md for the CesiumJS versions it was tested
# with, run npm ci and node build.mjs here, point pubspec.yaml and
# TerrainViewerAssets.engineVersion at the new directory, and run
# node page_check.mjs and flutter test test/services/terrain_scene/.
set -euo pipefail

cd "$(dirname "$0")"

if [[ $# -ne 1 ]]; then
  echo "usage: $0 <version>" >&2
  exit 2
fi

RELEASE="${SCENE3D_DESK:-/srv/data/integration/scene3d-engine}/releases/$1"
[[ -d "$RELEASE/src" && -f "$RELEASE/SHA256SUMS" ]] || {
  echo "no release $1 on the desk ($RELEASE)" >&2
  exit 1
}

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -a "$RELEASE/." "$STAGE/"
(cd "$STAGE" && sha256sum --quiet -c SHA256SUMS)

rm -rf engine
mkdir engine
cp -a "$STAGE/." engine/
echo "vendored engine release $1 ($(find engine/src -type f | wc -l) files)"
