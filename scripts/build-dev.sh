#!/usr/bin/env bash
# Debug simulator build. Usage: scripts/build-dev.sh [--run] [simulator name]
#   --run  boots the simulator, installs and launches Sajin.
# Default simulator: "iPad Air 11-inch (M3)" (override with SIM env or 2nd arg).
source "$(dirname "$0")/common.sh"
RUN=0; [[ "${1:-}" == "--run" ]] && { RUN=1; shift; }
SIM="${1:-${SIM:-iPad Air 11-inch (M3)}}"

generate
xcodebuild -project "$IOS/Sajin.xcodeproj" -scheme Sajin -configuration Debug \
  -destination "platform=iOS Simulator,name=$SIM" -derivedDataPath "$BUILD/dd-dev" \
  build CODE_SIGNING_ALLOWED=NO -quiet
APP="$BUILD/dd-dev/Build/Products/Debug-iphonesimulator/Sajin.app"
echo "built: $APP"

if (( RUN )); then
  xcrun simctl boot "$SIM" 2>/dev/null || true
  open -b com.apple.iphonesimulator 2>/dev/null || echo "note: Simulator.app not found; launching headless"
  xcrun simctl install "$SIM" "$APP"
  xcrun simctl launch "$SIM" "$(plist "$APP" CFBundleIdentifier)"
fi
