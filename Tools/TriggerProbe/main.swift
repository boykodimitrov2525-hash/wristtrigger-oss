import Foundation
import TriggerKit

// Drives a real camera from the Mac with the same TriggerKit code the watch
// uses. Run it through scripts/probe.sh, which wraps it in an app bundle so
// macOS can ask for Bluetooth permission.

setvbuf(stdout, nil, _IOLBF, 0)

let usage = """
usage: probe.sh <command>
  pair          pair with a camera on its wireless remote pairing screen
  status        show the saved camera and connect to it
  shoot         one photo
  hold <s>      hold the shutter for 0.1–60 seconds (burst in continuous drive)
  focus         half press (autofocus)
  timer         one photo with the camera's 2 s delay
  video <s> --confirm-stopped
                only after checking that the camera is stopped, toggle recording
                for 1–600 seconds. Verify the REC indicator before leaving.
  forget        remove the saved camera from the probe
"""

let started = Date()
func stamp() -> String { String(format: "%6.2f", Date().timeIntervalSince(started)) }

@MainActor
func waitUntil(_ remote: CameraRemote, seconds: Double, _ done: (CameraRemote.Status) -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if done(remote.status) { return true }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }
    return done(remote.status)
}

@MainActor
func isSettled(_ status: CameraRemote.Status) -> Bool {
    switch status {
    case .ready, .failed, .notPaired, .bluetoothOff, .bluetoothUnauthorized, .bluetoothUnsupported: return true
    default: return false
    }
}

@MainActor
func sleep(seconds: Double) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}

@MainActor
func run(_ args: [String]) async -> Bool {
    guard let command = args.first else { print(usage); return false }
    let duration: Double
    // Validate before asking for Bluetooth access or sending any command.
    switch command {
    case "hold":
        guard args.count == 2, let value = Double(args[1]), value.isFinite,
              (0.1...60).contains(value) else { print(usage); return false }
        duration = value
    case "video":
        guard args.count == 3, args[2] == "--confirm-stopped", let value = Double(args[1]),
              value.isFinite, (1...600).contains(value) else { print(usage); return false }
        duration = value
    case "pair", "status", "shoot", "focus", "timer", "forget":
        guard args.count == 1 else { print(usage); return false }
        duration = 0
    default:
        print(usage)
        return false
    }

    let remote = CameraRemote(remoteName: "WristTrigger")
    remote.log = { print("[\(stamp())] \($0)") }
    if command == "forget" {
        remote.forget()
        print("saved camera removed")
        return true
    }

    remote.start()
    if command == "pair" {
        _ = await waitUntil(remote, seconds: 10) { $0 != .starting }
        remote.pairNewCamera()
        _ = await waitUntil(remote, seconds: 75) { isSettled($0) && $0 != .notPaired }
        print("paired camera: \(remote.cameraName ?? "none"), status: \(remote.status)")
        return remote.status == .ready
    }

    guard await waitUntil(remote, seconds: 20, isSettled), remote.status == .ready else {
        print("camera not ready: \(remote.status). Is it on, near, and paired (probe.sh pair)?")
        return false
    }
    print("connected to \(remote.cameraName ?? "camera")")

    let before = remote.acknowledgedControlWrites
    let expectedWrites = command == "video" ? 4 : 2
    switch command {
    case "status":
        return true
    case "shoot":
        remote.selectMode(.photo)
        remote.shutterAction()
    case "hold":
        remote.selectMode(.photo)
        remote.shutterDown()
        await sleep(seconds: duration)
        remote.shutterUp()
    case "focus":
        remote.focusAction()
    case "timer":
        remote.selectMode(.timer)
        remote.timerSeconds = 2
        remote.shutterAction()
    case "video":
        // Bluetooth is a toggle. An unconfirmed start or a reconnect makes
        // a second toggle ambiguous, so let the operator check the camera.
        remote.selectMode(.video)
        remote.confirmRecording(onCamera: false)
        remote.shutterAction()
        await sleep(seconds: duration)
        _ = await waitUntil(remote, seconds: 3) { _ in
            remote.needsRecordingCheck || !remote.bluetoothReady ||
                (!remote.videoCommandPending && remote.acknowledgedControlWrites - before >= 2)
        }
        guard remote.bluetoothReady, !remote.needsRecordingCheck,
              remote.acknowledgedControlWrites - before == 2,
              remote.recordingSince != nil, !remote.videoCommandPending else {
            print("Unknown recording state. Check the camera and stop it manually if needed.")
            return false
        }
        remote.shutterAction()
    default:
        print(usage)
        return false
    }
    let complete = await waitUntil(remote, seconds: 6) { _ in
        remote.acknowledgedControlWrites - before >= expectedWrites
    }
    let acknowledged = remote.acknowledgedControlWrites - before
    print("Bluetooth control writes acknowledged: \(acknowledged)/\(expectedWrites)")
    if command == "video" {
        print("Check the REC indicator. Stop recording on the camera if still active.")
        guard !remote.needsRecordingCheck, remote.recordingSince == nil else { return false }
    }
    // A write response confirms delivery only, not a frame, AF lock or recording.
    return complete && acknowledged == expectedWrites
}

Task { @MainActor in
    let ok = await run(Array(CommandLine.arguments.dropFirst()))
    print("RESULT: \(ok ? "ok" : "failed")")
    exit(ok ? 0 : 1)
}
// Not dispatchMain(): that exits the main thread and drains the main queue on a worker
// thread, which breaks CameraRemote's main-actor assumption for CoreBluetooth callbacks.
RunLoop.main.run()
