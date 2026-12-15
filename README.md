# Sajin

A native iPad photo booth in the style of Korean four-cut booths. Guests pick a frame, take a sequence of photos, choose their favourites and scan a QR code to download the strip. A small self-hosted backend stores the downloads.

| Welcome | Frames | Preview | Delivery |
|---|---|---|---|
| ![](docs/screenshots/guest-welcome-portrait.png) | ![](docs/screenshots/guest-frames-portrait.png) | ![](docs/screenshots/guest-preview-portrait.png) | ![](docs/screenshots/guest-delivery-portrait.png) |

- SwiftUI + UIKit, iPadOS 15+, runs on an iPad Air 2 and up. Apple frameworks only.
- 22 bundled frame packs; add your own as a folder or a bare PNG with transparent holes ([docs/FRAMES.md](docs/FRAMES.md)).
- Works offline: sessions queue on the iPad and upload when the network returns.
- Kiosk admin behind a PIN: capture settings, frames, delivery, diagnostics.
- Backend: FastAPI + SQLite, Docker Compose, optional Cloudflare Tunnel ([backend/README.md](backend/README.md)).

## Build

```sh
brew install xcodegen
cd ios && xcodegen generate && open Sajin.xcodeproj
```

Install options (Xcode, IPA sideloading, TrollStore) and kiosk setup (Guided Access, Single App Mode) are in [DISTRIBUTION.md](DISTRIBUTION.md). The code layout is in [ARCHITECTURE.md](ARCHITECTURE.md) and the visual direction in [DESIGN.md](DESIGN.md).

## License

GPL-3.0, see [LICENSE](LICENSE).

Third-party material keeps its own license: fonts are under the SIL Open Font License (texts in `tools/frames/fonts/`), and the sample photos are from Pexels under the Pexels License ([docs/design/PHOTO_CREDITS.md](docs/design/PHOTO_CREDITS.md)).
