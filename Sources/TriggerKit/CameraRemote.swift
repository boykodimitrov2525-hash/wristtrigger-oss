import Combine
import CoreBluetooth
import Foundation

/// Acts as a Canon BR-E1 remote over Bluetooth LE: pairs with one camera,
/// reconnects to it, and sends shutter, focus and video presses.
///
/// Call `start()` once. Forward scene changes to suspend() and resume().
/// All work runs on the main queue.
@MainActor
public final class CameraRemote: NSObject, ObservableObject {
    public enum Status: Equatable, Sendable {
        case starting
        case bluetoothOff
        case bluetoothUnauthorized
        case bluetoothUnsupported
        case notPaired
        case searching      // scanning for a camera on its remote pairing screen
        case connecting     // waiting for the camera; resolves when it is on and in range
        case ready
        case failed(title: String, detail: String)
    }

    @Published public private(set) var status: Status = .starting
    @Published public private(set) var cameraName: String?
    /// Full presses sent. Without a Bluetooth write response, delivery is unconfirmed.
    /// The watch UI plays a haptic on each change.
    @Published public private(set) var pressCount = 0
    /// Successful Bluetooth control write responses, including releases. The Mac probe
    /// uses this separately from pressCount so an unacknowledged write never passes.
    public private(set) var acknowledgedControlWrites = 0
    /// True while the camera's focus button is held down, including the minimum hold.
    @Published public private(set) var focusActive = false
    @Published public private(set) var statusMessage: String?
    @Published public private(set) var photoQueued = false
    @Published public private(set) var photoHeld = false
    @Published public private(set) var lastIntervalRun: IntervalRun?
    @Published public private(set) var videoCommandPending = false
    @Published public private(set) var recordingUncertain = false
    @Published public private(set) var recordingFailure: String?
    private var videoWiFiConnection: UUID?
    /// When the app last started video recording. The camera does not report its
    /// recording state, so this is counted from presses and can drift (card full,
    /// stopped on the camera, a press the camera ignored). `clearRecordingState()` resets it.
    /// It survives a dropped link, because the camera keeps recording without the remote.
    @Published public private(set) var recordingSince: Date?
    /// The self-timer countdown the app shows, if one runs. For the camera's own 2 s timer it
    /// starts at the release; a longer self-timer starts it at the tap. Cleared when it passes.
    @Published public private(set) var countdown: Countdown?
    /// Whole seconds left in a longer self-timer, for the per-second haptic. Nil otherwise.
    @Published public private(set) var countdownSecondsLeft: Int?
    /// Self-timer delay in Timer mode. 2 s is the camera's own timer; longer delays are
    /// counted on the watch, which then hands the last 2 s to the camera.
    @Published public var timerSeconds: Int {
        didSet {
            let clamped = SelfTimerPlan(seconds: timerSeconds).totalSeconds
            if clamped != timerSeconds { timerSeconds = clamped; return }
            defaults.set(timerSeconds, forKey: Keys.timerSeconds)
        }
    }
    /// Time-lapse: seconds between shots and number of shots. Snapped to `ShotChoices`.
    @Published public var intervalSeconds: Int {
        didSet {
            let snapped = ShotChoices.snap(intervalSeconds, to: ShotChoices.intervalSeconds)
            if snapped != intervalSeconds { intervalSeconds = snapped; return }
            defaults.set(intervalSeconds, forKey: Keys.intervalSeconds)
        }
    }
    @Published public var intervalShots: Int {
        didSet {
            let snapped = ShotChoices.snap(intervalShots, to: ShotChoices.intervalShots)
            if snapped != intervalShots { intervalShots = snapped; return }
            defaults.set(intervalShots, forKey: Keys.intervalShots)
        }
    }
    /// Progress of a running time-lapse; nil otherwise.
    @Published public private(set) var intervalRun: IntervalRun?
    /// True while a self-timer or time-lapse runs. Mode and its settings are locked then.
    public var programRunning: Bool { program != nil || countdown != nil || intervalRun != nil }
    /// Change with selectMode(_:) so an in-progress press always gets its matching release.
    @Published public private(set) var shotMode: ShotMode {
        didSet {
            defaults.set(shotMode.rawValue, forKey: Keys.shotMode)
            if shotMode != oldValue { cancelQueuedPhoto() }
        }
    }
    /// Minimum time every shutter press is held, for taps and Double Tap alike. Holding
    /// the button holds longer. A longer minimum gives a short burst in continuous drive.
    // With @Published, assigning inside didSet runs didSet again, so the clamp
    // assigns only when the value is out of range (one extra pass, then stops).
    @Published public var tapHoldSeconds: Double {
        didSet {
            let clamped = Self.clamp(tapHoldSeconds, to: Self.tapHoldRange)
            if clamped != tapHoldSeconds { tapHoldSeconds = clamped; return }
            defaults.set(tapHoldSeconds, forKey: Keys.tapHold)
        }
    }
    /// The watch is held in the hand a quarter turn round, crown on top, and the screen is
    /// drawn turned to match.
    @Published public var sideways: Bool {
        didSet { defaults.set(sideways, forKey: Keys.sideways) }
    }
    /// Shows the focus trackpad page, which runs the camera's live view over Wi-Fi. Off by
    /// default: live view is the one feature not yet cleared of the camera's Err 70.
    @Published public var focusPageOn: Bool {
        didSet { defaults.set(focusPageOn, forKey: Keys.focusPage) }
    }
    /// Minimum time every AF half press is held.
    @Published public var focusHoldSeconds: Double {
        didSet {
            let clamped = Self.clamp(focusHoldSeconds, to: Self.focusHoldRange)
            if clamped != focusHoldSeconds { focusHoldSeconds = clamped; return }
            defaults.set(focusHoldSeconds, forKey: Keys.focusHold)
        }
    }

    public static let tapHoldRange: ClosedRange<Double> = 0.1...2.0
    public static let focusHoldRange: ClosedRange<Double> = 0.3...3.0

    /// Diagnostic lines (status changes, bytes sent). The Mac probe prints them.
    public var log: ((String) -> Void)?

    /// Exposure control over Wi-Fi. When the Bluetooth remote link is down but the camera
    /// answers over Wi-Fi (the R6 Mark III drops the remote while its Camera Control API is
    /// connected), shutter, AF, video and the programs go through the Camera Control API.
    public weak var wifi: ExposureControl? {
        willSet {
            if let wifi, wifi !== newValue {
                wifi.cancelPendingCommands()
                finishWiFiHold()
                if videoLink == .wifi || videoRequest?.link == .wifi { markRecordingUncertain() }
            }
        }
        didSet {
            // Redraw when Wi-Fi comes or goes: the shutter screen depends on it.
            wifiWatch = wifi?.$reachable.removeDuplicates().sink { [weak self] reachable in
                guard let self else { return }
                if !reachable {
                    self.finishWiFiHold()
                    if self.videoLink == .wifi || self.videoRequest?.link == .wifi {
                        self.markRecordingUncertain()
                    }
                }
                self.objectWillChange.send()
            }
        }
    }
    private var wifiWatch: AnyCancellable?
    /// True when presses go over Wi-Fi: the Bluetooth link is down and the camera answers on Wi-Fi.
    public var usesWiFi: Bool { !suspended && !pairing && !canSend && wifi?.reachable == true }
    public var bluetoothReady: Bool { canSend }
    public var captureReady: Bool { !suspended && (canSend || usesWiFi) }
    public var videoCommandIsStarting: Bool { videoRequest?.start == true }
    public var needsRecordingCheck: Bool {
        recordingUncertain || (canSend && (!bluetoothVideoChecked || videoLink == .wifi))
    }
    public var canSelectMode: Bool {
        !photoHeld && !focusActive && !programRunning && !videoCommandPending
            && !recordingUncertain && recordingSince == nil
    }
    private struct WiFiHold {
        let isShutter: Bool
        let started: Date
        let send: ExposureControl.BoundShutter
    }
    private var wifiHold: WiFiHold?
    private var wifiReleaseTask: Task<Void, Never>?
    private var wifiReleasesInFlight = 0

    public let remoteName: String
    public var isPaired: Bool { previewPaired ?? (savedIdentifier != nil) }
    /// Set only by `preview`, which has no saved camera.
    private var previewPaired: Bool?
    /// True from `pairNewCamera()` until pairing succeeds, fails or is cancelled.
    public var isPairing: Bool { pairing }

    private let defaults: UserDefaults
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var controlCharacteristic: CBCharacteristic?
    @Published private var pairing = false
    private var discoveredName: String?
    private var pairingTimeout: Task<Void, Never>?
    private var setupTimeout: Task<Void, Never>?
    private var shutterGesture = ShutterGestureFilter()
    private var focusGesture = ShutterGestureFilter()
    /// Mode of the shutter press the camera is holding; nil once its release is sent or scheduled.
    private var heldMode: CanonRemoteProtocol.Mode?
    private var shutterPressedAt: Date?
    private var focusPressedAt: Date?
    /// A release delayed to meet the minimum press length. A new press sends it at once instead.
    private var pendingRelease: (task: Task<Void, Never>, byte: UInt8, shutter: Bool)?
    private enum ProgramKind { case selfTimer, interval }
    /// The running self-timer or time-lapse, if any. It owns the shutter.
    private var program: (kind: ProgramKind, task: Task<Void, Never>)?
    private var timerRunID: UUID?
    private var intervalRunID: UUID?
    @Published private var suspended = false
    /// A tap made while reconnecting (for example right after raising the wrist).
    private var queuedPhotoAt: ContinuousClock.Instant?
    private var queuedPhotoExpiry: Task<Void, Never>?
    /// Control bytes written with response and not yet acknowledged, oldest first.
    private var pendingAcks: [(byte: UInt8, video: UUID?, interval: UUID?)] = []
    private enum VideoLink { case bluetooth, wifi }
    private var videoLink: VideoLink?
    private var videoRequest: (id: UUID, start: Bool, link: VideoLink)?
    private var videoTimeout: Task<Void, Never>?
    private var bluetoothVideoChecked = false

    private enum Keys {
        static let identifier = "TriggerKit.cameraIdentifier"
        static let name = "TriggerKit.cameraName"
        static let shotMode = "TriggerKit.shotMode"
        static let tapHold = "TriggerKit.tapHoldSeconds"
        static let focusHold = "TriggerKit.focusHoldSeconds"
        static let sideways = "TriggerKit.sideways"
        static let focusPage = "TriggerKit.focusPageOn"
        static let timerSeconds = "TriggerKit.timerSeconds"
        static let intervalSeconds = "TriggerKit.intervalSeconds"
        static let intervalShots = "TriggerKit.intervalShots"
    }

    private static func stored(_ defaults: UserDefaults, _ key: String, default value: Int, in list: [Int]) -> Int {
        ShotChoices.snap(defaults.object(forKey: key) == nil ? value : defaults.integer(forKey: key), to: list)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
    }

    private static func stored(_ defaults: UserDefaults, _ key: String, default value: Double,
                               in range: ClosedRange<Double>) -> Double {
        defaults.object(forKey: key) == nil ? value : clamp(defaults.double(forKey: key), to: range)
    }

    private static let serviceID = CBUUID(string: CanonRemoteProtocol.serviceUUID)
    private static let identifyID = CBUUID(string: CanonRemoteProtocol.identifyCharacteristicUUID)
    private static let controlID = CBUUID(string: CanonRemoteProtocol.controlCharacteristicUUID)
    private static let pairingSearchSeconds: Double = 60
    private static let setupSeconds: Double = 15
    private static let queuedTapSeconds: TimeInterval = 5

    public init(remoteName: String = "WristTrigger", defaults: UserDefaults = .standard) {
        self.remoteName = remoteName
        self.defaults = defaults
        self.shotMode = ShotMode(rawValue: defaults.string(forKey: Keys.shotMode) ?? "") ?? .photo
        self.tapHoldSeconds = Self.stored(defaults, Keys.tapHold, default: 0.2, in: Self.tapHoldRange)
        self.focusHoldSeconds = Self.stored(defaults, Keys.focusHold, default: 0.6, in: Self.focusHoldRange)
        self.sideways = defaults.bool(forKey: Keys.sideways)
        self.focusPageOn = defaults.bool(forKey: Keys.focusPage)
        self.timerSeconds = defaults.object(forKey: Keys.timerSeconds) == nil
            ? SelfTimerPlan.cameraSeconds
            : SelfTimerPlan(seconds: defaults.integer(forKey: Keys.timerSeconds)).totalSeconds
        self.intervalSeconds = Self.stored(defaults, Keys.intervalSeconds, default: 5, in: ShotChoices.intervalSeconds)
        self.intervalShots = Self.stored(defaults, Keys.intervalShots, default: 30, in: ShotChoices.intervalShots)
        self.cameraName = defaults.string(forKey: Keys.name)
        super.init()
    }

    /// A remote with a fixed status and no Bluetooth, for UI rendering.
    /// `countdownLeft` shows a running self-timer with that
    /// many seconds to go; `intervalTaken` shows a running time-lapse.
    public static func preview(_ status: Status, cameraName: String? = "Canon EOS R6 Mark III",
                               shotMode: ShotMode = .photo, recordingFor seconds: TimeInterval? = nil,
                               timerSeconds: Int = SelfTimerPlan.cameraSeconds,
                               countdownLeft: TimeInterval? = nil,
                               intervalSeconds: Int = 5, intervalShots: Int = 30, intervalTaken: Int? = nil) -> CameraRemote {
        let remote = CameraRemote(defaults: UserDefaults(suiteName: "TriggerKit.preview") ?? .standard)
        remote.status = status
        remote.cameraName = cameraName
        remote.previewPaired = cameraName != nil
        remote.shotMode = shotMode
        remote.timerSeconds = timerSeconds
        remote.intervalSeconds = intervalSeconds
        remote.intervalShots = intervalShots
        remote.recordingSince = seconds.map { Date().addingTimeInterval(-$0) }
        if let left = countdownLeft {
            let phase: Countdown.Phase = left > Double(SelfTimerPlan.cameraSeconds) ? .watch : .camera
            remote.countdown = Countdown(end: Date().addingTimeInterval(left), total: Double(timerSeconds), phase: phase)
        }
        if let taken = intervalTaken {
            let interval = Double(remote.intervalSeconds)
            remote.intervalRun = IntervalRun(taken: taken, total: remote.intervalShots, interval: interval,
                                             nextShot: Date().addingTimeInterval(interval * 0.6))
        }
        return remote
    }

    // MARK: Lifecycle

    public func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    /// Stop pending shots and release held controls before the host loses the foreground.
    /// A delay already sent to the camera cannot be recalled. Never toggle recording here.
    public func suspend() {
        guard !suspended else { return }
        suspended = true
        cancelQueuedPhoto()
        let handedOff = countdown?.phase == .camera
        stopProgram("stopped: app inactive", haptic: nil)
        if handedOff { statusMessage = "Timer interrupted · Check camera" }
        wifi?.cancelPendingCommands()
        releaseControls()
        if videoCommandPending || recordingSince != nil { markRecordingUncertain() }
        bluetoothVideoChecked = false
    }

    /// Call when the app becomes active again. Interrupted programs never restart.
    public func resume() {
        suspended = false
        wifi?.probe()
        guard !pairing else { return }
        reconnect()
    }

    public enum PairingResult: Equatable, Sendable {
        case started
        case bluetoothUnavailable
        case confirmWiFiRemoval
    }

    /// Pairs with the first camera found on its wireless remote pairing screen.
    /// When Wi-Fi is configured, wait for Bluetooth and ask before discarding the
    /// old connection. Cancelling a confirmed search cannot restore that connection.
    @discardableResult
    public func pairNewCamera(clearingWiFi: Bool = false) -> PairingResult {
        if let wifi, !wifi.address.isEmpty {
            switch status {
            case .starting, .bluetoothOff, .bluetoothUnauthorized, .bluetoothUnsupported:
                return .bluetoothUnavailable
            default: break
            }
            if let central, central.state != .poweredOn { return .bluetoothUnavailable }
            guard clearingWiFi else { return .confirmWiFiRemoval }
        }
        stopProgram("stopped: pairing a camera", haptic: nil)
        dropConnection()
        wifi?.forgetCamera()
        confirmRecording(onCamera: false)
        pairing = true
        if central?.state == .poweredOn { beginScan() }  // otherwise continues in handleState
        return .started
    }

    public func cancelPairing() {
        guard pairing else { return }
        endPairing()
        dropConnection()
        // Preserve the radio's error message instead of offering a search that cannot run.
        switch status {
        case .bluetoothOff, .bluetoothUnauthorized, .bluetoothUnsupported, .starting: return
        default: isPaired ? reconnect() : setStatus(.notPaired)
        }
    }

    public func reconnect() {
        guard let central, central.state == .poweredOn else { return }
        guard let id = savedIdentifier else { return setStatus(.notPaired) }
        if peripheral?.state == .connected, controlCharacteristic != nil, status == .ready { return }
        guard let target = peripheral ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            return fail("Pair again", "This watch no longer knows the camera.")
        }
        attach(target)
        setStatus(.connecting)
        central.connect(target, options: nil)  // no timeout: completes when the camera is reachable
    }

    /// Removes the saved camera from this app. The camera keeps its own entry until you clear it there.
    public func forget() {
        stopProgram("stopped: camera forgotten", haptic: nil)
        endPairing()
        dropConnection()
        wifi?.forgetCamera()
        defaults.removeObject(forKey: Keys.identifier)
        defaults.removeObject(forKey: Keys.name)
        cameraName = nil
        if previewPaired != nil { previewPaired = false }
        confirmRecording(onCamera: false)
        if central == nil || central?.state == .poweredOn { setStatus(.notPaired) }
    }

    // MARK: Buttons

    public func shutterDown() {
        guard !suspended, !usesTapOnly else { return }
        shutterGesture.touchDown().map(performShutter)
    }

    public func shutterUp() {
        guard !usesTapOnly else { return }
        shutterGesture.touchUp().map(performShutter)
    }

    /// The completed shutter action. Photo also accepts hold and Double Tap.
    public func shutterAction() {
        guard !suspended else { return }
        if usesTapOnly { shutterTapped() }
        else { shutterGesture.buttonAction().map(performShutter) }
    }

    /// True when the shutter starts or stops a program (longer self-timer, time-lapse)
    /// instead of pressing the camera's button. The UI then reacts only to a completed tap
    /// (`shutterTapped()`), so a page swipe that starts on the button does nothing.
    public var usesTapOnly: Bool {
        if program != nil { return true }
        switch shotMode {
        case .timer, .interval, .video: return true
        case .photo: return false
        }
    }

    /// A completed tap in a program mode: starts the program, or stops the running one.
    public func shutterTapped() {
        guard !suspended else { return }
        if let running = program {
            switch running.kind {
            case .selfTimer:
                // Once the camera has the delay press it can't be called back.
                if countdown?.phase == .watch { stopProgram("self-timer cancelled", haptic: .cancelled) }
            case .interval:
                stopProgram("time-lapse stopped", haptic: .cancelled)
            }
            return
        }
        if shotMode == .video { toggleVideo(); return }
        if shotMode == .photo { shutterAction(); return }
        guard prepareShutter() else { return }
        statusMessage = nil
        switch shotMode {
        case .timer: startSelfTimer()
        case .interval: startInterval()
        case .photo, .video: break
        }
    }

    /// Half press while held. Ignored while a shutter press is held, so it cannot cut a burst short.
    public func focusDown() {
        guard !suspended else { return }
        focusGesture.touchDown().map(performFocus)
    }
    public func focusUp() { focusGesture.touchUp().map(performFocus) }
    public func focusAction() {
        guard !suspended else { return }
        focusGesture.buttonAction().map(performFocus)
    }

    /// Clears the recording indicator when the camera is not actually recording.
    public func clearRecordingState() {
        confirmRecording(onCamera: false)
    }

    public func confirmRecording(onCamera recording: Bool) {
        // Keep the manual stop confirmation available while disconnected. A
        // new link must never inherit authority to stop a previous recording.
        if recording && !captureReady {
            markRecordingUncertain()
            return
        }
        cancelVideoRequest()
        recordingUncertain = false
        recordingFailure = nil
        videoWiFiConnection = recording && !canSend ? wifi?.connectionID : nil
        bluetoothVideoChecked = canSend
        videoLink = recording ? (canSend ? .bluetooth : .wifi) : nil
        recordingSince = recording ? (recordingSince ?? Date()) : nil
        statusMessage = nil
    }

    public func acknowledgeProgramResult() {
        guard !programRunning, !videoCommandPending, !recordingUncertain else { return }
        statusMessage = nil
        lastIntervalRun = nil
    }

    public func selectMode(_ mode: ShotMode) {
        guard canSelectMode else { return }
        clearQueuedPhoto()
        finishWiFiHold()
        releaseBluetoothFocusNow()
        shotMode = mode
        lastIntervalRun = nil
        statusMessage = nil
    }

    public func cancelQueuedPhoto() {
        let wasQueued = photoQueued
        clearQueuedPhoto()
        if wasQueued { statusMessage = "Photo canceled" }
    }

    private func clearQueuedPhoto() {
        queuedPhotoExpiry?.cancel()
        queuedPhotoExpiry = nil
        queuedPhotoAt = nil
        photoQueued = false
    }

    private func cancelVideoRequest() {
        videoTimeout?.cancel()
        videoTimeout = nil
        videoRequest = nil
        videoCommandPending = false
    }

    private func markRecordingUncertain() {
        cancelVideoRequest()
        recordingUncertain = true
        bluetoothVideoChecked = false
        videoLink = nil
        statusMessage = "Check recording on camera"
    }

    private func finishVideo(_ id: UUID, accepted: Bool) {
        guard let request = videoRequest, request.id == id else { return }
        guard accepted else { markRecordingUncertain(); Haptic.failed.play(); return }
        cancelVideoRequest()
        recordingUncertain = false
        recordingFailure = nil
        if !request.start { videoWiFiConnection = nil }
        videoLink = request.start ? request.link : nil
        recordingSince = request.start ? Date() : nil
        statusMessage = request.start ? "Start command sent" : "Stop command sent"
    }

    /// Explicit CCAPI Stop never falls back to Bluetooth's recording toggle.
    public var canSendRecoveryStop: Bool {
        !suspended && recordingUncertain && !videoCommandPending && wifi?.reachable == true
            && videoWiFiConnection != nil && videoWiFiConnection == wifi?.connectionID
    }

    public func sendRecoveryStop() {
        guard canSendRecoveryStop, let wifi else { return }
        let id = UUID()
        videoRequest = (id, false, .wifi)
        videoCommandPending = true
        statusMessage = "Sending stop…"
        sendWiFiVideo(on: wifi, id: id, start: false)
    }

    private func sendWiFiVideo(on wifi: ExposureControl, id: UUID, start: Bool) {
        recordingFailure = nil
        wifi.record(start: start, failed: { [weak self] reason in
            guard let self, self.videoRequest?.id == id else { return }
            self.recordingFailure = reason
        }, done: { [weak self] accepted in
            self?.finishVideo(id, accepted: accepted)
        })
    }

    private func toggleVideo() {
        guard !videoCommandPending else { return }
        guard captureReady else { statusMessage = "Reconnect, then tap again"; return }
        guard !needsRecordingCheck else { statusMessage = "Check recording on camera"; return }
        guard prepareShutter() else { return }
        let request = (id: UUID(), start: recordingSince == nil, link: usesWiFi ? VideoLink.wifi : .bluetooth)
        videoRequest = request
        videoCommandPending = true
        statusMessage = request.start ? "Sending start…" : "Sending stop…"
        if request.link == .wifi, let wifi {
            videoWiFiConnection = wifi.connectionID
            sendWiFiVideo(on: wifi, id: request.id, start: request.start)
        } else {
            sendPress(CanonRemoteProtocol.pressByte(.release, mode: .movie), video: request.id)
            scheduleRelease(CanonRemoteProtocol.releaseByte(mode: .movie), after: tapHoldSeconds, shutter: true)
            if videoRequest != nil {
                videoTimeout = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.finishVideo(request.id, accepted: false)
                }
            }
        }
    }

    private var canSend: Bool {
        peripheral?.state == .connected && controlCharacteristic != nil && status == .ready
    }

    private func performShutter(_ output: ShutterGestureFilter.Output) {
        if output == .release {
            photoHeld = false
            if wifiHold?.isShutter == true { endWiFiHold(after: tapHoldSeconds) }
            else { releaseShutter() }
            return
        }
        guard prepareShutter() else { return }
        if usesWiFi, let wifi, let send = wifi.boundShutter() {
            if photoQueued { clearQueuedPhoto() }
            let connection = wifi.connectionID
            let completed: @MainActor (Bool) -> Void = { [weak self] ok in
                guard let self, !self.suspended, self.wifi?.connectionID == connection else { return }
                self.noteWiFiShot(ok)
            }
            statusMessage = nil
            if output == .press {
                photoHeld = true
                wifiHold = WiFiHold(isShutter: true, started: Date(), send: send)
                send(.fullPress(af: false), completed)
            } else {
                wifi.shoot(done: completed)
            }
        } else if canSend {
            photoHeld = output == .press
            pressShutter(shotMode.protocolMode)
            if output == .pressAndRelease { releaseShutter() }
        } else if shotMode == .photo {
            queuePhoto()
        } else {
            log?("not connected, dropped press")
            statusMessage = "Reconnect, then tap again"
        }
    }

    private func noteWiFiShot(_ accepted: Bool) {
        if accepted { pressCount += 1 }
        statusMessage = accepted ? "Shutter command accepted" : "Shot not confirmed"
    }

    /// The release clears both CCAPI buttons. Send it before another full press,
    /// or it would release the newer shot instead of the earlier AF hold.
    private func prepareShutter() -> Bool {
        guard heldMode == nil, wifiHold?.isShutter != true || wifiReleaseTask != nil else { return false }
        finishWiFiHold()
        releaseBluetoothFocusNow()
        guard !canSend || wifiReleasesInFlight == 0 else {
            statusMessage = "Finishing Wi-Fi release. Tap again."
            return false
        }
        return true
    }

    private func endWiFiHold(after minimum: TimeInterval) {
        guard let hold = wifiHold, wifiReleaseTask == nil else { return }
        let remaining = minimum - Date().timeIntervalSince(hold.started)
        guard remaining > 0 else { finishWiFiHold(); return }
        wifiReleaseTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finishWiFiHold()
        }
    }

    private func finishWiFiHold() {
        guard let hold = wifiHold else { return }
        wifiReleaseTask?.cancel()
        wifiReleaseTask = nil
        wifiHold = nil
        if hold.isShutter { photoHeld = false } else { focusActive = false }
        wifiReleasesInFlight += 1
        hold.send(.release) { [weak self] ok in
            guard let self else { return }
            self.wifiReleasesInFlight -= 1
            if !ok { self.statusMessage = "Release not confirmed. Check camera." }
        }
    }

    /// Reconnect may replay one visible, cancelable photo. Movie toggles and
    /// program starts always need a fresh press on a live link.
    private func queuePhoto() {
        guard isPaired, !pairing, status == .connecting else {
            log?("not connected, dropped press")
            statusMessage = "Camera not ready"
            return
        }
        clearQueuedPhoto()
        queuedPhotoAt = .now
        photoQueued = true
        statusMessage = "Photo queued"
        log?("queued press until the camera is back")
        queuedPhotoExpiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.queuedTapSeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.clearQueuedPhoto()
            self.statusMessage = "Photo expired"
        }
    }

    private func pressShutter(_ mode: CanonRemoteProtocol.Mode, interval: UUID? = nil) {
        if interval == nil { statusMessage = nil }
        sendPress(CanonRemoteProtocol.pressByte(.release, mode: mode), interval: interval)
        heldMode = mode
        shutterPressedAt = Date()
    }

    /// Sends the shutter release, but not before the minimum press length.
    private func releaseShutter() {
        guard let mode = heldMode else { return }  // the press was queued or never sent
        heldMode = nil
        let release = CanonRemoteProtocol.releaseByte(mode: mode)
        let remaining = tapHoldSeconds - Date().timeIntervalSince(shutterPressedAt ?? .distantPast)
        remaining > 0 ? scheduleRelease(release, after: remaining, shutter: true) : send(release)
    }

    /// One full shutter press and release, as a tap.
    private func tapShutter(interval: UUID? = nil) {
        pressShutter(.immediate, interval: interval)
        releaseShutter()
    }

    // MARK: Self-timer

    /// A hand-off this late means the app was suspended; firing then would surprise.
    private static let lateHandOffSeconds: TimeInterval = 0.75
    /// Allow a short grace period for the final write acknowledgement.
    private static let tailSeconds: TimeInterval = 0.5
    /// The delay press needs only a short hold; the camera counts its 2 s from the release.
    private static let delayPressSeconds: TimeInterval = 0.1

    /// Counts the watch's part of a longer self-timer, then sends the camera's delay press,
    /// which fires about 2 s after its release. The watch must remain active until hand-off.
    private func startSelfTimer() {
        let plan = SelfTimerPlan(seconds: timerSeconds)
        guard captureReady || (status == .ready && !plan.cameraOnly) else {
            statusMessage = "Reconnect, then tap again"
            return
        }
        let start = Date()
        let startedAt = ContinuousClock.now
        let runID = UUID()
        timerRunID = runID
        let total = Double(plan.totalSeconds)
        // Bluetooth: release the delay press so the camera's 2 s end at the total delay.
        // Wi-Fi has no delayed press: the watch counts it all and shoots at the end.
        let overWiFi = usesWiFi
        let timerCamera = wifi
        let timerConnection = timerCamera?.connectionID
        let handOffAt = overWiFi ? total : max(0, Double(plan.watchSeconds) - Self.delayPressSeconds)
        clearQueuedPhoto()
        countdown = Countdown(end: start.addingTimeInterval(total), total: total, phase: .watch)
        countdownSecondsLeft = plan.totalSeconds
        log?("self-timer \(plan.totalSeconds) s started\(overWiFi ? " (Wi-Fi)" : "")")
        // Tick at each whole second, hand off just before the camera's last 2 s, finish after the shot.
        var steps: [(at: TimeInterval, left: Int?)] = (1..<plan.totalSeconds).map { (Double($0), plan.totalSeconds - $0) }
        steps.append((handOffAt, nil))
        steps.sort { $0.at < $1.at }
        let task = Task { [weak self] in
            for step in steps {
                let due = startedAt.advanced(by: .seconds(step.at))
                try? await Task.sleep(until: due, clock: .continuous)
                guard !Task.isCancelled, let self, self.timerRunID == runID else { return }
                // Measure lateness after the sleep, including time spent suspended or
                // waiting for the main actor. Never replay expired ticks or shots.
                let late = due.duration(to: .now) > .seconds(Self.lateHandOffSeconds)
                if let left = step.left {
                    if late { continue }
                    self.countdownSecondsLeft = left
                    (left <= 3 ? Haptic.finalTick : Haptic.tick).play()
                } else if late {
                    self.stopProgram("self-timer stopped: shutter deadline missed",
                                     haptic: .failed, timerFailure: "Watch missed the shutter deadline")
                    return
                } else if overWiFi {
                    guard let timerCamera, self.wifi === timerCamera, timerCamera.connectionID == timerConnection,
                          timerCamera.reachable else {
                        self.stopProgram("self-timer stopped: camera Wi-Fi unavailable at hand-off", haptic: .failed,
                                         timerFailure: "Camera Wi-Fi unavailable")
                        return
                    }
                    self.countdown?.phase = .camera
                    let accepted = await timerCamera.scheduledPhoto(
                        notAfter: start.addingTimeInterval(total + Self.lateHandOffSeconds))
                    guard !Task.isCancelled, self.timerRunID == runID else { return }
                    guard accepted else {
                        self.stopProgram("self-timer stopped: shutter command unconfirmed", haptic: .failed,
                                         timerFailure: "Shutter command unconfirmed")
                        return
                    }
                    self.pressCount += 1
                    self.statusMessage = "Shutter command sent"
                } else {
                    guard self.handOffToCamera() else { return }
                }
            }
            try? await Task.sleep(until: startedAt.advanced(by: .seconds(total + Self.tailSeconds)), clock: .continuous)
            guard !Task.isCancelled, let self else { return }
            if self.statusMessage == nil { self.statusMessage = "Timer ended · Check camera" }
            self.finishProgram()
        }
        program = (.selfTimer, task)
    }

    /// Sends the camera's delay press. Returns false, and stops the timer, if the camera is
    /// not connected: a press queued for later would fire at an unexpected time.
    private func handOffToCamera() -> Bool {
        guard canSend else {
            stopProgram("self-timer stopped: camera not connected at the hand-off", haptic: .failed,
                        timerFailure: "Camera disconnected")
            return false
        }
        countdown?.phase = .camera
        log?("self-timer: camera takes the last \(SelfTimerPlan.cameraSeconds) s")
        sendPress(CanonRemoteProtocol.pressByte(.release, mode: .delay))
        scheduleRelease(CanonRemoteProtocol.releaseByte(mode: .delay), after: Self.delayPressSeconds, shutter: true)
        statusMessage = "Shutter command sent"
        return true
    }

    // MARK: Time-lapse

    /// Takes `intervalShots` photos, one every `intervalSeconds`, the first at once. `taken`
    /// counts presses the camera acknowledged. A shot due while the camera is away is
    /// missed; after a suspension the run skips the shots it slept through (one buzz) and
    /// keeps its schedule.
    private func startInterval() {
        guard canSend || usesWiFi else {
            statusMessage = "Reconnect, then tap again"
            log?("time-lapse needs the camera connected")
            Haptic.failed.play()
            return
        }
        let plan = IntervalPlan(intervalSeconds: intervalSeconds, shots: intervalShots)
        let interval = Double(plan.intervalSeconds)
        // Keep the entire run on its original transport and camera. A reconnect
        // must never redirect a programmed sequence to another camera.
        let intervalCamera = usesWiFi ? wifi : nil
        let intervalConnection = intervalCamera?.connectionID
        let bluetoothID = peripheral?.identifier
        let start = Date()
        clearQueuedPhoto()
        lastIntervalRun = nil
        let runID = UUID()
        intervalRunID = runID
        intervalRun = IntervalRun(total: plan.shots, interval: interval, nextShot: start)
        log?("time-lapse: \(plan.shots) shots every \(plan.intervalSeconds) s")
        let task = Task { [weak self] in
            var index = 0
            while index < plan.shots {
                let due = start.addingTimeInterval(Double(index) * interval)
                let wait = due.timeIntervalSinceNow
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, let self, self.intervalRunID == runID else { return }
                if let camera = intervalCamera,
                   self.wifi !== camera || camera.connectionID != intervalConnection {
                    self.stopProgram("time-lapse stopped: camera changed", haptic: .failed)
                    return
                }
                let late = -due.timeIntervalSinceNow
                let tolerance = min(Self.lateHandOffSeconds, interval / 2)
                if late > tolerance {
                    // Slept through this shot and maybe more: skip them all at once.
                    let skipped = min(plan.shots - index, Int(late / interval) + 1)
                    self.intervalRun?.missed += skipped
                    self.log?("time-lapse: \(skipped) shot(s) missed, the app was suspended")
                    Haptic.failed.play()
                    index += skipped
                } else {
                    if intervalCamera == nil, self.canSend, self.peripheral?.identifier == bluetoothID {
                        self.intervalRun?.unconfirmed += 1
                        self.tapShutter(interval: runID)
                    } else if let camera = intervalCamera, camera.reachable {
                        self.intervalRun?.unconfirmed += 1
                        let accepted = await camera.scheduledPhoto(notAfter: due.addingTimeInterval(tolerance))
                        guard !Task.isCancelled, self.intervalRunID == runID else { return }
                        if accepted {
                            self.intervalRun?.unconfirmed -= 1
                            self.intervalRun?.taken += 1
                            self.pressCount += 1
                        } else {
                            self.log?("time-lapse: shot \(index + 1) unconfirmed over Wi-Fi")
                        }
                    } else {
                        self.intervalRun?.missed += 1
                        self.log?("time-lapse: shot \(index + 1) missed, camera not connected")
                        Haptic.failed.play()
                    }
                    index += 1
                }
                self.intervalRun?.nextShot = index < plan.shots ? start.addingTimeInterval(Double(index) * interval) : nil
            }
            // Wait briefly for the last release and its acknowledgement.
            let tail = (self?.tapHoldSeconds ?? 0) + Self.tailSeconds
            try? await Task.sleep(nanoseconds: UInt64(tail * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            let ackDeadline = Date().addingTimeInterval(2)
            while self.pendingAcks.contains(where: { $0.interval == runID }), Date() < ackDeadline {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
            }
            self.log?("time-lapse done: \(self.intervalRun?.taken ?? 0) sent, \(self.intervalRun?.missed ?? 0) missed, \(self.intervalRun?.unconfirmed ?? 0) unconfirmed")
            self.finishProgram()
        }
        program = (.interval, task)
    }

    // MARK: Program control

    /// Stops the current timer or time-lapse.
    private func stopProgram(_ reason: String, haptic: Haptic?, timerFailure: String? = nil) {
        guard let running = program else { return }
        log?(reason)
        switch (running.kind, haptic) {
        case (.selfTimer, .failed?):
            statusMessage = timerFailure.map { "Timer interrupted · \($0)" } ?? "Timer interrupted"
        case (.selfTimer, _): statusMessage = "Timer canceled"
        case (.interval, .failed?): statusMessage = "Time-lapse interrupted"
        case (.interval, _): statusMessage = "Time-lapse stopped"
        }
        haptic?.play()
        finishProgram()
    }

    private func finishProgram() {
        program?.task.cancel()
        program = nil
        timerRunID = nil
        intervalRunID = nil
        countdownSecondsLeft = nil
        countdown = nil
        if let intervalRun {
            lastIntervalRun = intervalRun
            if statusMessage == nil { statusMessage = "Time-lapse ended" }
        }
        intervalRun = nil
    }

    private func performFocus(_ output: ShutterGestureFilter.Output) {
        if output == .release {
            if wifiHold?.isShutter == false { endWiFiHold(after: focusHoldSeconds) }
            else { releaseBluetoothFocus() }
            return
        }
        guard program == nil, !videoCommandPending, heldMode == nil,
              pendingRelease?.shutter != true, wifiHold?.isShutter != true else { return }
        finishWiFiHold()
        if usesWiFi, let wifi, let send = wifi.boundShutter() {
            let connection = wifi.connectionID
            wifiHold = WiFiHold(isShutter: false, started: Date(), send: send)
            focusActive = true
            send(.halfPress(af: true)) { [weak self] ok in
                guard let self, !self.suspended, self.wifi?.connectionID == connection else { return }
                if !ok { self.statusMessage = "AF command not confirmed" }
            }
            if output == .pressAndRelease { endWiFiHold(after: focusHoldSeconds) }
        } else if canSend, wifiReleasesInFlight == 0 {
            releaseBluetoothFocusNow()
            sendPress(CanonRemoteProtocol.pressByte(.focus, mode: .immediate))
            focusPressedAt = Date()
            focusActive = true
            if output == .pressAndRelease { releaseBluetoothFocus() }
        }
    }

    private func releaseBluetoothFocus() {
        guard let pressedAt = focusPressedAt else { return }
        focusPressedAt = nil
        let release = CanonRemoteProtocol.releaseByte(mode: .immediate)
        let remaining = focusHoldSeconds - Date().timeIntervalSince(pressedAt)
        if remaining > 0 {
            scheduleRelease(release, after: remaining, shutter: false)
        } else {
            send(release)
            focusActive = false
        }
    }

    private func releaseBluetoothFocusNow() {
        if focusPressedAt != nil {
            focusPressedAt = nil
            send(CanonRemoteProtocol.releaseByte(mode: .immediate))
            focusActive = false
        } else if pendingRelease?.shutter == false {
            flushPendingRelease()
        }
    }

    // MARK: Writes

    private func sendPress(_ byte: UInt8, video: UUID? = nil, interval: UUID? = nil) {
        flushPendingRelease()
        send(byte, video: video, interval: interval)
    }

    private func scheduleRelease(_ byte: UInt8, after seconds: Double, shutter: Bool) {
        flushPendingRelease()
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pendingRelease = nil
            self.send(byte)
            if !shutter { self.focusActive = false }
        }
        pendingRelease = (task, byte, shutter)
    }

    private func flushPendingRelease() {
        guard let pending = pendingRelease else { return }
        pending.task.cancel()
        pendingRelease = nil
        send(pending.byte)
        if !pending.shutter { focusActive = false }
    }

    private func send(_ byte: UInt8, video: UUID? = nil, interval: UUID? = nil) {
        let hex = String(format: "0x%02X", byte)
        guard let peripheral, let control = controlCharacteristic, peripheral.state == .connected,
              status == .ready else {
            log?("not connected, dropped \(hex)")
            return
        }
        let withResponse = control.properties.contains(.write)
        peripheral.writeValue(Data([byte]), for: control, type: withResponse ? .withResponse : .withoutResponse)
        log?("sent \(hex)\(withResponse ? "" : " (no response)")")
        if withResponse {
            pendingAcks.append((byte, video, interval))
        } else if let video {
            // The camera may have toggled recording. Require an explicit
            // recording check before allowing another toggle.
            finishVideo(video, accepted: false)
        } else {
            noteAccepted(byte, interval: interval)
        }
    }

    /// Count accepted presses. Only a running timer can update its countdown.
    private func noteAccepted(_ byte: UInt8, video: UUID? = nil, interval: UUID? = nil) {
        if byte & CanonRemoteProtocol.Button.release.rawValue != 0 {
            pressCount += 1
            if let interval, interval == intervalRunID {
                intervalRun?.unconfirmed -= 1
                intervalRun?.taken += 1
            }
            if let video { finishVideo(video, accepted: true) }
        }
    }

    // MARK: Internals

    private var savedIdentifier: UUID? {
        defaults.string(forKey: Keys.identifier).flatMap(UUID.init(uuidString:))
    }

    private func setStatus(_ new: Status) {
        guard new != status else { return }
        status = new
        log?("status: \(new)")
        // The Bluetooth link went away: see whether the camera answers over Wi-Fi instead.
        if !suspended, new != .ready { wifi?.probe() }
    }

    private func attach(_ target: CBPeripheral) {
        peripheral = target
        target.delegate = self
    }

    private func beginScan() {
        setStatus(.searching)
        central?.scanForPeripherals(withServices: [Self.serviceID], options: nil)
        pairingTimeout?.cancel()
        pairingTimeout = after(Self.pairingSearchSeconds) { remote in
            guard remote.status == .searching else { return }
            remote.fail("Camera not found", "Open Connect to Wireless Remote on the camera, then search again.")
        }
    }

    private func endPairing() {
        pairing = false
        pairingTimeout?.cancel()
        pairingTimeout = nil
        if central?.isScanning == true { central?.stopScan() }
    }

    /// Forgets everything about the current link: characteristic, queued writes and held buttons.
    private func resetLink() {
        // Resetting the gesture filters below swallows a subsequent finger lift.
        finishWiFiHold()
        if videoLink == .bluetooth || videoRequest?.link == .bluetooth {
            markRecordingUncertain()
        }
        bluetoothVideoChecked = false
        controlCharacteristic = nil
        pendingAcks.removeAll()
        pendingRelease?.task.cancel()
        pendingRelease = nil
        shutterGesture = ShutterGestureFilter()
        focusGesture = ShutterGestureFilter()
        photoHeld = false
        heldMode = nil
        shutterPressedAt = nil
        focusPressedAt = nil
        if wifiHold?.isShutter != false { focusActive = false }
        // Running programs keep their own schedule through short connection drops.
        if program == nil { countdown = nil }
        setupTimeout?.cancel()
        setupTimeout = nil
        // recordingSince stays: the camera keeps recording when the link drops.
    }

    private func releaseControls() {
        finishWiFiHold()
        releaseBluetoothFocusNow()
        if let mode = heldMode {
            heldMode = nil
            send(CanonRemoteProtocol.releaseByte(mode: mode))
        }
        flushPendingRelease()
        shutterPressedAt = nil
        photoHeld = false
        shutterGesture = ShutterGestureFilter()
        focusGesture = ShutterGestureFilter()
    }

    private func dropConnection() {
        releaseControls()
        if let peripheral, peripheral.state != .disconnected {
            central?.cancelPeripheralConnection(peripheral)
        }
        peripheral = nil
        clearQueuedPhoto()
        resetLink()
    }

    private func fail(_ title: String, _ detail: String) {
        stopProgram("stopped: \(title)", haptic: .failed)  // the shutter screen, and its cancel, are gone now
        endPairing()
        dropConnection()
        setStatus(.failed(title: title, detail: detail))
    }

    /// Runs `body` on the main actor after `seconds`, unless cancelled.
    private func after(_ seconds: Double, _ body: @escaping @MainActor (CameraRemote) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            body(self)
        }
    }

    /// Connecting, discovery and identify must finish in time; a pending connect to
    /// a camera that is off is not timed (it starts when the link comes up).
    private func armSetupTimeout() {
        setupTimeout?.cancel()
        setupTimeout = after(Self.setupSeconds) { remote in
            guard remote.status != .ready else { return }
            if remote.pairing {
                remote.fail("Pairing stopped", "The camera stopped answering. Keep its pairing screen open and try again.")
            } else if let target = remote.peripheral {
                remote.log?("setup timed out, reconnecting")
                remote.central?.cancelPeripheralConnection(target)  // disconnect handler reconnects
            }
        }
    }

    private func didIdentify(_ target: CBPeripheral) {
        setupTimeout?.cancel()
        if pairing {
            defaults.set(target.identifier.uuidString, forKey: Keys.identifier)
            let name = discoveredName ?? target.name ?? "Canon camera"
            defaults.set(name, forKey: Keys.name)
            cameraName = name
            endPairing()
        }
        setStatus(.ready)
        if let at = queuedPhotoAt {
            clearQueuedPhoto()
            if !suspended, shotMode == .photo, at.duration(to: .now) < .seconds(Self.queuedTapSeconds),
               prepareShutter() {
                log?("sending queued photo")
                pressShutter(.immediate)
                releaseShutter()
            } else {
                statusMessage = "Photo expired"
            }
        }
    }

    /// Errors after which only a new pairing helps.
    private static func needsNewPairing(_ error: Error?) -> Bool {
        guard let code = (error as? CBError)?.code else { return false }
        return code == .peerRemovedPairingInformation || code == .encryptionTimedOut
    }

    // MARK: Delegate handlers (main queue)

    func handleState(_ state: CBManagerState) {
        if state != .poweredOn {
            cancelQueuedPhoto()
            stopProgram("stopped: Bluetooth is not on", haptic: .failed)
            // CoreBluetooth sends no disconnect callbacks here, and peripherals are invalid after a reset.
            peripheral = nil
            resetLink()
            if central?.isScanning == true { central?.stopScan() }
        }
        switch state {
        case .poweredOn:
            if pairing { beginScan() } else if isPaired { reconnect() } else { setStatus(.notPaired) }
        case .poweredOff:
            setStatus(.bluetoothOff)
        case .unauthorized:
            setStatus(.bluetoothUnauthorized)
        case .unsupported:
            setStatus(.bluetoothUnsupported)
        case .resetting, .unknown:
            setStatus(.starting)
        @unknown default:
            setStatus(.starting)
        }
    }

    private func handleDiscover(_ found: CBPeripheral, advertisedName: String?) {
        guard pairing, status == .searching else { return }
        central?.stopScan()
        pairingTimeout?.cancel()
        discoveredName = advertisedName ?? found.name
        log?("found a nearby Canon remote service")
        attach(found)
        setStatus(.connecting)
        armSetupTimeout()
        central?.connect(found, options: nil)
    }

    private func handleConnect(_ target: CBPeripheral) {
        guard target === peripheral else { return }
        log?("connected, discovering remote service")
        armSetupTimeout()
        target.discoverServices([Self.serviceID])
    }

    private func handleFailToConnect(_ target: CBPeripheral, error: Error?) {
        guard target === peripheral else { return }
        let reason = error?.localizedDescription ?? "unknown error"
        if pairing { return fail("Can't connect", reason) }
        if Self.needsNewPairing(error) { return fail("Pair again", "The camera no longer accepts this remote.") }
        log?("connect failed: \(reason), retrying")
        setStatus(.connecting)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !self.pairing, self.status == .connecting else { return }
            self.reconnect()
        }
    }

    private func handleDisconnect(_ target: CBPeripheral, error: Error?) {
        guard target === peripheral else { return }
        resetLink()
        log?("disconnected\(error.map { ": \($0.localizedDescription)" } ?? "")")
        if pairing { return fail("Pairing stopped", "The camera closed the connection. Try again.") }
        if Self.needsNewPairing(error) { return fail("Pair again", "The camera no longer accepts this remote.") }
        guard isPaired else { return }
        setStatus(.connecting)
        central?.connect(target, options: nil)  // reconnects when the camera comes back
    }

    private func handleServices(_ target: CBPeripheral, error: Error?) {
        guard target === peripheral else { return }
        if let error { return fail("Can't connect", "Service discovery failed: \(error.localizedDescription)") }
        guard let service = target.services?.first(where: { $0.uuid == Self.serviceID }) else {
            return fail("Not a Canon remote link", "This device does not offer Canon's remote service.")
        }
        target.discoverCharacteristics([Self.identifyID, Self.controlID], for: service)
    }

    private func handleCharacteristics(_ target: CBPeripheral, service: CBService, error: Error?) {
        guard target === peripheral else { return }
        if let error { return fail("Can't connect", "Characteristic discovery failed: \(error.localizedDescription)") }
        let characteristics = service.characteristics ?? []
        guard let identify = characteristics.first(where: { $0.uuid == Self.identifyID }),
              let control = characteristics.first(where: { $0.uuid == Self.controlID }) else {
            return fail("Not a Canon remote link", "The camera's remote service is incomplete.")
        }
        let writable: CBCharacteristicProperties = [.write, .writeWithoutResponse]
        guard !identify.properties.isDisjoint(with: writable),
              !control.properties.isDisjoint(with: writable) else {
            return fail("Can't connect", "The camera's remote controls are not writable.")
        }
        controlCharacteristic = control
        let payload = CanonRemoteProtocol.identifyPayload(name: remoteName)
        let withResponse = identify.properties.contains(.write)
        log?("identifying as \(CanonRemoteProtocol.sanitizedName(remoteName))")
        target.writeValue(payload, for: identify, type: withResponse ? .withResponse : .withoutResponse)
        if !withResponse { didIdentify(target) }
    }

    private func handleWrite(_ target: CBPeripheral, characteristic: CBCharacteristic, error: Error?) {
        guard target === peripheral else { return }
        if characteristic.uuid == Self.identifyID {
            if let error {
                let reason = error.localizedDescription
                return pairing
                    ? fail("Camera refused pairing", "\(reason). Keep Connect to Wireless Remote open and try again.")
                    : fail("Camera refused this remote", "\(reason). Pair again if it keeps happening.")
            }
            return didIdentify(target)
        }
        guard characteristic.uuid == Self.controlID else { return }
        let acknowledgement = pendingAcks.isEmpty ? nil : pendingAcks.removeFirst()
        if let error {
            log?("camera rejected write: \(error.localizedDescription)")
            if let video = acknowledgement?.video { finishVideo(video, accepted: false) }
            if let acknowledgement, acknowledgement.video == nil, acknowledgement.interval == nil,
               !programRunning, !suspended {
                statusMessage = "Command rejected. Check camera."
            }
            if let interval = acknowledgement?.interval, interval == intervalRunID {
                intervalRun?.unconfirmed -= 1
                intervalRun?.missed += 1
            }
        } else if let acknowledgement {
            acknowledgedControlWrites += 1
            noteAccepted(acknowledgement.byte, video: acknowledgement.video, interval: acknowledgement.interval)
        }
    }
}

// The central is created with queue: .main. Swift checks that isolation
// at delegate entry, keeping CoreBluetooth objects on the main actor.
extension CameraRemote: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        handleState(state)
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        handleDiscover(peripheral, advertisedName: name)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        handleConnect(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                               error: Error?) {
        handleFailToConnect(peripheral, error: error)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                               error: Error?) {
        handleDisconnect(peripheral, error: error)
    }
}

extension CameraRemote: @preconcurrency CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        handleServices(peripheral, error: error)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                           error: Error?) {
        handleCharacteristics(peripheral, service: service, error: error)
    }

    public func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic,
                           error: Error?) {
        handleWrite(peripheral, characteristic: characteristic, error: error)
    }
}
