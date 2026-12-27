import Combine
import Foundation
import Testing
import TriggerKit

/// Pairing may begin or end with no change in Bluetooth status. SwiftUI still
/// needs to reveal Cancel, then restore the Wi-Fi setup action.
@MainActor
@Test func cancelPairingWhileBluetoothUnavailable() {
    for status in [CameraRemote.Status.starting, .bluetoothOff, .bluetoothUnauthorized, .bluetoothUnsupported, .notPaired] {
        for paired in [true, false] {
            let remote = CameraRemote.preview(status, cameraName: paired ? "Test camera" : nil)
            var updates = 0
            let token = remote.objectWillChange.sink { _ in updates += 1 }
            remote.pairNewCamera()
            #expect(remote.isPairing && !remote.captureReady)
            let before = updates
            remote.cancelPairing()
            #expect(!remote.isPairing && updates > before)
            #expect(remote.status == status && remote.isPaired == paired)
            token.cancel()
        }
    }
}

// Use the serialized suite because the in-process camera logs all HTTP requests.
extension ConnectionTests {
    private func withCamera(_ host: String, _ test: (CameraRemote, ExposureControl) async throws -> Void) async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let session = CameraStub.session()
        defer {
            session.invalidateAndCancel()
            defaults.removePersistentDomain(forName: suite)
        }
        let wifi = ExposureControl(defaults: defaults, session: session)
        let remote = CameraRemote(defaults: defaults)
        remote.wifi = wifi
        try #require(wifi.configure(address: host))
        try await waitFor { remote.captureReady }
        try await test(remote, wifi)
    }

    @Test func freshWiFiShotReplacesPendingBluetoothPhoto() async throws {
        try await withCamera("queued.invalid") { _, wifi in
            let remote = CameraRemote.preview(.connecting)
            remote.shutterAction()
            try #require(remote.photoQueued)
            remote.wifi = wifi
            remote.shutterAction()
            #expect(!remote.photoQueued)
            try await waitFor { remote.pressCount == 1 }
            #expect(CameraStub.requests.filter { $0.hasSuffix("/shutterbutton") }.count == 1)
        }
    }

    @Test func offlineRecordingCheckAllowsManualStopConfirmation() async throws {
        try await withCamera("locked.invalid") { remote, wifi in
            remote.selectMode(.video)
            remote.shutterTapped()
            try await waitFor { remote.recordingSince != nil }
            _ = await wifi.readCameraStatus()
            try #require(!remote.captureReady)
            remote.confirmRecording(onCamera: true)
            #expect(remote.needsRecordingCheck && remote.recordingUncertain)
            #expect(!remote.canSendRecoveryStop)
            remote.confirmRecording(onCamera: false)
            #expect(remote.canSelectMode && remote.recordingSince == nil)
            #expect(CameraStub.actions == ["start"])
        }
    }

    @Test func rejectedLiveViewLoginDisablesCaptureWithoutFrameRetries() async throws {
        try await withCamera("live-login.invalid") { remote, wifi in
            let focus = FocusControl(exposure: wifi)
            focus.setVisible(true)
            try await waitFor { !remote.captureReady && CameraStub.actions.contains("off") }
            #expect(CameraStub.requests.filter { $0.contains("/liveview/flipdetail") }.count == 1)
            #expect(CameraStub.actions == ["small", "off"])
            #expect(focus.image == nil)
        }
    }

    @Test func videoIgnoresDuplicateTapsAndNeedsExplicitRecoveryStop() async throws {
        try await withCamera("movie.invalid") { remote, _ in
            remote.selectMode(.video)
            for starting in [true, false, true] {
                remote.shutterTapped()
                #expect(remote.videoCommandPending && remote.videoCommandIsStarting == starting)
                remote.shutterTapped()
                try await waitFor { !remote.videoCommandPending }
                #expect((remote.recordingSince != nil) == starting)
                #expect(!remote.recordingUncertain)
            }

            remote.suspend()
            #expect(remote.recordingUncertain && !remote.canSendRecoveryStop)
            remote.resume()
            remote.shutterTapped()
            #expect(remote.canSendRecoveryStop && !remote.videoCommandPending)
            #expect(CameraStub.actions == ["start", "stop", "start"])
            remote.sendRecoveryStop()
            remote.sendRecoveryStop()
            try await waitFor { !remote.videoCommandPending }
            #expect(!remote.recordingUncertain && remote.recordingSince == nil)
            #expect(CameraStub.actions == ["start", "stop", "start", "stop"])
            #expect(CameraStub.requests.filter { $0.hasSuffix("/recbutton") }.count == 4)
        }
    }

    @Test func failedLoginDuringRecordingCannotRedirectStop() async throws {
        try await withCamera("locked.invalid") { remote, wifi in
            remote.selectMode(.video)
            remote.shutterTapped()
            try await waitFor { remote.recordingSince != nil }
            _ = await wifi.readCameraStatus() // The camera rejects the login with HTTP 403.
            #expect(!remote.captureReady && remote.recordingUncertain)
            try #require(wifi.configure(address: "replacement.invalid"))
            try await waitFor { remote.captureReady }
            #expect(remote.needsRecordingCheck && !remote.canSendRecoveryStop)
            remote.sendRecoveryStop()
            remote.shutterTapped()
            #expect(!remote.videoCommandPending && !remote.canSelectMode)
            remote.confirmRecording(onCamera: false)
            #expect(remote.canSelectMode)
            #expect(CameraStub.actions == ["start"])
        }
    }

    @Test func cameraSwitchAndPageExitStopLiveViewOnOriginalCamera() async throws {
        for changeCamera in [false, true] {
            try await withCamera("viewfinder.invalid") { _, wifi in
                let focus = FocusControl(exposure: wifi)
                focus.setVisible(true)
                // No image fixture required. Interrupt after the first frame request.
                try await waitFor { CameraStub.requests.contains { $0.contains("/liveview/flipdetail?kind=both") } }
                if changeCamera {
                    try #require(wifi.configure(address: "replacement.invalid"))
                    try await waitFor { wifi.reachable }
                } else {
                    focus.setVisible(false)
                }
                #expect(focus.state == .off && focus.image == nil && focus.target == nil)
                focus.setVisible(false)
                try await waitFor { CameraStub.actions.count >= 2 }
                #expect(CameraStub.actions == ["small", "off"])
                let original = "POST https://viewfinder.invalid:443/ccapi/ver100/shooting/liveview"
                #expect(CameraStub.requests.filter { $0.hasPrefix("POST ") } == [original, original])
            }
        }
    }

    @Test func rejectedCertificateOrLoginNeverFallsBackToHTTP() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let wifi = ExposureControl(defaults: defaults, session: CameraStub.session())
        let remote = CameraRemote(defaults: defaults)
        remote.wifi = wifi
        for host in ["untrusted.invalid", "login.invalid"] {
            try #require(wifi.configure(address: host, username: "test", password: "example"))
            try await waitFor { !wifi.isRefreshing }
            guard case .failed(let reason) = wifi.status else {
                Issue.record("Expected failure for \(host)")
                return
            }
            if host == "login.invalid" { #expect(reason.localizedCaseInsensitiveContains("login")) }
            #expect(!remote.captureReady)
            remote.shutterAction()
        }
        #expect(CameraStub.requests == ["GET https://untrusted.invalid:443/ccapi",
                                        "GET https://login.invalid:443/ccapi"])
    }

    @Test func rejectedISOChangeRestoresReadbackAndStopsQueuedWrites() async throws {
        try await withCamera("expired.invalid") { remote, wifi in
            try #require(wifi.confirmedValue(of: .iso) == "100")
            wifi.select(.iso, value: "200")
            #expect(wifi.settings[.iso]?.value == "200" && wifi.confirmedValue(of: .iso) == "100")
            wifi.select(.iso, value: "100")
            wifi.select(.iso, value: "200")
            try await waitFor { !wifi.isPending(.iso) }
            #expect(wifi.settings[.iso]?.value == "100" && wifi.confirmedValue(of: .iso) == "100")
            #expect(!remote.captureReady && !wifi.isRefreshing)
            #expect(CameraStub.requests.filter { $0.hasSuffix("/settings/iso") }.count == 1)
            #expect(CameraStub.requests.filter { $0.hasSuffix("/settings") }.count == 1)
        }
    }

    @Test func canceledTimerAndInterruptedLapseDoNotReplayOnResume() async throws {
        try await withCamera("programs.invalid") { remote, _ in
            remote.selectMode(.timer)
            remote.timerSeconds = 2
            remote.shutterTapped()
            try #require(remote.programRunning)
            remote.shutterTapped()
            #expect(!remote.programRunning && remote.countdown == nil)

            remote.selectMode(.interval)
            remote.intervalSeconds = 1
            remote.shutterTapped()
            try await waitFor { remote.intervalRun?.taken == 1 }
            remote.suspend()
            remote.resume()
            // Cross both the next interval and the canceled timer's deadline.
            try await Task.sleep(for: .milliseconds(2200))
            #expect(!remote.programRunning && remote.lastIntervalRun?.taken == 1)
            #expect(remote.pressCount == 1 && !remote.photoQueued)
            #expect(CameraStub.requests.filter { $0.hasSuffix("/shutterbutton") }.count == 1)
        }
    }
}
