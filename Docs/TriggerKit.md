# TriggerKit

TriggerKit is the camera layer of WristTrigger. It requires Swift 6 and targets macOS 14+, iOS 17+ and watchOS 10+. Its source is in [Sources/TriggerKit](../Sources/TriggerKit). It uses Apple frameworks directly, has no external package dependencies and builds without SwiftUI, the watch app, the widget or the Mac tools.

## Add the package

In Xcode, use **File → Add Package Dependencies** with `https://github.com/boykodimitrov2525-hash/wristtrigger-oss.git`. Select the exact prerelease `1.3.0-beta.1` and add **TriggerKit** to your target. In a Swift 6 package, use the repository identity for the dependency and the product name for the import.

```swift
dependencies: [
    .package(url: "https://github.com/boykodimitrov2525-hash/wristtrigger-oss.git", exact: "1.3.0-beta.1")
],
targets: [
    .executableTarget(name: "MyRemote", dependencies: [
        .product(name: "TriggerKit", package: "wristtrigger-oss")
    ])
]
```

The tagged beta predates the offline demo and battery reading fix. To test current source from a checkout of `main`, [run CameraDemo](../README.md#try-the-camera-demo). The [example package](../Examples/Consumer/Package.swift) uses a local path so SwiftPM exercises the code in the checkout.

Try [the consumer example](../Examples/Consumer/Sources/Example/main.swift) from the checkout root.

```sh
swift run --package-path Examples/Consumer Example
```

With no argument this prints an eight-second host countdown and a two-second camera delay. Supplying a host explicitly reads its camera model over HTTPS on port 443. It never issues a shooting command.

## API guide

| Type | Responsibility |
| --- | --- |
| `CanonRemoteProtocol` | Pure functions for identify payloads, button presses and releases |
| `CameraRemote` | Bluetooth pairing, reconnection, camera actions, timer and time-lapse |
| `CameraEndpoint` | Host and port validation, HTTPS and local HTTP policy |
| `CanonCCAPIClient` | Async camera settings, capture, recording, live view and AF commands |
| `CCAPIGate` | Serial request scheduling, root greeting, backoff and expiry |
| `ExposureControl` | Observable connection state, camera-reported settings and ordered writes |
| `FocusControl` | Live-view lifetime, frames and focus point placement |

### Bluetooth from an app

Add `NSBluetoothAlwaysUsageDescription` to the host app. Create the controller on the main actor and keep it alive as long as you need the connection. Starting it may prompt for Bluetooth permission. Call `pairNewCamera()` only after the user initiates pairing.

```swift
import TriggerKit

@MainActor
final class RemoteSession {
    let remote = CameraRemote(remoteName: "My Remote")
    let exposure = ExposureControl()

    func activate() {
        remote.wifi = exposure
        remote.start()
        remote.resume()
    }

    func takePhoto() {
        guard remote.captureReady, remote.canSelectMode else { return }
        remote.selectMode(.photo)
        remote.shutterAction()
    }

    func deactivate() {
        remote.suspend()
        exposure.interruptSettingWrites()
    }
}
```

The `wifi` reference is weak. Keep a strong reference to the exposure controller. Call `deactivate()` when the scene leaves the active state and `activate()` when it returns.

Check the result of `remote.pairNewCamera()` before showing a search screen.

| Result | What the host should do |
| --- | --- |
| `.started` | Show pairing progress with a cancel action that calls `remote.cancelPairing()`. Without configured Wi-Fi, pairing can wait for Bluetooth to become available. |
| `.bluetoothUnavailable` | Keep the current Wi-Fi connection. Check Bluetooth power and permissions before retrying. |
| `.confirmWiFiRemoval` | Ask before removing the current Wi-Fi address and login. Only after confirmation, call `remote.pairNewCamera(clearingWiFi: true)` and check its result again. |

Clearing Wi-Fi takes effect at the start of the search. Canceling a search may reconnect the previous Bluetooth camera. Its Wi-Fi settings stay cleared. `remote.forget()` removes both connections from the app. It cannot revoke an operation already accepted by the camera.

Use `CameraRemote` for holds. When calling `CanonCCAPIClient.shutter(_:notAfter:)` directly, retain the original client until you send its release, even if the selected camera changes.

Balance `shutterDown()` with `shutterUp()` and `focusDown()` with `focusUp()`, including canceled gestures. For Bluetooth video, ask the operator to inspect the camera whenever `needsRecordingCheck` is true. Pass that observation to `confirmRecording(onCamera:)` before a toggle. Never retry a toggle automatically.

If the camera is recording while disconnected, the recording check stays available.
Stop recording on the camera and confirm the stopped state in the app, or
reconnect to the same camera and check its indicator again before sending a command.

### Read exposure over HTTPS

Enable local networking permissions as appropriate for the host. Pass the port shown by the camera. The following example changes no settings.

```swift
import Foundation
import TriggerKit

func readISO(host: String, port: Int, login: URLCredential?) async throws -> CCAPISetting {
    let camera = CanonCCAPIClient(host: host, port: port, credential: login)
    return try await camera.setting(.iso)
}
```

Use a credential with `persistence: .none`. The client handles Basic and Digest challenges on the configured HTTPS host and port, leaves TLS trust to the system and declines redirects. The default session stores neither cookies nor credentials. A custom URLSession is useful for tests. Configure its privacy settings yourself.

Reuse a client or share one `CCAPIGate` per camera. The gate sends the API root first after an idle period, serializes requests, and backs off after communication failures. A command with an elapsed `notAfter` deadline is discarded. Cancellation cannot recall a request already sent. Check the camera before retrying.

For observable state, call `exposure.configure(address:username:password:)` with the host and optional port in the address. A true return means the input was accepted. Wait for `reachable` before shooting. Read `settings` for camera-supported choices and `confirmedValue(of:)` for acknowledged values. A saved HTTPS address that required credentials needs a new login after restart. See [connection security](../SECURITY.md#camera-connections).

### Live view

Create `FocusControl(exposure:)` and call `setVisible(true)` only for an active, visible view. Call `setVisible(false)` on dismissal, backgrounding and teardown. Coordinates for `move(to:)` are normalized to 0…1 with the origin at top left. The controller coalesces rapid changes. After an endpoint change, explicitly opt in again before starting a new stream.

### Testing

Inject isolated `UserDefaults` suites into both controllers and a `URLSession` with a stub `URLProtocol` into `ExposureControl`. The [connection tests](../Tests/TriggerKitTests/ConnectionTests.swift) cover failed setup, secure defaults, cancellation, forgetting and reconnecting. Use real equipment only for the [device checklist](Release.md#physical-verification).
