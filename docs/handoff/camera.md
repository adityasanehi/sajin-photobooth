# Handoff — camera

Owner files: `ios/PhotoBooth/CameraEngine/{CameraController,CameraPreview,CameraScreen}.swift`,
tests `ios/PhotoBoothTests/{CaptureWriterTests,CameraFlowTests}.swift`.

## What's built

**CameraController** (`CameraController.shared`, `@MainActor ObservableObject`)
- One `AVCaptureSession` + `AVCapturePhotoOutput`, configured and started on a private serial queue. `.photo` preset, high-res capture on.
- `start(position:)` / `stop()` are reference counted, so the guest screen and admin preview can overlap safely. `retry(position:)` re-checks permission and swaps the camera when the position changes.
- `status`: `idle | starting | running | interrupted | denied | unavailable | failed`. Permission is requested on first use. If permission is denied or no camera exists, the status is set and nothing crashes.
- Recovery: `WasInterrupted` → `.interrupted`. `InterruptionEnded` → restart. `RuntimeError` → restart after 1 s. `DidStartRunning` → `.running`.
- Rotation: the photo connection's `videoOrientation` is set from the scene's interface orientation at each capture.
- `capture(index:into:config:)` → `CapturedPhoto`. It writes `capture-NN.jpg` (long edge ≤ `captureMaxDimension`, quality `jpegQuality`, front camera mirrored as the guest saw it) and `capture-NN-thumb.jpg` (600 px) into `session.folder`.
  - Encoding uses ImageIO only (`CaptureWriter`), runs on a detached task inside an `autoreleasepool`, and never makes a full-res `UIImage`.
  - Mirroring is a deterministic CGContext flip after EXIF-upright downsampling. It doesn't depend on `isVideoMirrored` + orientation interplay.
- Shutter sound: `AVCapturePhotoOutput` plays the system shutter itself. `shutterSound = false` can only silence it on iOS 18+ where `isShutterSoundSuppressionSupported`, and never in regions that require the sound (KR/JP). On iOS 15–17 the sound always plays.

**CameraLivePreview(position:)** in `CameraPreview.swift`: the reusable preview. It starts the shared camera on appear and stops it on disappear. It wraps `AVCaptureVideoPreviewLayer` with aspect-fill, mirrored automatically for the front camera, and its orientation follows the interface (including 180° flips, via the device-orientation notification). Admin › Test camera already embeds it (`AdminConsole.swift:558`).

**CameraScreen** (screen 03), on the `Palette.night` darkroom surface:
- Header: "SHOT 0N — 촬영", a tick row (done = ivory, current = safelight red), "0N / 06", and an underlined **Start over** button → `app.reset()`.
- Big viewfinder. The countdown numeral sits bottom-left (up to 320 pt), and the last "1" is in accent red. It punches in from 1.25× with `Motion.tick`; with Reduce Motion it crossfades.
- Capture moment: if `screenFlash` is on, a full-screen white flash plus screen brightness 1.0 with a 0.3 s exposure settle (brightness is restored afterwards and on disappear). A leaf-shutter dip to black with a 0.985 scale (no scale under Reduce Motion). Rigid haptic.
- After each shot, a ~1.1 s review of the photo (1400 px downsample, not full res), then the next shot. The footer shows a serif caption ("Get ready." / "Look at the camera." / "Nice. Next one.") and the `FilmEdge` number.
- `app.touch()` on every countdown tick and after every shot. While the camera is interrupted the sequence pauses and does **not** touch, so a dead camera still idles out to welcome.
- Each capture is retried up to 3× (waiting for the camera in between). If it still fails, the screen shows the designed problem state.
- At the end it calls `app.capturesFinished(photos)`.
- `CameraProblemView` covers denied, unavailable and failed. It has a guest line, a mono STAFF instruction, **Try again** (restarts the sequence) and **Start over**.

**USB camera (Canon EOS)**: `TetheredCamera.swift`
- When a Canon EOS is connected (Lightning to USB adapter), it replaces the iPad camera for both the preview and the shot. No setting is needed: plugging it in or out mid-session switches source.
  - `CameraController.usingTether` gates this.
  - `CameraLivePreview` shows the camera's live view, mirrored.
  - `capture()` takes the camera's JPEG. It is mirrored like the front camera, then goes through the same `CaptureWriter`.
- Everything goes over ImageCaptureCore `requestSendPTPCommand`, because `requestTakePicture` doesn't exist on iOS.
  - Setup: `SetRemoteMode(1)`, `SetEventMode(1)`.
  - Live view: `0xD1B0 EVFOutputDevice = 2`, then a loop of `GetViewFinderData 0x9153`.
  - Shot (libgphoto2 order): half press `RemoteReleaseOn(1)` at countdown start via `prepareShot()`, then full press `RemoteReleaseOn(2)`, `Off(2)`, `Off(1)`. It then waits up to 15 s for a JPEG `ObjectAddedEx 0xC181` and downloads it with `GetObject 0x1009`.
- The photo also stays on the camera's card.
- Measured on an EOS 60D with an iPad Air 2:
  - Live view: about 15 fps at 1056×704.
  - With MF: the photo is on the card 2.1 s after the full press, and the 6 MB download takes 0.4 s.
  - Live-view AF in Live mode: 7.5 s half press plus 4 s full press. Use MF, or Quick mode AF.
- The first connection waits while ImageCaptureCore catalogues the card: about 55 s for 790 files, instant once cached. Admin › Diagnostics shows "reading card…" during that wait.
- `PTPTests` covers container building and parsing.
- Admin › Diagnostics › Camera shows the USB camera status.

**Simulator**: only behind `#if targetEnvironment(simulator)`. The feed cycles through `Resources/SamplePhotos/*` (a generated gradient if that folder is empty), and captures go through the same `CaptureWriter` pipeline. Device builds never compile this path.

## Verification
- Build is clean (no warnings in CameraEngine) on `iPad Air 11-inch (M3)`, iOS 15 target. No iOS 16+ APIs without a guard.
- `CaptureWriterTests`: a 4000×3000 source becomes 2048×1536 plus a 600 px thumb, and is mirrored. **Passed.** The same pipeline was also checked with a standalone macOS script.
- `CameraFlowTests.testFullCaptureSequence` (opt-in: `TEST_RUNNER_SAJIN_CAMERA_DEMO=1`): drives the real app with `start()` → `choose()` → camera → `.select`. It asserts the photos and files exist with the right names and sizes, and takes in-app window snapshots (`TEST_RUNNER_SAJIN_SHOTS_DIR=<dir>`). It uses a short run (3 shots, 2 s countdown) and restores the config afterwards, because other agents relaunching the shared simulator SIGKILLed longer runs. **Passed.**
- `testRenderProblemStates` renders the problem screens to PNG.
- Screenshots (in-app window snapshots, simulator sample feed):
  - `camera-countdown-landscape.png`, `camera-countdown-portrait.png`: the same build in both orientations (the shared simulator was rotated between runs, so rotation was exercised live).
  - `camera-review-portrait.png`: the post-shot review.
  - `camera-problem-denied.png`, `camera-problem-failed.png`
- After the final layout fix (aspect-fill images moved into overlays so the viewfinder can't overflow and push the footer off screen), later full runs were SIGKILLed by other agents relaunching the same bundle id on the shared simulator. The countdown, review and problem screenshots above come from that final layout; the full-sequence assertion pass is from the run just before the fix, which changed layout only.
- Not captured: the white flash frame itself (it lasts about 0.3 s).

## Known gaps
- **No real-hardware testing yet (no iPad attached).** Still unverified on device:
  - the permission prompt flow
  - front-camera mirror orientation in all four interface orientations
  - interruption recovery (Split View/Slide Over, phone calls on cellular iPads, Control Center camera use)
  - Air 2 timing: session start is ~1 s; capture + encode of 1.2 MP should be well under the 1.1 s review
  - whether the white flash + brightness 1.0 gives enough exposure lift
- Uses deprecated-but-working `videoOrientation` / `isHighResolutionCaptureEnabled` because the iOS 15 floor rules out the newer replacements; neither emits warnings in this build.
- Camera warm-up (~1 s) happens when screen 03 appears; the screen shows "Waking the camera…". It could be pre-warmed by calling `CameraController.shared.start/stop` around the frame gallery, but that wasn't needed.
- Local `Label`/`QuietButton`/`SolidButton` styles live in `CameraScreen.swift` because the design agent removed the shared ones mid-build. Swap them for DesignSystem components once those settle.

## For the coordinator
- No `App/` changes are needed. The camera uses only `app.config`, `app.session.folder`, `app.touch()`, `app.capturesFinished(_:)` and `app.reset()`.
- `NSCameraUsageDescription` is already in Info.plist.
