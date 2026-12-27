import CoreGraphics
import Foundation
import TriggerKit

// Standalone protocol, transport and gesture checks. Run from the package root:
//   swift run TriggerSelfCheck

setvbuf(stdout, nil, _IOLBF, 0)

var failures = 0
var checks = 0

@MainActor
func check(_ condition: Bool, _ label: String) {
    checks += 1
    if condition {
        print("ok   \(label)")
    } else {
        failures += 1
        print("FAIL \(label)")
    }
}

typealias P = CanonRemoteProtocol

// Control bytes. furble (R6 Mark II): shutter 0x8C, focus 0x4C, release 0x0C.
check(P.pressByte(.release, mode: .immediate) == 0x8C, "shutter press is 0x8C")
check(P.releaseByte(mode: .immediate) == 0x0C, "release is 0x0C")
check(P.pressByte(.focus, mode: .immediate) == 0x4C, "focus press is 0x4C")
check(P.pressByte(.release, mode: .delay) == 0x84 && P.releaseByte(mode: .delay) == 0x04, "2 s timer is 0x84 / 0x04")
check(P.pressByte(.release, mode: .movie) == 0x88 && P.releaseByte(mode: .movie) == 0x08, "movie is 0x88 / 0x08")
check(P.pressByte(.tele, mode: .immediate) == 0x2C && P.pressByte(.wide, mode: .immediate) == 0x1C, "zoom bits")
check(ShotMode.photo.protocolMode == .immediate && ShotMode.timer.protocolMode == .delay
      && ShotMode.video.protocolMode == .movie, "shot modes map to protocol modes")

// Identify payload: 0x03 + name.
let payload = P.identifyPayload(name: "WristTrigger")
check(payload == Data([0x03]) + Data("WristTrigger".utf8), "identify payload is 0x03 + name")
check(P.identifyPayload(name: "Alex’s Watch 🎬") == Data([0x03]) + Data("Alexs Watch".utf8),
      "non-ASCII characters are removed")
check(P.identifyPayload(name: "An extremely long remote name").count == 1 + P.maxNameLength,
      "long names are cut to \(P.maxNameLength) characters")
check(P.identifyPayload(name: "  ") == Data([0x03]) + Data("WristTrigger".utf8), "blank name falls back")

// UUIDs: valid, and all on Canon's base.
let ids = [P.serviceUUID, P.identifyCharacteristicUUID, P.controlCharacteristicUUID]
check(ids.allSatisfy { UUID(uuidString: $0) != nil }, "UUIDs parse")
check(ids.allSatisfy { $0.hasSuffix("-0000-1000-0000-d8492fffa821") }, "UUIDs share Canon's base")

// Gesture filter.
let t0 = Date(timeIntervalSinceReferenceDate: 1_000)
do {
    var f = ShutterGestureFilter()
    let outputs = [f.touchDown(), f.touchUp(at: t0), f.buttonAction(at: t0.addingTimeInterval(0.05))]
    check(outputs == [.press, .release, nil], "tap: press, release, action ignored")
}
do {
    var f = ShutterGestureFilter()
    let outputs = [f.touchDown(), f.buttonAction(at: t0), f.touchUp(at: t0)]
    check(outputs == [.press, nil, .release], "action during a touch is ignored")
}
do {
    var f = ShutterGestureFilter()
    _ = f.touchDown()
    let up = f.touchUp(at: t0.addingTimeInterval(3))
    let action = f.buttonAction(at: t0.addingTimeInterval(3.1))
    check(up == .release && action == nil, "hold for burst: one press, one release")
}
do {
    var f = ShutterGestureFilter()
    check(f.buttonAction(at: t0) == .pressAndRelease, "Double Tap alone fires once")
    check(f.buttonAction(at: t0.addingTimeInterval(0.1)) == .pressAndRelease, "second Double Tap fires again")
}
do {
    var f = ShutterGestureFilter()
    check(f.touchDown() == .press && f.touchDown() == nil, "repeated touch down sends one press")
    var g = ShutterGestureFilter()
    check(g.touchUp(at: t0) == nil, "touch up without touch down sends nothing")
}
do {
    var f = ShutterGestureFilter()
    _ = f.touchDown()
    _ = f.touchUp(at: t0)  // finger slid off: no button action follows
    check(f.buttonAction(at: t0.addingTimeInterval(2)) == .pressAndRelease, "Double Tap after a cancelled touch fires")
}
do {
    var f = ShutterGestureFilter()
    _ = f.touchDown()
    _ = f.touchUp(at: t0)
    _ = f.buttonAction(at: t0.addingTimeInterval(0.1))  // the tap's own action
    check(f.buttonAction(at: t0.addingTimeInterval(0.3)) == .pressAndRelease,
          "Double Tap right after a tap still fires")
}

do {
    var f = ShutterGestureFilter()
    let fired = f.buttonAction(at: t0)
    let down = f.touchDown(at: t0.addingTimeInterval(0.05))  // system animates the Double Tap press
    let up = f.touchUp(at: t0.addingTimeInterval(0.1))
    check(fired == .pressAndRelease && down == nil && up == nil, "Double Tap followed by a press animation fires once")
}
do {
    var f = ShutterGestureFilter()
    check(f.buttonAction(at: t0) == .pressAndRelease && f.touchDown(at: t0.addingTimeInterval(0.5)) == .press,
          "a real touch after the guard time fires")
}
do {
    var f = ShutterGestureFilter()
    _ = f.touchDown(at: t0)
    _ = f.buttonAction(at: t0.addingTimeInterval(0.05))  // action arrives before touch up
    _ = f.touchUp(at: t0.addingTimeInterval(0.1))
    check(f.buttonAction(at: t0.addingTimeInterval(0.3)) == .pressAndRelease,
          "Double Tap after a tap whose action came early still fires")
}

// CameraRemote without Bluetooth: presses while not connected are dropped safely.
let suite = "TriggerKit.selfcheck." + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defaults.removePersistentDomain(forName: suite)
MainActor.assumeIsolated {
    let remote = CameraRemote(defaults: defaults)
    var dropped = 0
    remote.log = { line in if line.hasPrefix("not connected") { dropped += 1 } }
    remote.shutterDown()
    remote.shutterUp()
    remote.shutterAction()
    remote.focusDown()
    remote.focusUp()
    check(remote.pressCount == 0 && dropped >= 1, "presses before pairing are dropped, not counted")
    check(!remote.focusActive, "focus stays idle when the camera is not connected")
    check(remote.recordingSince == nil, "not recording at start")
    let recording = CameraRemote.preview(.ready, shotMode: .video, recordingFor: 5)
    check(recording.recordingSince != nil, "preview can show recording")
    recording.clearRecordingState()
    check(recording.recordingSince == nil, "recording badge can be cleared by hand")
    check(!remote.isPaired && remote.status == .starting, "new remote is unpaired and idle")
    remote.selectMode(.video)
    check(CameraRemote(defaults: defaults).shotMode == .video, "shot mode is remembered")
    check(remote.tapHoldSeconds == 0.2 && remote.focusHoldSeconds == 0.6, "hold sliders start at 0.2 s and 0.6 s")
    remote.tapHoldSeconds = 1.5
    remote.focusHoldSeconds = 9
    let reloaded = CameraRemote(defaults: defaults)
    check(reloaded.tapHoldSeconds == 1.5, "tap hold is remembered")
    check(remote.focusHoldSeconds == 3.0 && reloaded.focusHoldSeconds == 3.0, "focus hold is clamped to 3 s")
    remote.tapHoldSeconds = 0
    check(remote.tapHoldSeconds == 0.1, "tap hold is clamped to 0.1 s")
}
defaults.removePersistentDomain(forName: suite)

MainActor.assumeIsolated {
    for mode in [ShotMode.video, .timer] {
        let reconnecting = CameraRemote.preview(.connecting, shotMode: mode)
        var queued = false
        reconnecting.log = { if $0.contains("queued press") { queued = true } }
        reconnecting.shutterAction()
        check(!queued, "\(mode.title) requires a fresh press after reconnect")
    }
}

// Self-timer plan: the camera's own timer covers the last 2 s.
check(SelfTimerPlan(seconds: 2).cameraOnly && SelfTimerPlan(seconds: 2).watchSeconds == 0, "2 s is the camera's timer alone")
check(SelfTimerPlan(seconds: 10).watchSeconds == 8 && !SelfTimerPlan(seconds: 10).cameraOnly, "10 s: watch counts 8, camera 2")
check(SelfTimerPlan(seconds: 1).totalSeconds == 2 && SelfTimerPlan(seconds: 99).totalSeconds == 30, "self-timer is kept to 2–30 s")

// Self-timer flow without Bluetooth (main run loop drives the countdown task).
MainActor.assumeIsolated {
    let offline = CameraRemote(defaults: defaults)
    check(offline.timerSeconds == 2, "self-timer starts at 2 s")
    offline.timerSeconds = 45
    check(offline.timerSeconds == 30 && CameraRemote(defaults: defaults).timerSeconds == 30,
          "self-timer is clamped to 30 s and remembered")
    offline.selectMode(.timer)
    offline.timerSeconds = 2
    offline.shutterTapped()
    check(offline.countdown == nil && offline.statusMessage != nil,
          "2 s timer waits for the camera before starting")

    let remote = CameraRemote.preview(.ready, shotMode: .timer)
    var lines: [String] = []
    remote.log = { lines.append($0) }
    remote.timerSeconds = 5
    remote.shutterDown()
    check(remote.countdown == nil, "timer does not start on touch down")
    remote.shutterUp()
    remote.shutterTapped()
    check(remote.countdown?.phase == .watch && remote.countdown?.total == 5 && remote.countdownSecondsLeft == 5,
          "5 s timer: a tap starts the watch countdown")
    remote.shutterTapped()
    check(remote.countdown == nil && remote.countdownSecondsLeft == nil && lines.contains("self-timer cancelled"),
          "a second tap cancels it")

    // Changing the delay to 2 s mid-count must not turn the cancel tap into a camera press.
    remote.shutterTapped()
    remote.timerSeconds = 2
    remote.shutterTapped()
    check(remote.countdown == nil && lines.filter { $0 == "self-timer cancelled" }.count == 2,
          "a tap still cancels after the delay setting changed mid-count")

    remote.timerSeconds = 4
    remote.shutterTapped()
    RunLoop.main.run(until: Date().addingTimeInterval(1.3))
    check(remote.countdown?.phase == .watch && remote.countdownSecondsLeft == 3, "a second later, 3 s are left")
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
    check(remote.countdown == nil && lines.contains { $0.hasPrefix("self-timer stopped: camera not connected") },
          "without a camera the timer stops at the hand-off instead of queueing a late shot")
    check(remote.pressCount == 0, "no press is counted when the hand-off fails")
    check(remote.statusMessage == "Timer interrupted · Camera disconnected",
          "timer result explains the disconnected hand-off")
}
defaults.removePersistentDomain(forName: suite)

// Block the main actor during a timer sleep. The timer wakes 1.2 s late,
// so it must miss its deadline *before* trying the disconnected preview link.
MainActor.assumeIsolated {
    let timer = CameraRemote.preview(.ready, shotMode: .timer, timerSeconds: 3)
    timer.shutterTapped()
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    Thread.sleep(forTimeInterval: 1.95)
    RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    check(!timer.programRunning && timer.pressCount == 0 &&
          timer.statusMessage == "Timer interrupted · Watch missed the shutter deadline",
          "a delayed wakeup never hands a stale self-timer shot to Bluetooth")
}

// Time-lapse settings and plans.
check(ShotChoices.snap(7, to: ShotChoices.intervalSeconds) == 6,
      "values snap to the nearest choice")
check(IntervalPlan(intervalSeconds: 10, shots: 30).runSeconds == 290,
      "30 shots every 10 s run 4:50 min")
check(IntervalPlan(intervalSeconds: 60, shots: 100).runSeconds == 5940,
      "100 shots a minute apart have 99 intervals")
check(ShotTime.text(45) == "45 s" && ShotTime.text(90) == "1:30 min" && ShotTime.text(600) == "10 min"
      && ShotTime.clock(42) == "42" && ShotTime.clock(125) == "2:05", "durations read as the watch shows them")
check(ShotMode.interval.protocolMode == .immediate,
      "time-lapse uses plain shutter presses")
MainActor.assumeIsolated {
    let remote = CameraRemote(defaults: defaults)
    var lines: [String] = []
    remote.log = { lines.append($0) }
    check(remote.intervalSeconds == 5 && remote.intervalShots == 30,
          "time-lapse starts at 30 shots every 5 s")
    remote.intervalSeconds = 7
    check(remote.intervalSeconds == 6 && CameraRemote(defaults: defaults).intervalSeconds == 6,
          "time-lapse settings snap to their choices and are remembered")
    remote.selectMode(.interval)
    remote.shutterTapped()
    check(remote.intervalRun == nil && !remote.programRunning && lines.contains("time-lapse needs the camera connected"),
          "time-lapse does not start without a camera")
    let lapse = CameraRemote.preview(.ready, shotMode: .interval, intervalTaken: 12)
    check(lapse.intervalRun?.taken == 12 && lapse.programRunning, "preview can show a running time-lapse")
}
defaults.removePersistentDomain(forName: suite)

MainActor.assumeIsolated {
    defaults.set("bulb", forKey: "TriggerKit.shotMode")
    check(CameraRemote(defaults: defaults).shotMode == .photo,
          "saved Bulb selections open in Photo after upgrade")
}
defaults.removePersistentDomain(forName: suite)

// Exposure control address parsing (no network).
check(CameraEndpoint("192.168.1.60").map { $0.host == "192.168.1.60" && $0.port == 443 } == true
      && CameraEndpoint(" 10.0.0.5:8081 ").map { $0.port == 8081 } == true
      && CameraEndpoint("") == nil && CameraEndpoint("cam:abc") == nil,
      "camera address: HTTPS port 443 by default, host:port accepted, junk rejected")
check(CameraEndpoint("[fe80::1]:8081").map { $0.host == "fe80::1" && $0.port == 8081 } == true
      && CameraEndpoint("fe80::1").map { $0.host == "fe80::1" && $0.port == 443 } == true
      && CameraEndpoint("[fe80::1]x") == nil, "camera address: IPv6 with and without brackets")
MainActor.assumeIsolated {
    let remote = CameraRemote(defaults: defaults)
    remote.selectMode(.photo)
    let photo = remote.usesTapOnly
    remote.selectMode(.timer)
    remote.timerSeconds = 2
    let timer2 = remote.usesTapOnly
    remote.timerSeconds = 5
    let timer5 = remote.usesTapOnly
    remote.selectMode(.interval)
    let lapse = remote.usesTapOnly
    remote.selectMode(.video)
    let video = remote.usesTapOnly
    check(!photo && timer2 && timer5 && lapse && video,
          "only photo follows touch down; every program and video require a completed tap")
}
defaults.removePersistentDomain(forName: suite)

check(CCAPIDisplay.text(.afoperation, "servo") == "Servo" && CCAPIDisplay.text(.afmethod, "flexible_zone_2") == "Zone 2"
      && CCAPIDisplay.text(.tracking, "enable") == "On" && CCAPIDisplay.text(.picturestyle, "userdef2") == "User 2"
      && CCAPIDisplay.text(.wb, "colortemp") == "Kelvin" && CCAPIDisplay.text(.colortemperature, "5600") == "5600 K",
      "focus and colour values read as the camera menus name them")

runCCAPIChecks()
MainActor.assumeIsolated { checkSettingSteps() }

print("\(checks - failures)/\(checks) checks passed")
exit(failures == 0 ? 0 : 1)
