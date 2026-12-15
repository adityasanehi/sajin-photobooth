# AGENTS.md — rules for anyone (human or agent) working in this repo

Sajin is a native iPad Korean-style photo booth (SwiftUI + UIKit, iPadOS 15+) with a small self-hosted backend.
Read `ARCHITECTURE.md` before writing code. Product brief lives in `docs/BRIEF.md`.

## Hard constraints
- **iPadOS 15.0 deployment target, iPad Air 2 (A8X, 2 GB RAM) is the floor.** Any API newer than iOS 15 needs `if #available` with a fallback. No `NavigationStack`, `Layout`, `ViewThatFits`, `.scrollDisabled`, `Charts`, `@Observable`, `ImageRenderer` without fallback.
- Never hold full-resolution images in SwiftUI state. Use `CapturedPhoto.thumbnailURL` for grids; downsample with ImageIO (`CGImageSourceCreateThumbnailAtIndex`).
- No WebViews, Flutter, RN, Electron. Guest UI is native.
- No third-party Swift packages unless the coordinator agrees. Apple frameworks only.
- Swift 5 language mode. `@MainActor` for UI-facing state.
- Visual direction: Seoul Editorial (see `DESIGN.md`). No glassmorphism, purple gradients, heavy shadows, card soup, generic SaaS look.
- No fake QR codes, placeholder interactions, or simulated camera in production paths. A simulator-only sample-photo feed for screenshots must be behind `#if targetEnvironment(simulator)`.
- No AI attribution anywhere (commits, comments, docs).

## Ownership (parallel work)
Each agent owns its folders. Edit only your own files. If you need a change in `ios/PhotoBooth/App/*` (shared models / `AppModel`) or someone else's module, write the request in `docs/REQUESTS.md` (append, one line, `[from → to] request`) and work around it meanwhile; the coordinator merges contract changes.

| Area | Owner |
|---|---|
| `ios/PhotoBooth/App/` | coordinator |
| `DesignSystem/`, `DESIGN.md`, `docs/design/` | design |
| `GuestExperience/` (Welcome, FrameGallery, PhotoSelect, FinalPreview, Delivery) | guest-ui |
| `CameraEngine/` (incl. `CameraScreen`) | camera |
| `FrameEngine/`, `ImageCompositor/`, `Resources/Frames/`, `Resources/SamplePhotos/` | frames |
| `SessionManager/`, `Networking/`, `LocalStorage/`, `QRDelivery/QRCode.swift`, `Administration/`, `KioskManager/` | platform |
| `TrollStoreExtensions/`, `scripts/`, `DISTRIBUTION.md` | distribution |
| `backend/` | backend |

## Build & test
```sh
cd ios && xcodegen generate          # after adding/removing files (project is generated; never hand-edit .xcodeproj)
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Sajin.xcodeproj -scheme Sajin \
  -destination 'platform=iOS Simulator,name=iPad Air 11-inch (M3)' \
  -derivedDataPath /tmp/pb-dd-<your-name> build CODE_SIGNING_ALLOWED=NO -quiet
```
Use your own `-derivedDataPath`. Other agents edit in parallel: if the build fails in a file you don't own, wait and retry; fix only your own errors.

## Git
Do not commit. The coordinator commits.

## Style
Smallest code that works. No speculative abstractions, no protocols with one implementation. Each non-trivial pure function (geometry, parsing, queue logic) gets one XCTest in `ios/PhotoBoothTests/`.
