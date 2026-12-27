# WristTrigger

Control a Canon camera from Apple Watch. Pair directly over Bluetooth for the shutter, autofocus and movie controls. Connect over Wi-Fi for exposure settings, live view and AF point placement. The watch sends commands to the camera without an iPhone relay.

**[1.3.0-beta.1 · Build 37](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/releases/tag/1.3.0-beta.1) · Source preview**
Developed with the EOS R6 Mark III. Earlier builds were tested on that camera. This beta still needs watch and camera verification. See the [compatibility matrix](Docs/Compatibility.md) before relying on it for a shoot.

[Try the demo](#try-the-camera-demo) · [Build the watch app](#build-the-watch-app) · [Use TriggerKit](Docs/TriggerKit.md) · [Camera reports](Docs/Compatibility.md#report-a-camera-test) · [Contribute](CONTRIBUTING.md)

## Try the camera demo

On a Mac running macOS 14 or later with Swift 6, run these commands in Terminal. The demo lives on `main` and uses TriggerKit with a simulated camera. Once cloned, it runs offline without a watch, camera or signing account.

```sh
git clone https://github.com/boykodimitrov2525-hash/wristtrigger-oss.git
cd wristtrigger-oss
swift run --package-path Examples/Consumer CameraDemo
```

1. Select **400**. The app writes ISO and reads the value back.
2. Press **Space**. The shutter uses one of 12 simulated frames.
3. Check **Simulate a busy camera on the next shot** and press the shutter. The counter stays at 11. Only another press takes the next shot.

The [demo source](Examples/Consumer/Sources/CameraDemo) uses a session-local `URLProtocol` to answer camera requests in memory. It never uses a radio or saves images. For a terminal-only walkthrough, append `--check` to the last command.

**Testing on a real Canon?** [Share one result](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/issues/new?template=compatibility.yml) even if pairing failed. Use the [bug form](https://github.com/boykodimitrov2525-hash/wristtrigger-oss/issues/new?template=bug.yml) for simulator or build problems.

## Choose a connection

| Feature | Bluetooth LE | Wi-Fi with Canon CCAPI |
| --- | --- | --- |
| Single shot, burst and autofocus | Yes | Yes |
| Movie controls | Recording toggle | Separate start and stop commands |
| Timer | Camera handles the last two seconds | Watch counts the full delay |
| Time-lapse | Foreground only | Foreground only |
| ISO, shutter speed, aperture and color | — | Camera-dependent |
| Live view, AF point and camera status | — | Experimental |

The table describes implemented controls. Camera firmware, shooting mode and lens determine which commands work. A successful command does not confirm that a file was saved.

## Build the watch app

Use a Mac with Xcode 16 or newer and the watchOS platform. The deployment target is watchOS 10. Run from the repository root with full Xcode selected.

```sh
xcrun --sdk watchsimulator --show-sdk-version
scripts/generate.sh "/path/to/existing/wristtrigger-assets"
open WristTrigger.xcodeproj
```

Replace the example path with a dedicated, writable directory outside the checkout. The script draws the icon from Swift and links the external PNG into the watch app’s asset catalog. Keep that folder available while building. The native Xcode project and shared scheme are included.

1. Choose the **WristTrigger** scheme. For a device, set your team and bundle identifier in an ignored [local configuration](Docs/Release.md#physical-verification). The widget adds `.widget`.
2. Connect your paired iPhone and watch to Xcode. Follow Xcode's instructions for trust and Developer Mode. Pick the watch as the destination and run.
3. Simulator builds open a Photo preview with camera commands disabled. To preview a different state in Debug, set `WRIST_PREVIEW` to `timer`, `lapse`, `video`, `recording`, `pair` or `reconnecting` in the scheme’s launch environment. Remove the variable before using a real camera.

## Connect and shoot

### Bluetooth

On the camera, open **Connect to Wireless Remote** and add a device. On the watch, tap **Search**, then confirm pairing on the camera if prompted. The R6 Mark III stores one wireless remote. If switching from another remote, clear its entry on the camera first.

If camera Wi-Fi is configured, **Cancel** at the confirmation keeps it intact. **Clear and search** removes the camera's Wi-Fi address and login immediately. Canceling the search later may reconnect the previous Bluetooth camera, but it won't restore its Wi-Fi settings.

- Tap the shutter for a photo. Hold for continuous shooting when the camera's drive mode allows it. **AF** sends a half press.
- Tap **Photo** to choose Video, Timer or Lapse. Check the camera's movie mode and remote-control setting before recording. Verify the REC indicator whenever the watch asks.
- In Photo mode, swipe to Viewfinder or Controls. Open **Trigger Settings** for press duration and timer length. **More settings** includes program defaults, sideways layout, focus preview and connection settings.
- Keep the app active for timers and time-lapses. Inactive scenes cancel pending shots and release held controls. A two-second delay already handed to the camera cannot be recalled. Leaving the app does not stop a movie.
- A single photo can queue for up to five seconds while Bluetooth reconnects. Cancel it on screen. Returning to the app never resumes a canceled program.

### Optional Wi-Fi

Enable Canon's [Camera Control API](https://cam.start.canon/en/C022/manual/html/UG-07_Network_0080.html) if supported. Some cameras require Canon's activation tool. Join the camera's local network. Open **Camera Wi-Fi** on the pairing screen or **Controls → Trigger Settings → More settings → Camera Wi-Fi**.

1. Enter the camera's host and port, for example `camera.local:443`. Use the actual HTTPS port on the camera. HTTPS uses system certificate validation. Turn on **Camera login** if the camera requires authentication.
2. Connect and wait for the camera to return supported settings. Only the HTTPS address and whether login was required are remembered. Re-enter credentials after the app quits.
3. Enable **Focus preview** in **Layout & preview** for live view. Start with short sessions. Stop using live view if the camera reports communication errors.

If the watch does not trust the camera certificate, use Bluetooth. Plain HTTP is an explicit, session-only option for an isolated local camera network. It exposes images and commands to other network participants. Never use it on shared Wi-Fi. HTTP mode rejects credentials and public addresses. Read [Security](SECURITY.md) before enabling it.

When Bluetooth is unavailable, the shutter can use a ready Wi-Fi connection. Configure both links for the **same camera**. **Forget camera** removes both from the app. **Forget Wi-Fi** removes only Wi-Fi. Clear the pairing separately on the camera.

## Use TriggerKit in another app

The root Swift package exports `TriggerKit` as a standalone library. Select that product in Xcode or SwiftPM to use Bluetooth, Canon CCAPI, timers and live view independently of the watch UI. No external package dependencies.

```swift
import TriggerKit

func readISO(host: String, port: Int) async throws -> String {
    let camera = CanonCCAPIClient(host: host, port: port)
    return try await camera.setting(.iso).value
}
```

See the [integration guide](Docs/TriggerKit.md) and [independent consumer](Examples/Consumer/Package.swift).

## Check the source

Run these on macOS with Swift 6 or newer. No camera, pairing or network connection is needed.

```sh
scripts/test.sh
swift run TriggerSelfCheck
swift run --package-path Examples/Consumer Example
```

The [Mac probe](Docs/Compatibility.md#mac-bluetooth-probe) operates a real camera and is separate from automated checks. The [release checklist](Docs/Release.md) covers the simulator, device and publishing steps.

## License and credits

[MIT license](LICENSE) · [Rights review](Docs/LicenseReview.md) · [Protocol references and acknowledgments](NOTICE.md) · [Report a security issue](SECURITY.md)

Independent project. Canon and Apple do not sponsor or endorse WristTrigger.
