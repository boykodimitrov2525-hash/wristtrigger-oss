import Combine
import CoreGraphics
import Foundation
import ImageIO

/// The focus trackpad: moves the camera's AF point over Wi-Fi (Camera Control API) and
/// shows the camera's live view with its AF frames while the focus page is on screen.
///
/// Live view runs only while the page is visible (`setVisible`), about one frame a second,
/// and is switched off again when the page goes away. Moving the point needs live view.
/// It tries to keep the load on the camera low: it starts a second after the page appears
/// and only on a camera that answers, sends at most 2.5 frame requests a second and one AF
/// point move per 0.6 s, backs off when the camera is slow or busy, and gives up after a
/// few failures in a row. A safe request rate isn't known: the R6 Mark III showed Err 70
/// on nights when live view was in use (2026-11-30, 2026-12-01), though the cause found
/// later was a session that didn't begin with the API root (see `CCAPIGate`). On firmware
/// 1.1.2, 45 frames at one a second with one move went through from a Mac (2026-12-01).
@MainActor
public final class FocusControl: ObservableObject {
    public enum State: Equatable, Sendable {
        /// Page not on screen, or no camera address.
        case off
        case starting
        case live
        case failed(String)
    }

    @Published public private(set) var state: State = .off
    /// The latest live view frame.
    @Published public private(set) var image: CGImage?
    /// AF frames from the camera, normalized to 0...1 of the frame (origin top left).
    @Published public private(set) var frames: [CGRect] = []
    /// Where the finger put the point (normalized), shown until the camera reports frames there.
    @Published public private(set) var target: CGPoint?
    @Published public private(set) var pointMessage: String?
    @Published public private(set) var pointIsReadOnly = false
    @Published public private(set) var pointPlaced = false

    public var log: ((String) -> Void)?

    /// Time between live view requests. The R6 Mark III answered in about 0.05 s on good
    /// Wi-Fi from a Mac (2026-12-01, firmware 1.1.2).
    ///
    /// Rates measured from a Mac on firmware 1.1.2 (2026-12-01), a minute each, live view
    /// with AF point moves: 2.8 frames + 1.4 moves a second, all answered; 2.4 frames + 2.4
    /// moves, three frames refused near the end; 3.7 + 3.7, "busy" (503) after 15 s and
    /// live view ended. No camera error in any of them. The numbers here stay under the
    /// first.
    private static let frameInterval: TimeInterval = 0.4
    /// Shortest time between two AF point moves: a dragging finger asks far more often.
    private static let moveInterval: TimeInterval = 0.6
    /// Wait before live view starts, so swiping past the page, or a quick off and on,
    /// sends nothing.
    private static let startDelay: TimeInterval = 1.0
    /// Extra wait after a slow or busy answer.
    private static let backOff: TimeInterval = 2.0
    /// A request slower than this counts as slow.
    private static let slowAnswer: TimeInterval = 1.5
    /// Failures in a row before live view gives up and asks for a tap to retry.
    private static let maxFailures = 3
    /// The R6 Mark III's sensor coordinates, until the camera reports its own.
    private static let defaultSensor = (width: 6960, height: 4640)

    private let exposure: ExposureControl
    private var loop: Task<Void, Never>?
    private var sensor = FocusControl.defaultSensor
    /// The newest point waiting to go out; older ones are dropped (the finger moved on).
    private struct PointRequest {
        let id = UUID()
        let point: CGPoint
        let deadline = Date().addingTimeInterval(2)
    }

    private var pending: PointRequest?
    private var latest: PointRequest?
    private var sentPoint: UUID?
    private var pointExpiry: Task<Void, Never>?
    private var frameExpiry: Task<Void, Never>?
    private var sender: Task<Void, Never>?
    private var isPreview = false
    /// True from the moment a live view start is sent until it is switched off again, so
    /// leaving the page switches it off only when it may be on.
    private var liveViewClient: CanonCCAPIClient?
    /// The focus page is on screen. Live view starts only then.
    private var visible = false
    private var connectionWatch: AnyCancellable?
    private var readinessWatch: AnyCancellable?

    public init(exposure: ExposureControl) {
        self.exposure = exposure
        // End a stream even when the library is used without SwiftUI. Re-entering
        // the same host is a different connection and cannot inherit pending AF.
        connectionWatch = exposure.$connectionID.dropFirst().sink { [weak self] _ in
            self?.setVisible(false)
        }
        readinessWatch = exposure.$reachable.removeDuplicates().dropFirst().sink { [weak self] online in
            guard let self, self.visible else { return }
            if online {
                Task { @MainActor [weak self] in self?.start() }
            } else {
                self.stop()
                self.state = .failed("Camera not reachable over Wi-Fi.")
            }
        }
    }

    /// Fixed content for UI rendering; no network.
    public static func preview(_ state: State, image: CGImage? = nil, frames: [CGRect] = [],
                               target: CGPoint? = nil, readOnly: Bool = false) -> FocusControl {
        let control = FocusControl(exposure: .preview(.ready, address: "192.168.1.50", reachable: true))
        control.isPreview = true
        control.state = state
        control.image = image
        control.frames = frames
        control.target = target
        control.pointIsReadOnly = readOnly
        control.pointPlaced = !readOnly && target == nil && !frames.isEmpty
        return control
    }

    /// Starts live view when the focus page comes on screen; stops it when it leaves.
    public func setVisible(_ visible: Bool) {
        guard !isPreview else { return }
        self.visible = visible
        visible ? start() : stop()
    }

    /// Moves the AF point to a normalized position (0...1, origin top left). Rapid moves
    /// (a dragging finger) are coalesced: only the newest point is sent next.
    public func move(to point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite, state == .live, !pointIsReadOnly, image != nil || isPreview else { return }
        let clamped = CGPoint(x: min(max(point.x, 0), 1), y: min(max(point.y, 0), 1))
        target = clamped
        pointPlaced = false
        guard !isPreview, let client = liveViewClient else { return }
        let request = PointRequest(point: clamped)
        pointMessage = nil
        sentPoint = nil
        latest = request
        pending = request
        pointExpiry?.cancel()
        pointExpiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, self?.latest?.id == request.id else { return }
            self?.clearPoint(message: "AF point unconfirmed")
        }
        guard sender == nil else { return }
        sender = Task { [weak self] in
            defer { if !Task.isCancelled { self?.sender = nil } }
            while !Task.isCancelled, let self, let request = self.pending {
                self.pending = nil
                let (x, y) = Self.sensorPoint(request.point, sensor: self.sensor)
                do {
                    try await client.setAFPoint(x: x, y: y, notAfter: request.deadline)
                    if !Task.isCancelled, self.latest?.id == request.id { self.sentPoint = request.id }
                } catch {
                    guard !Task.isCancelled else { return }
                    self.log?("AF point move failed: \(error)")
                    if Self.endsSession(error) { return self.fail(error) }
                    if case .http(let code, let message)? = error as? CCAPIError,
                       [404, 405, 501].contains(code) || (code == 503 && message == "Mode not supported") {
                        self.pointIsReadOnly = true
                        self.clearPoint()
                    } else if self.latest?.id == request.id {
                        self.clearPoint(message: "AF point unconfirmed")
                    }
                }
                try? await Task.sleep(nanoseconds: UInt64(Self.moveInterval * 1_000_000_000))
            }
        }
    }

    private func clearPoint(message: String? = nil) {
        pointExpiry?.cancel()
        pointExpiry = nil
        pending = nil
        latest = nil
        sentPoint = nil
        target = nil
        pointMessage = message
    }

    /// Starts live view again after a failure (the camera was away or asleep).
    public func retry() {
        guard !isPreview else { return }
        stop()
        start()
    }

    /// Puts the AF point back in the middle of the frame.
    public func center() {
        move(to: CGPoint(x: 0.5, y: 0.5))
    }

    /// A normalized point in the camera's sensor coordinates, as `afframeposition` wants them.
    public nonisolated static func sensorPoint(_ point: CGPoint, sensor: (width: Int, height: Int)) -> (Int, Int) {
        func coordinate(_ fraction: CGFloat, _ length: Int) -> Int {
            guard fraction.isFinite, fraction > 0, length > 0 else { return 0 }
            guard fraction < 1 else { return length }
            return Int(exactly: (fraction * CGFloat(length)).rounded()) ?? length
        }
        return (coordinate(point.x, sensor.width), coordinate(point.y, sensor.height))
    }

    /// AF frames in normalized coordinates.
    public nonisolated static func normalized(_ frames: [CCAPIAFFrame], sensor: (width: Int, height: Int)) -> [CGRect] {
        guard sensor.width > 0, sensor.height > 0 else { return [] }
        let w = CGFloat(sensor.width), h = CGFloat(sensor.height)
        return frames.map { CGRect(x: CGFloat($0.x) / w, y: CGFloat($0.y) / h, width: CGFloat($0.width) / w, height: CGFloat($0.height) / h) }
    }

    // MARK: Live view loop

    private func start() {
        guard visible, loop == nil else { return }
        guard exposure.reachable, let client = exposure.client else {
            if exposure.address.isEmpty { state = .off; return }
            state = .starting
            exposure.refreshIfStale()
            if case .failed(let reason) = exposure.status { state = .failed(reason) }
            return
        }
        if state != .live { state = .starting }
        loop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.startDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard self?.exposure.reachable == true else { return }
            self?.liveViewClient = client
            do {
                try await client.startLiveView()
            } catch {
                guard !Task.isCancelled else { return }
                // "Device busy" is taken to mean live view is already on (not verified); the
                // first frame request shows whether it is. Anything else is shown.
                if case .http(503, "Device busy")? = error as? CCAPIError {} else {
                    self?.fail(error)
                    return
                }
            }
            var failures = 0
            while !Task.isCancelled {
                let began = Date()
                var pause = Self.frameInterval
                do {
                    let frame = try await client.liveViewFrame()
                    guard !Task.isCancelled, let self else { return }
                    try self.apply(frame)
                    failures = 0
                    if Date().timeIntervalSince(began) > Self.slowAnswer { pause += Self.backOff }
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    if Self.endsSession(error) { return self.fail(error) }
                    self.invalidatePreview()
                    self.state = .starting
                    failures += 1
                    if failures >= Self.maxFailures { return self.fail(error) }
                    if case .http(503, "Live view not started")? = error as? CCAPIError {
                        do {
                            try await client.startLiveView()
                        } catch {
                            guard !Task.isCancelled else { return }
                            if Self.endsSession(error) { return self.fail(error) }
                        }
                    }
                    pause += Self.backOff
                }
                let wait = pause - Date().timeIntervalSince(began)
                if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            }
        }
    }

    private func stop() {
        loop?.cancel()
        loop = nil
        state = .off
        pointIsReadOnly = false
        invalidatePreview()
        switchOff()
    }

    private func invalidatePreview() {
        frameExpiry?.cancel()
        frameExpiry = nil
        sender?.cancel()
        sender = nil
        image = nil
        pointPlaced = false
        frames = []
        clearPoint()
    }

    /// The stop goes to the same camera as the start.
    private func switchOff() {
        guard let client = liveViewClient else { return }
        liveViewClient = nil
        Task { [weak self] in
            do { try await client.stopLiveView() } catch { self?.log?("stop live view: \(error)") }
        }
    }

    private func apply(_ frame: CCAPILiveViewFrame) throws {
        guard let jpeg = frame.jpeg, let decoded = Self.decode(jpeg) else {
            throw CCAPIError.badResponse("Missing live-view image")
        }
        if let size = frame.sensorSize { sensor = size }
        image = decoded
        frameExpiry?.cancel()
        frameExpiry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self else { return }
            self.invalidatePreview()
            self.state = .starting
        }
        let normalized = Self.normalized(frame.afFrames, sensor: sensor)
        if normalized != frames { frames = normalized }
        if let latest, sentPoint == latest.id,
           let main = normalized.max(by: { $0.width < $1.width }),
           main.insetBy(dx: -0.02, dy: -0.02).contains(latest.point) {
            clearPoint()
            pointPlaced = true
        }
        if state != .live { state = .live }
    }

    private static func endsSession(_ error: Error) -> Bool {
        switch error as? CCAPIError {
        case .http(401, _)?, .http(403, _)?, .notReachable?, .blocked?: return true
        default: return false
        }
    }

    private func fail(_ error: Error) {
        loop?.cancel()
        loop = nil
        if Self.endsSession(error) { exposure.noteReached(error) }
        invalidatePreview()
        let message: String
        switch error as? CCAPIError {
        case .notReachable?: message = "Camera not reachable over Wi-Fi."
        case .http(_, let text?)?: message = "The camera said: \(text)."
        default: message = "Live view didn't start."
        }
        state = .failed(message)
        log?("live view: \(error)")
        switchOff()  // queued behind whatever failed; goes out when the camera answers again
    }

    private nonisolated static func decode(_ jpeg: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
