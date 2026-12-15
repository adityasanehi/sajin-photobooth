# shellcheck shell=bash disable=SC2034
# Shared setup for build scripts. Sourced, not executed.
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
IOS="$ROOT/ios"
DIST="$ROOT/dist"
BUILD="$ROOT/build"

need() { command -v "$1" >/dev/null || { echo "error: '$1' not found. $2" >&2; exit 1; }; }
need xcodegen "brew install xcodegen"

generate() { (cd "$IOS" && xcodegen generate --quiet); }

# Reads a key from a built app's Info.plist.
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist"; }

# Zips <app> as Payload/<name>.app into <out> (works for .ipa and .tipa).
package() {
  local app="$1" out="$2" stage
  stage="$(mktemp -d)"
  mkdir -p "$stage/Payload" "$(dirname "$out")"
  ditto "$app" "$stage/Payload/$(basename "$app")"
  rm -f "$out"
  (cd "$stage" && zip -qry -X "$out" Payload)
  rm -rf "$stage"
}

# Unsigned Release archive for iphoneos; prints the .app path. Extra args go to xcodebuild.
archive_unsigned() {
  local name="$1"; shift
  local archive="$BUILD/$name.xcarchive"
  rm -rf "$archive"
  xcodebuild -project "$IOS/Sajin.xcodeproj" -scheme Sajin -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$BUILD/dd-$name" \
    -archivePath "$archive" archive \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" "$@" -quiet >&2
  echo "$archive/Products/Applications/Sajin.app"
}
