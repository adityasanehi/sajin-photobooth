#!/usr/bin/env bash
# Release IPA for iphoneos -> dist/Sajin-<version>.ipa
#
# No TrollStore code, no entitlements file: a plain app that AltStore, SideStore,
# Sideloadly or any Apple-ID/enterprise re-signer can re-sign and re-bundle-id.
#
# Signed:   DEVELOPMENT_TEAM=ABCDE12345 [EXPORT_METHOD=development|ad-hoc|enterprise|app-store] scripts/build-ipa.sh
#           (Xcode must be logged into that team; uses automatic signing + -allowProvisioningUpdates.)
# Unsigned: scripts/build-ipa.sh   (fakesigned with ldid, no entitlements; for sideloading tools)
source "$(dirname "$0")/common.sh"
generate

if [[ -n "${DEVELOPMENT_TEAM:-}" ]]; then
  ARCHIVE="$BUILD/ipa-signed.xcarchive"
  rm -rf "$ARCHIVE"
  xcodebuild -project "$IOS/Sajin.xcodeproj" -scheme Sajin -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$BUILD/dd-ipa-signed" \
    -archivePath "$ARCHIVE" -allowProvisioningUpdates archive \
    DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" CODE_SIGN_STYLE=Automatic -quiet
  OPTS="$BUILD/ExportOptions.plist"
  cat > "$OPTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>${EXPORT_METHOD:-development}</string>
  <key>teamID</key><string>$DEVELOPMENT_TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>compileBitcode</key><false/>
</dict></plist>
PLIST
  EXPORT="$BUILD/ipa-export"
  rm -rf "$EXPORT"
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
    -exportOptionsPlist "$OPTS" -allowProvisioningUpdates -quiet
  APP="$ARCHIVE/Products/Applications/Sajin.app"
  OUT="$DIST/Sajin-$(plist "$APP" CFBundleShortVersionString).ipa"
  mkdir -p "$DIST"; mv -f "$EXPORT"/*.ipa "$OUT"
else
  need ldid "brew install ldid"
  APP="$(archive_unsigned ipa)"
  # Fakesign without entitlements so the Mach-O carries a valid ad-hoc signature;
  # re-signers replace it with their own certificate and profile.
  ldid -S "$APP/Sajin"
  OUT="$DIST/Sajin-$(plist "$APP" CFBundleShortVersionString).ipa"
  package "$APP" "$OUT"
fi
echo "ipa: $OUT"
