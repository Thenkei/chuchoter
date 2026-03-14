# Chuchoter

Local macOS menu bar transcription app backed by `whisper.cpp`.

## Current repository shape

- `Packages/whisper.cpp` is vendored and pinned at commit `30c5194c9691e4e9a98b3dea9f19727397d3f46e`
- The app is implemented as a Swift Package so the source tree stays reviewable in Git
- The actual `whisper` binary dependency is consumed as a local Swift package wrapping the upstream `whisper.xcframework`

That split is deliberate. Re-implementing `ggml` build logic directly in SwiftPM would turn dependency management into permanent maintenance debt.

## Prerequisites

1. Install full Xcode 15 or newer.
2. Point the active developer directory at Xcode:

```bash
sudo xcode-select -switch /Applications/Xcode.app/Contents/Developer
```

3. Build the local `whisper.xcframework`:

```bash
./scripts/build_whisper_xcframework.sh
```

The wrapper intentionally builds a macOS-only `whisper.xcframework`. iOS, tvOS, and visionOS slices are unnecessary for the current app target and only increase build fragility.

4. Regenerate app visuals after changing the source SVG:

```bash
./scripts/generate_app_assets.sh
```

The app icon, menu bar icon, and recording HUD are all derived from `Sources/ChuchoterApp/Resources/icon.svg`.

5. Build or run the app package:

```bash
swift build
swift run Chuchoter
```

6. Package a shareable macOS app bundle:

```bash
./scripts/package_app.sh
```

That emits a Release `.app` bundle plus a zip in `dist/`.

Distribution modes:

- Default `SIGNING_MODE=adhoc` gives you a locally installable bundle and a zip you can share for manual install.
- `SIGNING_MODE=developer-id` plus `DEVELOPER_ID_APPLICATION="Developer ID Application: ..."` signs for external distribution.
- Add `NOTARYTOOL_PROFILE=<keychain-profile>` to notarize and staple the app before the final zip is produced.

Example:

```bash
SIGNING_MODE=developer-id \
DEVELOPER_ID_APPLICATION="Developer ID Application: Example Corp (TEAMID1234)" \
NOTARYTOOL_PROFILE=chuchoter-notary \
./scripts/package_app.sh
```

## What is implemented

- Vendored `whisper.cpp` dependency with a locked commit
- `WhisperBridge` actor that isolates the C API and reuses a single context
- `AudioCapture` pipeline using `AVAudioEngine` plus `AVAudioConverter` to 16 kHz mono float32
- Energy gate, chunk accumulation, transcript history, settings persistence
- Menu bar UI, onboarding/download flow, global push-to-talk hotkey, clipboard injection, HUD feedback
- Shared SVG-derived visual pipeline for app icon, menu bar icon, and recording HUD
- Graceful fallback when the local `whisper.xcframework` has not been built yet

## Current validation gap

This machine currently has Command Line Tools selected instead of full Xcode, so the repository can be scaffolded and the Swift sources can be checked, but the upstream Apple framework build step cannot be verified until `xcode-select` points at the full Xcode bundle.
