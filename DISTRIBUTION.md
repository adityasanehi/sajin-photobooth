# Distribution

Sajin ships three ways. All three use the same source tree. Only the TrollStore build compiles `ios/PhotoBooth/TrollStoreExtensions/` (`#if TROLLSTORE`).

| Artifact | Script | Signing | Use it for |
|---|---|---|---|
| Debug app (simulator) | `scripts/build-dev.sh [--run]` | none | development, screenshots |
| `dist/Sajin-<version>.ipa` | `scripts/build-ipa.sh` | ldid fakesign with no entitlements (default), or Xcode signing when `DEVELOPMENT_TEAM` is set | Xcode/Apple-ID/AltStore/SideStore/Sideloadly/ad-hoc/enterprise |
| `dist/Sajin-<version>.tipa` | `scripts/build-tipa.sh` | ldid with `ios/Entitlements/trollstore.plist` | permanent kiosk installs through TrollStore |

`scripts/verify-artifact.sh <file>` prints an artifact's layout, archs, minos, entitlements, signature and whether TrollStore code is present.

## Prerequisites

- macOS with Xcode at `/Applications/Xcode.app`. The scripts export `DEVELOPER_DIR` to it, so `xcode-select` doesn't matter.
- `brew install xcodegen ldid` (verified with ldid 2.1.5_2 from Homebrew, which is the ProcursusTeam fork).
- The scripts run from any checkout path, including paths with spaces. Everything they produce goes to `build/` and `dist/`, which are both gitignored.

### Which ldid?
TrollStore's README says to "fakesign with `ldid -S<entitlements>`". On install, TrollStore re-signs the bundle itself: it uses its own bundled ldid, then applies the CoreTrust bypass. Our ldid only has to embed a correct entitlements blob. Homebrew's 2.1.5 does that: `ldid -e` reads it back and `codesign -dv` accepts the signature (see Verification). opa334/ldid adds manpages, OpenSSL 3, password-protected p12 and an `-arch` flag. None of those matter for fakesigning, so we don't build it from source.

## 1. Xcode development install (free or paid team)

1. `cd ios && xcodegen generate && open Sajin.xcodeproj`.
2. Select the Sajin target, then Signing & Capabilities. Pick your Team. For a **free Apple ID**, also change the bundle id to something unique, e.g. `com.yourname.sajin`. `app.sajin.booth` belongs to whoever registers it first.
3. Plug in the iPad, select it, and press Run. On the iPad, go to Settings → General → VPN & Device Management and trust the developer.
4. A free team's profile expires after **7 days**. A paid team's lasts **1 year**.

Don't commit the team id. `project.yml` keeps `DEVELOPMENT_TEAM: ""`, and `xcodegen generate` resets it.

## 2. IPA

```sh
scripts/build-ipa.sh                                   # unsigned/fakesigned, for re-signing tools
DEVELOPMENT_TEAM=ABCDE12345 scripts/build-ipa.sh       # Xcode-signed, development
DEVELOPMENT_TEAM=ABCDE12345 EXPORT_METHOD=ad-hoc scripts/build-ipa.sh   # or enterprise / app-store
```
The IPA is designed to be re-signed:
- It has a standard `Payload/Sajin.app` layout with a single arm64 executable.
- It has no app extensions, no frameworks to re-sign, no app groups, no iCloud and no push. Free accounts can provision everything it uses.
- The unsigned variant has **no entitlements**. A re-signer adds its own `application-identifier`/team id.
- It isn't built with the `TROLLSTORE` condition. The binary contains none of that code (checked with `strings`, see Verification).
- **Bundle id rewriting is safe.** Nothing in the app depends on `app.sajin.booth`:
  - The Keychain items use only `kSecAttrService`, with no access group.
  - Storage is the app's own container (`AppSupport/`).
  - `Logger` subsystem strings are cosmetic.
  - A re-signed copy with a different id is simply a separate install with its own config, PIN and sessions.

The app has no runtime check for TrollStore. With the IPA build, the TrollStore code isn't compiled at all.

## 3. Sideloading

| Tool | Setup | Re-signing |
|---|---|---|
| **AltStore** (altstore.io) | Install AltServer on a Mac or PC, then use it to install AltStore on the iPad over USB. In AltStore: My Apps → `+` → pick `Sajin-x.y.z.ipa` (AirDrop or Files). | AltStore refreshes in the background over Wi-Fi when AltServer is running on the same network, or you can tap Refresh All. |
| **SideStore** (sidestore.io) | A one-time setup with a computer: install SideStore and generate the pairing file. After that, open the IPA in SideStore, or use `+` in My Apps. | Refreshes on the device through its local VPN/loopback. No computer is needed after setup. |
| **Sideloadly** (sideloadly.io) | Connect the iPad by USB, drop the IPA, enter your Apple ID and start. | It can auto-refresh from the computer if the Sideloadly daemon stays running and the iPad is reachable. |
| Apple-ID / paid / enterprise re-signers (Xcode Organizer, `fastlane resign`, iOS App Signer, MDM) | Re-sign `Sajin-x.y.z.ipa` with your certificate and profile. | Cert/profile lifetime: 1 year for development/ad-hoc. Enterprise lasts until the certificate is revoked. |

After installing, trust the developer profile on the iPad: Settings → General → VPN & Device Management.

**Free Apple ID limits.** Profiles expire after **7 days**. When that happens the app stops launching ("Unable to verify app") until it is refreshed. You can have at most 3 sideloaded apps and 10 App IDs per 7 days. For an **unattended kiosk** this is a real outage risk: if a refresh is missed (AltServer off, Wi-Fi down, SideStore VPN dropped), the booth goes dark on day 8, and Guided Access can't prevent it. For a permanent install, use one of these:
1. **TrollStore** (best on supported firmware, which includes the iPad Air 2 on 15.x). There's no expiry. See §4.
2. A **paid developer account with ad-hoc or development signing**: one year, with the iPad's UDID registered. Put the renewal in a calendar.
3. **Enterprise / MDM** distribution, if the venue's organisation is entitled to it.

**Developer Mode.** On iPadOS **16+**, apps signed with development/free certificates need Settings → Privacy & Security → Developer Mode → On, followed by a reboot. iPadOS **15** (the iPad Air 2 ceiling) has no Developer Mode, so you can skip this step there.

## 4. TrollStore (TIPA)

### Does it apply to this iPad?
TrollStore uses a CoreTrust bug. It supports **iOS 14.0 beta 2 – 16.6.1, 16.7 RC (20H18) and 17.0**. It will never support 16.7.x or 17.0.1+ ([README](https://github.com/opa334/TrollStore)). The install method depends on the chip and the firmware ([ios.cfw.guide/installing-trollstore](https://ios.cfw.guide/installing-trollstore/), read 2026-12-15):

| Firmware | iPad Air 2 (A8X, arm64) | A9–A11 iPads | A12+ |
|---|---|---|---|
| 15.0 – 15.5 beta 4 | TrollHelperOTA | TrollHelperOTA | TrollHelperOTA |
| 15.5 / 15.6b4 – 15.6.1 | TrollInstallerMDC | TrollInstallerX | TrollHelperOTA |
| 15.7 – 15.7.1 | TrollInstallerMDC | TrollInstallerX | TrollInstallerX |
| **15.7.2 – 15.8.6** | **TrollMisaka** | TrollInstallerX | TrollInstallerX |
| **15.8.7 – 15.8.8** | **TrollRestore** | TrollRestore | n/a |

TrollInstallerX supports A8(X) iPads only on 14.0 – 15.1.1, so it isn't an option for an iPad Air 2 on 15.8.x.
- **TrollMisaka** (15.7.2 – 15.8.6): you sideload it once with a free Apple ID (via PlumeImpactor). You add its keyboard, inject the helper from Spotlight, and it installs TrollStore. Then in TrollStore, go to Settings → Install Persistence Helper → Tips.
- **TrollRestore** (15.8.7 – 15.8.8): run it from a computer. It restores a modified backup that replaces Tips with the TrollStore helper. Find My must be off while it runs. Afterwards, open Tips and tap Install TrollStore.

### Persistence helper
TrollStore can only register apps as "System" apps. When iOS rebuilds its icon cache, every TrollStore app (including TrollStore itself) reverts to "User" and **stops launching**. This can happen after some reboots or restores. The persistence helper, installed into a system app such as Tips, re-registers them: open Tips → Refresh App Registrations. **Install it on every kiosk.** If the booth fails to launch after a reboot, try this first.

### Install / update Sajin
1. `scripts/build-tipa.sh` produces `dist/Sajin-<version>.tipa`.
2. Get it onto the iPad (AirDrop, Files or a web server) and choose Open in TrollStore → Install. Or, from Safari: `apple-magnifier://install?url=https://<host>/Sajin-x.y.z.tipa`. TrollStore 1.3+ hijacks the `apple-magnifier` scheme. On devices without TrollStore it just opens Magnifier.
3. **Update:** in `ios/project.yml`, bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, rebuild, and open the new `.tipa`. TrollStore replaces the bundle in place and terminates the running app, but keeps its data container, so config, sessions and the upload queue survive.
4. TrollStore refuses (error 171) to overwrite an app with the same bundle id that **wasn't** installed by TrollStore. If a sideloaded `app.sajin.booth` is installed, delete it first. That deletes its local data, so let the upload queue drain first.
5. A TrollStore app can be removed only from TrollStore's Apps tab.

### Entitlements

TrollStore keeps the entitlements on our binary **verbatim**. It falls back to `TROLLTROLL.*` defaults only when the binary has none (`RootHelper/main.m`). So any custom set must restate the identity keys itself.

| Entitlement | IPA | TIPA | Why |
|---|---|---|---|
| `application-identifier` = `TROLLTROLL.app.sajin.booth` | no (re-signer adds) | yes | Keychain (admin PIN, device key) fails with `errSecMissingEntitlement` without it. |
| `com.apple.developer.team-identifier` = `TROLLTROLL` | no | yes | Matches the Xcode-style set TrollStore uses as its fallback. |
| `keychain-access-groups` = [`TROLLTROLL.app.sajin.booth`] | no | yes | Default Keychain access group. |
| `com.apple.private.security.no-sandbox` | no | yes | Lets the app read the IOKit `AppleSmartBattery` registry (battery temperature/cycles/wear). It keeps the app's data container: TrollStore sets `container-required` only when neither no-sandbox nor no-container is set, and the README recommends this key for keeping a container. **Unverified on device.** If it causes trouble, delete the key and rebuild. The battery feature then returns nil, and nothing else depends on it. |
| `platform-application` | no | **no** | Tightens other sandbox paths and needs per-IOKit-class exceptions. Nothing we do needs it. |
| `com.apple.private.persona-mgmt` (root helpers) | no | **no** | Only useful for spawning root binaries. Nothing we ship needs root. |
| `com.apple.private.cs.debugger`, `dynamic-codesigning`, `com.apple.private.skip-library-validation` | no | **never** | Banned on iOS 15 A12+ (crash at launch) per the README. |
| `get-task-allow`, `task_for_pid-allow` | no | no | They would force Developer Mode on 16+ and serve no purpose. |

### What TrollStore can and cannot do for the kiosk

The README says TrollStore **cannot** platformize a process, spawn a launch daemon, or inject into system processes. So nothing it installs runs after Sajin itself has been killed.

| Brief item | Public API (all builds) | With TrollStore | Status |
|---|---|---|---|
| Stronger kiosk restrictions | **Guided Access** (Settings → Accessibility; triple-click locks the app, can disable the hardware buttons and touch areas, and has a time limit). **Autonomous Single App Mode** / **Single App Mode** on supervised devices (see §6). `preferredScreenEdgesDeferringSystemGestures`, hidden status bar and home indicator (already in `KioskHostingController`). | None found. Blocking Home/Control Center would need SpringBoard injection, which is impossible per the README. | Public path verified in the code. No TrollStore feature. |
| Automatic relaunch after termination | Single App Mode (supervised) relaunches the locked app after a crash or reboot, per Apple Configurator docs. Guided Access's behaviour after a crash is **unverified**. | No launch daemons. A child spawned with `posix_spawn` would be killed or orphaned along with the app, and SpringBoardServices launch entitlements are unverified on 15. | **Not achievable** with TrollStore as far as verified. Use supervision + Single App Mode. |
| Brightness management | `UIScreen.main.brightness` while foreground. KioskManager already sets it, and CameraScreen boosts it for the selfie flash. | Nothing needed. | Public, done by platform/camera. |
| Scheduled display operation | Re-enable `isIdleTimerDisabled = false` off-hours so auto-lock sleeps the screen, or dim to minimum with a black overlay. Waking needs a touch or button, because no public API turns the display on. | Private backlight/lock SPIs (BackBoardServices/SpringBoardServices) exist, but their entitlements and behaviour on 15.8 are **unverified**. | Public dimming/auto-lock is feasible (a KioskManager feature, not implemented here). TrollStore wake/sleep not implemented. |
| Device health monitoring | `UIDevice` battery level and state, `ProcessInfo.thermalState`, free disk (`volumeAvailableCapacityForImportantUsage`), `os_proc_available_memory`. | **Battery temperature, cycle count, capacity vs design, external power**, read from IOKit `AppleSmartBattery`. This matters for an iPad on a charger 24/7 (heat, swelling). | **Implemented** (`TrollStoreSupport.batteryHealth()`). The parser is unit-tested and the IOKit call path is smoke-tested on the simulator. **Untested on device and off by default.** |
| Recovery after termination | Session manifests and the persistent upload queue (ARCHITECTURE.md) resume on next launch. Single App Mode relaunches. | No extra mechanism. | Public. |

## 5. Guided Access setup (any install type)

1. Turn it on: Settings → Accessibility → Guided Access → On.
2. Passcode Settings → Set Guided Access Passcode. Use a different code from the admin PIN. Turn off Face ID/Touch ID unlock if staff shouldn't be able to bypass it with a finger.
3. Set **Time Limits** → Sound/Speak off. Set **Display Auto-Lock** → Never. Sajin also disables the idle timer, but Guided Access has its own setting.
4. Open Sajin and triple-click the Home button (Air 2) or the top button. Under Options:
   - turn **Sleep/Wake Button** off;
   - turn **Volume Buttons** off;
   - leave **Touch** on;
   - leave **Motion** on so rotation works;
   - Keyboards off, **Time Limit** off.

   Tap Start.
5. To exit, triple-click and enter the passcode. Sajin's hidden admin entry (long-press top-right, 3 s, then PIN) works inside Guided Access.
6. Sajin shows Guided Access status in admin. KioskManager observes `UIAccessibility.isGuidedAccessEnabled`.

Also:
- Turn on Settings → Display & Brightness → Auto-Lock → Never.
- Turn off notifications (Focus / Do Not Disturb).
- Disable automatic updates. The iPad Air 2 is capped at 15.x, and a 15.8.x patch could push it outside a TrollStore range.
- Keep it plugged in.

## 6. Single App Mode (supervised devices)

- Supervision requires **Apple Configurator** on a Mac: Prepare → Supervise. This **erases** the iPad. Alternatively, enroll it through Apple Business Manager with an MDM.
- **Single App Mode** (Configurator: Actions → Advanced → Start Single App Mode, or an MDM "App Lock" payload) locks the iPad to Sajin. It survives reboots and relaunches the app after a crash. Nobody on site can exit without the Mac or the MDM. This is the strongest restriction available.
- **Autonomous Single App Mode** lets an app enter and exit lock itself through `UIAccessibility.requestGuidedAccessSession(enabled:)`. It works only on supervised devices whose MDM profile allowlists the bundle id. Sajin doesn't call it today. It could be added to KioskManager if a venue uses MDM.
- Supervision combines with any install type. TrollStore apps are supported too, but App Lock needs the bundle id, so keep `app.sajin.booth`.

## 7. Verification

All of the following was run on 2026-12-15 (Xcode, SDK 27.2) from a fresh copy of the tree at a path containing spaces. See `docs/handoff/distribution.md` for the exact commands.

```
== Sajin-1.0.0.ipa (7.1M)
Archive:  dist/Sajin-1.0.0.ipa
  Length      Date    Time    Name
---------  ---------- -----   ----
  1170672  12-15-2026 19:10   Payload/Sajin.app/Sajin
        0  12-15-2026 19:09   Payload/Sajin.app/Frames/
     1649  12-15-2026 19:09   Payload/Sajin.app/Info.plist
== top-level entries:
Payload
== bundle id / version: app.sajin.booth 1.0.0 (1)
== archs: arm64
== LC_BUILD_VERSION:
 platform 2
    minos 15.0
      sdk 27.2
== entitlements (ldid -e):
== plugins/extensions: none
== TrollStore code (AppleSmartBattery/_TrollStore strings): 0
== signature:
Identifier=Sajin
CodeDirectory v=20400 size=9214 flags=0x0(none) hashes=283+2 location=embedded
TeamIdentifier=not set

== Sajin-1.0.0.tipa (7.1M)
Archive:  dist/Sajin-1.0.0.tipa
  Length      Date    Time    Name
---------  ---------- -----   ----
  1171680  12-15-2026 19:10   Payload/Sajin.app/Sajin
        0  12-15-2026 19:10   Payload/Sajin.app/Frames/
     1649  12-15-2026 19:10   Payload/Sajin.app/Info.plist
== top-level entries:
Payload
== bundle id / version: app.sajin.booth 1.0.0 (1)
== archs: arm64
== LC_BUILD_VERSION:
 platform 2
    minos 15.0
      sdk 27.2
== entitlements (ldid -e):
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>application-identifier</key>
	<string>TROLLTROLL.app.sajin.booth</string>
	<key>com.apple.developer.team-identifier</key>
	<string>TROLLTROLL</string>
	<key>keychain-access-groups</key>
	<array>
		<string>TROLLTROLL.app.sajin.booth</string>
	</array>
	<key>com.apple.private.security.no-sandbox</key>
	<true/>
</dict>
</plist>
== plugins/extensions: none
== TrollStore code (AppleSmartBattery/_TrollStore strings): 0
== signature:
Identifier=Sajin
CodeDirectory v=20400 size=9374 flags=0x0(none) hashes=283+7 location=embedded
TeamIdentifier=not set

== unzip -l Sajin-1.0.0.ipa (top of bundle)
    71592  12-15-2026 19:09   Payload/Sajin.app/InstrumentSerif-Italic.ttf
  1170672  12-15-2026 19:10   Payload/Sajin.app/Sajin
     4405  12-15-2026 19:09   Payload/Sajin.app/InstrumentSerif-OFL.txt
        0  12-15-2026 19:09   Payload/Sajin.app/Frames/
    50360  12-15-2026 19:09   Payload/Sajin.app/DMMono-Medium.ttf
     4484  12-15-2026 19:09   Payload/Sajin.app/DMMono-OFL.txt
    18152  12-15-2026 19:09   Payload/Sajin.app/Assets.car
     1649  12-15-2026 19:09   Payload/Sajin.app/Info.plist
        0  12-15-2026 19:09   Payload/Sajin.app/SamplePhotos/
        8  12-15-2026 19:09   Payload/Sajin.app/PkgInfo
```

TrollStore module tests (`SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) TROLLSTORE'`, shared simulator):

```
Test Case '-[SajinTests.TrollStoreSupportTests testBatteryHealthParsesRegistryProperties]' passed (0.002 seconds).
batteryHealth on simulator: Optional(Sajin.BatteryHealth(temperatureCelsius: nil, cycleCount: Optional(538), capacityPercent: nil, externalPower: Optional(false)))
Test Case '-[SajinTests.TrollStoreSupportTests testFailsSoft]' passed (0.005 seconds).
** TEST SUCCEEDED **
```

The smoke test hit the host Mac's real `AppleSmartBattery` through the simulator, which proves the `dlsym`/calling-convention path end to end. It returned 538 cycles and on-battery, matching `pmset`. The Mac exposes different temperature/capacity keys, so those came back nil there. The iPad keys are the standard `AppleSmartBattery` ones, but they are unverified.

The TIPA binary has no `AppleSmartBattery` string yet. Nothing calls `TrollStoreSupport`, so the Release build dead-strips it. The strings appear once platform calls `batteryHealth()` under `#if TROLLSTORE` (see the request in `docs/REQUESTS.md`).

## 8. Risks

- **No device testing.** Every artifact was inspected statically and built for the simulator. Neither the IPA nor the TIPA has run on an iPad Air 2. Before relying on a build, install both on the actual hardware and check: launch, camera permission, Keychain PIN save/restore, upload, and TIPA battery readout.
- **Firmware drift.** An OTA update to a 15.8.x outside the table above, or to an unsupported range, can make TrollStore uninstallable. Disable updates on the kiosk.
- **Icon-cache reload** turns TrollStore apps into "User" apps that won't launch. Fix: install the persistence helper. Unattended recovery isn't possible.
- **no-sandbox** is unverified on device. Removing it is a one-line change, and the app doesn't depend on it.
- **Free-account sideloading** expires after 7 days, which isn't suitable for unattended use (§3).
- **Bundle id collision.** A sideloaded copy and a TrollStore copy can't coexist under the same id, and switching from one to the other loses local data.
