#!/bin/sh
# Archive Waypoint Journal for iOS/iPadOS and macOS and upload both to App Store Connect,
# where they appear in TestFlight a few minutes later (internal testers: no review).
# Usage: scripts/testflight.sh [ios|mac|all]   (default: all)
# Needs: the app record in App Store Connect, and a way to sign in to it:
#   - an App Store Connect API key (preferred: it doesn't sign out). Put these three lines in
#     ~/.appstoreconnect/waypoint-journal.env (outside the repo; never commit the key):
#       ASC_KEY_ID=ABC123DEFG
#       ASC_ISSUER_ID=00000000-0000-0000-0000-000000000000
#       ASC_KEY_PATH=$HOME/.appstoreconnect/private_keys/AuthKey_ABC123DEFG.p8
#     or set the same variables in the environment. The key needs the Admin role (or App
#     Manager with access to certificates) so automatic signing can update profiles.
#   - otherwise, Xcode signed in to team 73JTYQP8VA (Settings → Accounts).
set -eu
cd "$(dirname "$0")/.."
config="${ASC_CONFIG:-$HOME/.appstoreconnect/waypoint-journal.env}"
# shellcheck disable=SC1090
[ -f "$config" ] && . "$config"
auth=""
if [ -n "${ASC_KEY_ID:-}" ] || [ -n "${ASC_ISSUER_ID:-}" ] || [ -n "${ASC_KEY_PATH:-}" ]; then
  : "${ASC_KEY_ID:?ASC_KEY_ID is missing (see the top of this script)}"
  : "${ASC_ISSUER_ID:?ASC_ISSUER_ID is missing (see the top of this script)}"
  : "${ASC_KEY_PATH:?ASC_KEY_PATH is missing (see the top of this script)}"
  [ -f "$ASC_KEY_PATH" ] || { echo "No API key at $ASC_KEY_PATH" >&2; exit 1; }
  auth="-authenticationKeyPath $ASC_KEY_PATH -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID"
  echo "==> Signing in to App Store Connect with API key $ASC_KEY_ID"
else
  echo "==> No App Store Connect API key set up; using Xcode's signed-in account"
fi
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
    -allowProvisioningUpdates $auth CURRENT_PROJECT_VERSION="$build" archive -quiet
  echo "==> Uploading $2"
  xcodebuild -exportArchive -archivePath "$out/$2.xcarchive" -exportPath "$out/$2" \
    -exportOptionsPlist "$src/scripts/ExportOptions.plist" -allowProvisioningUpdates $auth -quiet
}

case "$which" in
  ios) archive "generic/platform=iOS" ios ;;
  mac) archive "generic/platform=macOS" mac ;;
  all) archive "generic/platform=iOS" ios; archive "generic/platform=macOS" mac ;;
  *) echo "usage: $0 [ios|mac|all]" >&2; exit 2 ;;
esac
echo "==> Done: build $build uploaded. It shows in TestFlight after App Store Connect finishes processing."
