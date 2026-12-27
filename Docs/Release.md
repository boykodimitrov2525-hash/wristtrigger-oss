# Release checklist

## Local verification for 1.3.0-beta.1, build 37

Checked on 27 December 2026 with Xcode 27.3 (27C47), Swift 6.4.4 and
the watchOS 27.3 SDK. The deployment target remains watchOS 10.

| Check | Result |
| --- | --- |
| Clean checkout | 31 Swift tests and 146 self-checks passed in both Debug and Release. The local SwiftPM Release run used `-debug-info-format none` because the test environment blocked standalone symbol generation. |
| Independent consumer | Imported TriggerKit and ran the timer example using a local path and a temporary local Git dependency pinned to `1.3.0-beta.1`. No public tag was created. |
| Watch targets | Xcode built the app and widget in Debug and Release for the simulator. The watchOS device compiler also checked both library modules, app and widget. No signed device build or installation was attempted. |
| Bundle inspection | Checked app and widget signatures for the simulator, bundle identifiers, versions, privacy manifest, permissions, transport settings, icon and widget embedding. Used an existing external 1024 px shutter icon. |
| Earlier simulator smoke tests | Before the final safety fixes, checked Photo, modes, disconnected states, Viewfinder, Controls, nested Settings and sideways navigation on Apple Watch SE 3 (40 mm) and Ultra 4 (49 mm), watchOS 27.3. Changed and restored the SE timer. |

For a repeatable regression check, launch the simulator preview. Open Photo,
check that Shot Setup is readable, then select Lapse. The reconnect button
must clear the clock. Return to Photo, swipe to Controls and open the gear.
Enable Sideways under More settings → Layout & preview → Layout. Return to
capture and swipe between all three pages. Check the page dots and the
Viewfinder action. Return to Settings, rotate the Digital Crown to reach the
lower rows, turn Sideways off and navigate back to Photo.

This local run used Xcode's build actions. Run the unsigned command below
and the external icon generator in CI before distribution. The simulator
cannot validate camera commands, radio behavior, live images, complication
launches on hardware or compatibility with watchOS 10. Publication remains
on hold for the [rights review](LicenseReview.md).

## Source review

- [x] Check the public tree and commit authors for personal data. Exclude signing
  files, credentials, local caches, user-specific Xcode state, screenshots and media.
- [ ] Resolve the [publication hold](LicenseReview.md) and confirm owner approval
  for the MIT notice and distribution of all source and assets.
- [x] Start a new repository from the reviewed tracked files. The original
  private history and superseded test replies are excluded.
- [ ] Enable GitHub private vulnerability reporting and verify the reporting path
  in [SECURITY.md](../SECURITY.md).
- [x] Set the shared marketing version and build number in `Config.xcconfig`.
  Document changes to both the watch app and TriggerKit.
- [x] From a clean checkout, run [all package checks](../CONTRIBUTING.md#local-checks)
  and confirm the independent consumer imports TriggerKit.
- [ ] Verify CI results for the exact release commit. Record the toolchain versions.

## Unsigned watch build

Use Xcode 16 or newer with the watchOS platform. Select full
Xcode first if the active toolchain is Command Line Tools. The asset directory
must already exist, be writable and sit outside the checkout. Use a dedicated
folder because regeneration updates its `WristTrigger.xcassets` catalog.
Keep that folder available for subsequent Xcode builds.

```sh
xcrun --sdk watchsimulator --show-sdk-version
scripts/generate.sh "/path/to/existing/wristtrigger-assets"
xcodebuild -project WristTrigger.xcodeproj -scheme WristTrigger \
  -configuration Release -destination 'generic/platform=watchOS Simulator' \
  -derivedDataPath build/DerivedData CODE_SIGNING_ALLOWED=NO build
```

- [x] Inspect the built app's Bluetooth and local network descriptions, privacy
  manifest, transport exceptions, icon and embedded widget. Verify that app and
  widget versions match and no background mode is declared.
- [x] Test navigation, readable labels and settings on small and large simulators.
  A simulator build alone cannot verify camera operation.

## Physical verification

For a device build, create `Local.xcconfig` in the checkout root. Replace the
examples with your team identifier and a unique bundle identifier. Both targets
inherit these settings. The widget adds `.widget`. Keep this file out of Git.

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
WRISTTRIGGER_BUNDLE_ID = com.example.wristtrigger
```

Open `WristTrigger.xcodeproj`, select the **WristTrigger** scheme and choose
the paired watch. Use a test camera and card. Confirm recording is stopped
before each test that can start a movie.

- [ ] Log camera model, firmware, watch model, watchOS version and test date.
- [ ] Test pairing, reconnect, single shot, held shutter and AF release.
  Confirm the actual result on the camera.
- [ ] Check timer cancellation, interrupted time-lapse and wrist-down behavior.
  Verify that returning to the app cannot replay a missed shot.
- [ ] Confirm recording start and stop on the camera and test recovery after a
  dropped link. Verify that no extra recording toggle is sent.
- [ ] Check HTTPS trust and login failure handling. On an isolated test network,
  exercise optional HTTP without credentials. Verify exposure readback and
  live-view shutdown. Verify failed connections never enable capture.
- [ ] Forget the camera and reopen the app. Confirm no old pairing, address or
  queued camera command remains. Test switching between cameras if available.
- [ ] Verify the complication and Smart Stack widget launch the app.

## Distribution

- [ ] Document untested hardware and known limitations in release notes.
  Use a prerelease tag until the physical checks are complete.
- [ ] Review the exact public remote, visibility and commit before publishing.
- [ ] After publication, resolve the tagged version from a separate Swift package
  and confirm the `TriggerKit` library product builds without the watch app.
