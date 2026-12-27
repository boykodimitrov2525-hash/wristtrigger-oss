# Changelog

## 1.3.0-beta.1 (build 37) · Unreleased

### Added

- Native Xcode project and shared scheme with local signing overrides.
- Swift 6 package with independent TriggerKit library, example consumer and tests.
- Three-page Photo interface, camera status and dedicated controls for exposure, color, focus and drive.
- HTTPS camera connections with optional session credentials and direct Wi-Fi setup before Bluetooth pairing.
- Compatibility reports, contribution and security guides, and continuous integration for Swift and the watch simulator.

### Fixed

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
