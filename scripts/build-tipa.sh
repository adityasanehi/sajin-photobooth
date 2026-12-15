#!/usr/bin/env bash
# TrollStore build -> dist/Sajin-<version>.tipa
#
# Compiles with the TROLLSTORE condition (enables ios/PhotoBooth/TrollStoreExtensions)
# and fakesigns with ios/Entitlements/trollstore.plist. TrollStore keeps those
# entitlements when it re-signs on install. Not installable by normal sideloading.
#
# Updating an installed copy: bump CURRENT_PROJECT_VERSION (and MARKETING_VERSION)
# in ios/project.yml, rebuild, open the new .tipa in TrollStore.
source "$(dirname "$0")/common.sh"
need ldid "brew install ldid"
ENTS="$IOS/Entitlements/trollstore.plist"
plutil -lint -s "$ENTS"

generate
APP="$(archive_unsigned tipa 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TROLLSTORE')"
ldid -S"$ENTS" -Iapp.sajin.booth "$APP/Sajin"
OUT="$DIST/Sajin-$(plist "$APP" CFBundleShortVersionString).tipa"
package "$APP" "$OUT"
echo "tipa: $OUT"
