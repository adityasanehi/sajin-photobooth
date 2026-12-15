# Handoff: distribution

## Built
- `scripts/common.sh`: shared setup (DEVELOPER_DIR, xcodegen, unsigned archive, Payload zip).
- `scripts/build-dev.sh [--run] [sim]`: Debug simulator build. `--run` installs and launches on the shared "iPad Air 11-inch (M3)".
- `scripts/build-ipa.sh`: Release IPA for iphoneos.
  - Default: unsigned archive, ldid-fakesigned with **no entitlements**. Re-signable by AltStore, SideStore, Sideloadly, Apple-ID, ad-hoc or enterprise tools.
  - With `DEVELOPMENT_TEAM` (+ `EXPORT_METHOD`): Xcode automatic signing and export.
  - The IPA never contains TrollStore code or entitlements.
- `scripts/build-tipa.sh`: Release build with `SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) TROLLSTORE'`, signed with `ldid -S ios/Entitlements/trollstore.plist`, produces `.tipa`.
- `scripts/verify-artifact.sh <ipa|tipa>`: prints layout, bundle id/version, archs, LC_BUILD_VERSION, `ldid -e`, extensions, TrollStore strings and signature.
- `ios/Entitlements/trollstore.plist`:
  - TROLLTROLL identity keys: needed because TrollStore uses the binary's entitlements verbatim, so without them the Keychain breaks.
  - `com.apple.private.security.no-sandbox`.
- `ios/PhotoBooth/TrollStoreExtensions/TrollStoreSupport.swift`: the whole file is inside `#if TROLLSTORE`.
  - `isInstalledViaTrollStore`: checks for the `_TrollStore` marker, verified in the TrollStore source.
  - `batteryHealthEnabled`: UserDefaults flag, **off by default**.
  - `batteryHealth()`: reads IOKit AppleSmartBattery (temperature, cycles, capacity vs design, external power) through dlsym and fails soft to nil.
- `ios/PhotoBoothTests/TrollStoreSupportTests.swift`: compiled only in TROLLSTORE test builds.
- `DISTRIBUTION.md`: all install paths, the TrollStore research and capability table, the entitlement table, Guided Access / Single App Mode steps, verification evidence and risks.

## Verified
- Both builds ran from a fresh rsync copy at a path with spaces (`…/clean checkout/Sajin`, no xcodeproj/build/dist).
- IPA:
  - `Payload/Sajin.app`, arm64 only, minos 15.0.
  - Empty entitlements, no PlugIns.
  - 0 TrollStore strings.
  - Valid ad-hoc CodeDirectory.
- TIPA: same layout, arm64, minos 15.0. Its entitlements are dumped in DISTRIBUTION.md §7.
- `build-dev.sh --run` built, installed and launched on the shared simulator (Simulator.app is absent in this Xcode, so it runs headless).
- TROLLSTORE tests pass on the shared simulator: 2/2.
  - The parser test passes.
  - The fail-soft test ran the real IOKit path and read the host Mac's battery (538 cycles, on battery).
- Research sources:
  - TrollStore README and RootHelper/main.m (entitlement fallback, container logic, update marker / error 171).
  - ios.cfw.guide method table: iPad Air 2 on 15.7.2–15.8.6 → TrollMisaka; on 15.8.7–15.8.8 → TrollRestore.

## Known gaps
- **Nothing has run on a real iPad.** IPA sideload, TIPA install, `no-sandbox` behaviour and the iPad AppleSmartBattery keys are all unverified.
- The TIPA binary currently dead-strips TrollStoreSupport because nothing calls it yet. That's expected until platform wires it in.
- Not implemented, because there's no verified mechanism (reasons in the DISTRIBUTION.md table):
  - TrollStore auto-relaunch;
  - display wake/sleep scheduling;
  - stronger restrictions.
- Public-API alternatives exist: off-hours dimming/auto-lock in KioskManager, and Single App Mode for relaunch.
- Signed IPA path (`DEVELOPMENT_TEAM=…`): written, but not run, because no team is configured on this Mac.

## Coordinator, please merge / note
- `docs/REQUESTS.md` [distribution → platform]: TIPA-only admin toggle and diagnostics for `TrollStoreSupport`.
- Version bumps for TrollStore updates go in `ios/project.yml` (`MARKETING_VERSION`, `CURRENT_PROJECT_VERSION`). Artifact names come from the built Info.plist.
- `Resources/SamplePhotos/` (12 JPEGs) ships in Release IPA/TIPA bundles; project.yml adds it for every config. If it's simulator-only, exclude it from Release in project.yml (your file).
- Untracked files to commit:
  - `scripts/`
  - `ios/Entitlements/`
  - `DISTRIBUTION.md`
  - `ios/PhotoBooth/TrollStoreExtensions/TrollStoreSupport.swift`
  - `ios/PhotoBoothTests/TrollStoreSupportTests.swift`
