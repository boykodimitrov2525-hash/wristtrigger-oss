import CoreBluetooth
import Foundation
import Testing
@testable import TriggerKit

@MainActor
@Test func interruptedBluetoothDiscardsQueuedPhoto() {
    for state in [CBManagerState.poweredOff, .resetting, .unauthorized, .unsupported, .unknown] {
        let remote = CameraRemote.preview(.connecting)
        remote.shutterAction()
        #expect(remote.photoQueued)
        remote.handleState(state)
        #expect(!remote.photoQueued)
        remote.handleState(.poweredOn)
        #expect(!remote.photoQueued && remote.pressCount == 0)
    }
}

@MainActor
@Test func suspendingStopsProgramsAndRejectsLateTouches() {
    let remote = CameraRemote.preview(.ready, shotMode: .timer, timerSeconds: 10)
    remote.shutterTapped()
    #expect(remote.programRunning)
    remote.suspend()
    remote.shutterTapped()
    #expect(!remote.programRunning)
    #expect(remote.countdown == nil)
    #expect(remote.pressCount == 0)
    remote.resume()
    #expect(!remote.programRunning)
    remote.shutterTapped()
    #expect(remote.programRunning)
    remote.suspend()
}

@MainActor
@Test func suspendingDiscardsReconnectShot() {
    let remote = CameraRemote.preview(.connecting)
    remote.shutterAction()
    #expect(remote.photoQueued)
    remote.suspend()
    #expect(!remote.photoQueued)
    remote.shutterAction()
    #expect(!remote.photoQueued)
    remote.resume()
    #expect(!remote.photoQueued)
}

@MainActor
@Test func forgetResetsBothTransports() {
    let remote = CameraRemote.preview(.connecting)
    let exposure = ExposureControl.preview(.ready, reachable: true)
    remote.wifi = exposure
    #expect(remote.isPaired && remote.captureReady)
    remote.forget()
    #expect(!remote.isPaired && !remote.captureReady)
    #expect(exposure.address.isEmpty)
    #expect(exposure.status == .notSetUp)
    remote.shutterAction()
    #expect(!remote.photoQueued && remote.pressCount == 0)
}

@MainActor
@Test func cameraReplacementClearsPreviousWiFiTarget() {
    let remote = CameraRemote.preview(.connecting)
    let exposure = ExposureControl.preview(.ready, reachable: true)
    remote.wifi = exposure
    let original = exposure.connectionID
    #expect(remote.pairNewCamera() == .confirmWiFiRemoval)
    #expect(!remote.isPairing && remote.usesWiFi)
    #expect(exposure.connectionID == original && !exposure.address.isEmpty)
    #expect(remote.pairNewCamera(clearingWiFi: true) == .started)
    #expect(exposure.connectionID != original)
    #expect(!remote.captureReady)
    #expect(exposure.address.isEmpty)
    remote.cancelPairing()
    #expect(!remote.usesWiFi)
}

@MainActor
@Test func unavailableBluetoothPreservesSavedWiFiEvenAfterConfirmation() {
    let suite = "CameraTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set("camera.invalid", forKey: "TriggerKit.ccapiHTTPSAddress")
    defaults.set(true, forKey: "TriggerKit.ccapiRequiresLogin")
    let exposure = ExposureControl(defaults: defaults)
    let remote = CameraRemote.preview(.notPaired, cameraName: nil)
    remote.wifi = exposure
    let original = exposure.connectionID
    #expect(remote.pairNewCamera() == .confirmWiFiRemoval)
    for state in [CBManagerState.poweredOff, .unauthorized, .unsupported, .resetting, .unknown] {
        remote.handleState(state)
        #expect(remote.pairNewCamera(clearingWiFi: true) == .bluetoothUnavailable)
        #expect(!remote.isPairing && exposure.connectionID == original)
        let reopened = ExposureControl(defaults: defaults)
        #expect(reopened.address == "camera.invalid" && reopened.requiresLogin)
    }
}

@MainActor
@Test func invalidHoldLengthsAndExtremeSettingsAreSafe() {
    let suite = "CameraTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let remote = CameraRemote(defaults: defaults)
    #expect(!remote.focusPageOn)
    remote.tapHoldSeconds = .nan
    remote.focusHoldSeconds = .infinity
    #expect(CameraRemote.tapHoldRange.contains(remote.tapHoldSeconds))
    #expect(CameraRemote.focusHoldRange.contains(remote.focusHoldSeconds))
    remote.intervalSeconds = .min
    #expect(remote.intervalSeconds == 1)
    #expect(ShotChoices.snap(5, to: []) == 5)
    #expect(IntervalPlan(intervalSeconds: .max, shots: .max).runSeconds == .max)
}

// Share the serialized in-process camera so this never reaches a real device.
extension ConnectionTests {
    @Test func suspensionReleasesHeldWiFiShutterAndFocus() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let wifi = ExposureControl(defaults: defaults, session: CameraStub.session())
        let remote = CameraRemote(defaults: defaults)
        remote.wifi = wifi
        try #require(wifi.configure(address: "hold.invalid"))
        try await waitFor { remote.captureReady }

        func manualWrites() -> Int {
            CameraStub.requests.filter { $0.hasPrefix("POST ") && $0.hasSuffix("/shutterbutton/manual") }.count
        }

        remote.shutterDown()
        try await waitFor { remote.pressCount == 1 }
        #expect(remote.photoHeld)
        remote.selectMode(.video)
        #expect(remote.shotMode == .photo)
        remote.suspend()
        #expect(!remote.photoHeld && !remote.captureReady)
        remote.shutterUp()
        try await waitFor { manualWrites() == 2 }

        remote.resume()
        remote.focusDown()
        try await waitFor { manualWrites() == 3 }
        #expect(remote.focusActive)
        remote.selectMode(.interval)
        #expect(remote.shotMode == .photo)
        remote.suspend()
        #expect(!remote.focusActive)
        remote.focusUp()
        try await waitFor { manualWrites() == 4 }
        #expect(CameraStub.actions == ["full_press", "release", "half_press", "release"])
        #expect(remote.pressCount == 1)
    }
}
