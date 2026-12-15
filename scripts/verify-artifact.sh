#!/usr/bin/env bash
# Prints what matters about a built .ipa/.tipa: layout, entitlements, arch, minos.
# Usage: scripts/verify-artifact.sh dist/Sajin-1.0.0.ipa
source "$(dirname "$0")/common.sh"
need ldid "brew install ldid"
ART="$1"; TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
echo "== $(basename "$ART") ($(du -h "$ART" | cut -f1))"
unzip -l "$ART" | awk 'NR<=3 || /Payload\/Sajin.app\/(Sajin|Info.plist|Frames\/$|_CodeSignature\/CodeResources|embedded)/' 
unzip -q "$ART" -d "$TMP"
BIN="$TMP/Payload/Sajin.app/Sajin"
echo "== top-level entries:"; (cd "$TMP" && ls)
echo "== bundle id / version: $(plist "$TMP/Payload/Sajin.app" CFBundleIdentifier) $(plist "$TMP/Payload/Sajin.app" CFBundleShortVersionString) ($(plist "$TMP/Payload/Sajin.app" CFBundleVersion))"
echo "== archs: $(lipo -archs "$BIN")"
echo "== LC_BUILD_VERSION:"; otool -l "$BIN" | grep -A4 LC_BUILD_VERSION | grep -E 'platform|minos|sdk'
echo "== entitlements (ldid -e):"; ldid -e "$BIN" || true
echo "== plugins/extensions: $(ls "$TMP/Payload/Sajin.app/PlugIns" 2>/dev/null || echo none)"
echo "== TrollStore code (AppleSmartBattery/_TrollStore strings): $(strings "$BIN" | grep -cE "AppleSmartBattery|_TrollStore" || true)"
echo "== signature:"; codesign -dv "$BIN" 2>&1 | grep -E "Signature|CodeDirectory|Identifier" || true
