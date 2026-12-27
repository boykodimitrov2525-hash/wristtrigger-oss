# Changelog

## Unreleased

- Added an offline Mac camera demo with ISO readback, simulated shutter and busy response. Run `swift run --package-path Examples/Consumer CameraDemo` from the checkout.
- Fixed camera status when a battery grip returns an invalid slot or a value outside 0–100%. The watch now shows the lowest valid charge, or a dash if no reading is available.

## 1.3.0-beta.1 (build 37) · 27 December 2026

Control a Canon camera from Apple Watch or use [TriggerKit](Docs/TriggerKit.md) in a Swift app. This beta ships as source. [Build the watch app](README.md#build-the-watch-app) with Xcode 16 or newer and the watchOS platform.

### Known limitations

- Earlier builds were tested on the EOS R6 Mark III. This beta still needs a physical watch and camera test. Other Canon models remain unverified. See [camera compatibility](Docs/Compatibility.md).
- Simulator previews cannot operate a camera. On a watch, keep the app active for timers and time-lapses. Confirm recording and saved shots on the camera.
- Live view is experimental and off by default. Stop the session if the camera reports communication errors.
- Confirming **Clear and search** removes the previous camera's Wi-Fi settings immediately, even if the new pairing fails. Cancel at the confirmation to keep those settings.

### Added

- Native Xcode project and shared scheme with local signing overrides.
- Swift 6 package with independent TriggerKit library, example consumer and tests.
- Three-page Photo interface, camera status and dedicated controls for exposure, color, focus and drive.
- HTTPS camera connections with optional session credentials and direct Wi-Fi setup before Bluetooth pairing.
- Compatibility reports, contribution and security guides, and continuous integration for Swift and the watch simulator.

### Fixed

- Pairing now asks before removing camera Wi-Fi settings. If Bluetooth is unavailable, the configured address and login stay intact.
- TriggerKit builds with Swift 6.1. Queue cancellation checks wait for the request to enter the queue before canceling it.
- Bluetooth interruptions cancel queued photos. A new Wi-Fi shot also clears an earlier queued press.
- Recording checks stay available offline. The Mac probe requires both Bluetooth acknowledgements before a second video toggle.
- Live view stops retrying after a rejected login. Simulator previews use simulated camera controls.
- Sideways mode rotates each screen independently so the Back button works in nested settings.
- Watch menus give headers room below the clock. Settings rows wrap on small screens, and disabled camera controls have clearer labels.
- Forgetting a camera clears Bluetooth and Wi-Fi, cancels stale commands and ends live view.
- Rejected camera logins, expired sessions and invalid settings replies no longer enable shooting.
- Missing battery or shots-left information no longer disables supported Wi-Fi controls.
- Switching cameras releases a held shutter on the original camera. Pairing can be canceled when Bluetooth is unavailable.
- Timer hand-off checks the actual wake time. Suspended programs no longer resume automatically.
- The Mac probe validates durations, checks control acknowledgements and requires confirmation before a video toggle.
- The Mac UI target compiles with standalone Apple Command Line Tools without relying on the SwiftUI State macro plugin.

### Migration from development builds

- Keep the app active for timer and lapse runs. The watch app no longer requests a mindfulness background session.
- Re-enter Wi-Fi settings. Legacy HTTP addresses are not reused. HTTPS is the default. Plain HTTP is limited to isolated local networks, requires explicit opt-in and is never saved.
- Enable live view explicitly. Confirm recording state on the camera after an interruption.
- Sign both watch targets with your own team. See [the build instructions](README.md#build-the-watch-app).
