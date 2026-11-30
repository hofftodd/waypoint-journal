#!/bin/sh
# Archive Waypoint Journal for iOS/iPadOS and macOS and upload both to App Store Connect,
# where they appear in TestFlight a few minutes later (internal testers: no review).
# Usage: scripts/testflight.sh [ios|mac|all]   (default: all)
# Needs: Xcode signed in to team 73JTYQP8VA; the app record in App Store Connect.
set -eu
cd "$(dirname "$0")/.."
which=${1:-all}
build=$(git rev-list --count HEAD)          # always increasing; TestFlight needs a new number per upload
root=$(pwd)
out="$root/build/testflight/$build"
mkdir -p "$out"
# Build from a clean checkout of HEAD so uncommitted work never ships.
src=$(mktemp -d "${TMPDIR:-/tmp}/waypoint-release.XXXXXX")
git worktree add --detach -q "$src" HEAD
trap 'cd "$root"; git worktree remove --force "$src"' EXIT
cd "$src"
xcodegen generate -q

archive() {   # $1 = destination, $2 = name
  echo "==> Archiving $2 (build $build)"
  xcodebuild -project WaypointJournal.xcodeproj -scheme WaypointJournal -configuration Release \
    -destination "$1" -archivePath "$out/$2.xcarchive" \
    -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$build" archive -quiet
  echo "==> Uploading $2"
  xcodebuild -exportArchive -archivePath "$out/$2.xcarchive" -exportPath "$out/$2" \
    -exportOptionsPlist "$src/scripts/ExportOptions.plist" -allowProvisioningUpdates -quiet
}

case "$which" in
  ios) archive "generic/platform=iOS" ios ;;
  mac) archive "generic/platform=macOS" mac ;;
  all) archive "generic/platform=iOS" ios; archive "generic/platform=macOS" mac ;;
  *) echo "usage: $0 [ios|mac|all]" >&2; exit 2 ;;
esac
echo "==> Done: build $build uploaded. It shows in TestFlight after App Store Connect finishes processing."
