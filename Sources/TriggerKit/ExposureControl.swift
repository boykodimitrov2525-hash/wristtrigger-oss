import Combine
import Foundation

/// ISO, shutter speed, aperture and exposure compensation over Wi-Fi, through Canon's
/// Camera Control API (CCAPI). Separate from `CameraRemote`: the Bluetooth shutter never
/// waits on Wi-Fi, and keeps working when the camera API is off or out of reach.
///
/// The camera must have CCAPI activated and be on the same Wi-Fi network as the watch.
/// Worked on the watch on 2026-11-30 over the watch's own Wi-Fi. When the watch isn't on
/// Wi-Fi, watchOS may route its traffic through the iPhone; the request gate below can't
/// pace what the iPhone does with it. Values come from the camera's own list of
/// allowed values, so the controls step exactly as the camera does, and a setting the
/// current exposure mode controls (for example shutter speed in Av) shows as locked.
@MainActor
public final class ExposureControl: ObservableObject {
    public enum Status: Equatable, Sendable {
        /// No camera address entered yet.
        case notSetUp
        case loading
        case ready
        case failed(String)
    }

    /// The settings the exposure pages show, in order.
    public static let shown: [CCAPISettingName] = [.iso, .tv, .av, .exposure]
    /// Page tags for the root page view: the shutter, the status page, or a setting's raw name.
    public static let shutterPage = "shutter"
    public static let statusPage = "status"

    @Published public private(set) var status: Status
    @Published public private(set) var settings: [CCAPISettingName: CCAPISetting] = [:]
    /// True while the camera answers over Wi-Fi: the last request reached it. The shutter
    /// uses Wi-Fi when the Bluetooth remote link is down, which the R6 Mark III does while
    /// its Camera Control API is connected.
    @Published public private(set) var reachable = false
    /// Charge of the camera's batteries in percent, from the last read; empty before it.
    @Published public private(set) var batteryLevels: [Int] = []
    @Published public private(set) var productName: String?
    /// Address only. Passwords and HTTP permission are never written to preferences.
    @Published public private(set) var address: String
    @Published public private(set) var useHTTPS = true
    @Published public private(set) var requiresLogin = false
    @Published public private(set) var connectionID = UUID()

    private var credential: URLCredential?
    private static let loginKey = "TriggerKit.ccapiRequiresLogin"
    private static let legacyAddressKey = "TriggerKit.ccapiAddress"

    /// Connect to a new endpoint. An invalid edit leaves the current configuration intact.
    /// Credentials live in memory for this session. Plain HTTP requires a local IPv4 address.
    @discardableResult
    public func configure(address: String, useHTTPS: Bool = true,
                          username: String = "", password: String = "") -> Bool {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard CameraEndpoint(trimmed, useHTTPS: useHTTPS) != nil,
              username.isEmpty == password.isEmpty, useHTTPS || username.isEmpty else { return false }
        resetConnection()
        self.useHTTPS = useHTTPS
        self.address = trimmed
        requiresLogin = !username.isEmpty
        if requiresLogin {
            credential = URLCredential(user: username, password: password, persistence: .none)
        }
        if useHTTPS {
            defaults.set(trimmed, forKey: Self.addressKey)
            defaults.set(requiresLogin, forKey: Self.loginKey)
        }
        status = .loading
        refresh()
        return true
    }

    /// Discard the address, live settings and in-memory login. Queued actions
    /// are invalidated even if the same host is configured again immediately.
    public func forgetCamera() {
        resetConnection()
        address = ""
        useHTTPS = true
        status = .notSetUp
    }

    private func resetConnection() {
        connectionID = UUID()
        gate = CCAPIGate()
        cancelPendingCommands()
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
        lastRead = nil
        interruptSettingWrites()
        confirmedValues = [:]
        reachable = false
        probeQueued = false
        lastProbe = nil
        batteryLevels = []
        productName = nil
        lastBattery = nil
        settings = [:]
        requiresLogin = false
        credential = nil
        defaults.removeObject(forKey: Self.addressKey)
        defaults.removeObject(forKey: Self.loginKey)
        defaults.removeObject(forKey: Self.legacyAddressKey)
    }

    /// Diagnostic lines, like `CameraRemote.log`.
    public var log: ((String) -> Void)?

    private static let addressKey = "TriggerKit.ccapiHTTPSAddress"
    /// Turning back to an exposure page within this time shows the values already read.
    private static let minRefreshInterval: TimeInterval = 3
    /// A probe this soon after the last one is skipped: its answer still holds.
    private static let minProbeInterval: TimeInterval = 5
    /// A shot, press or recording start not sent within this time after the tap is
    /// dropped: firing seconds late is worse than not firing. Letting go is always sent.
    private static let commandMaxAge: TimeInterval = 2

    /// The camera's own connection: at most one open at a time (with the gate, one request
    /// at a time too), no cache, no cookies, no waiting for a network to appear.
    public nonisolated static func cameraSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpMaximumConnectionsPerHost = 1
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }

    private let defaults: UserDefaults
    private let session: URLSession
    private var refreshTask: Task<Void, Never>?
    @Published public private(set) var isRefreshing = false
    private var lastRead: Date?
    private struct SettingWrite {
        let name: CCAPISettingName
        let value: String
    }
    @Published private var pendingWrites: [SettingWrite] = []
    private var writeTask: Task<Void, Never>?
    private var confirmedValues: [CCAPISettingName: String] = [:]
    private var isPreview = false
    /// Shooting commands run one after another, so a release never overtakes its press.
    private var commandChain: Task<Void, Never>?
    private var cancellableCommands: [UUID: Task<Void, Never>] = [:]
    /// Every request this app makes to the camera, goes
    /// through this one at a time. (Not URLSession's own retries, nor other apps or a Mac.)
    private var gate = CCAPIGate()
    private var probeQueued = false
    private var lastProbe: Date?
    private var lastBattery: Date?

    public init(defaults: UserDefaults = .standard, session: URLSession = ExposureControl.cameraSession()) {
        self.defaults = defaults
        self.session = session
        // Old builds silently used plain HTTP. Require explicit opt-in after upgrading.
        defaults.removeObject(forKey: Self.legacyAddressKey)
        let stored = defaults.string(forKey: Self.addressKey) ?? ""
        let saved = CameraEndpoint(stored) == nil ? "" : stored
        self.address = saved
        self.requiresLogin = !saved.isEmpty && defaults.bool(forKey: Self.loginKey)
        self.status = saved.isEmpty ? .notSetUp : .loading
        if self.requiresLogin { self.status = .failed("Enter your camera login to reconnect.") }
    }

    /// Fixed values for UI rendering; no network.
    public static func preview(_ status: Status, settings: [CCAPISetting] = [], address: String = "192.168.1.60",
                               reachable: Bool = false) -> ExposureControl {
        let control = ExposureControl(defaults: UserDefaults(suiteName: "TriggerKit.preview") ?? .standard)
        control.isPreview = true
        control.address = address
        control.refreshTask?.cancel()
        control.reachable = reachable
        control.batteryLevels = reachable ? [66, 72] : []
        control.productName = reachable ? "Canon EOS R6 Mark III" : nil
        control.status = status
        control.settings = Dictionary(uniqueKeysWithValues: settings.map { ($0.name, $0) })
        return control
    }

    /// The client uses normal platform certificate validation. Never downgrade to HTTP.
    var client: CanonCCAPIClient? {
        guard !isPreview, !requiresLogin || credential != nil,
              let endpoint = CameraEndpoint(address, useHTTPS: useHTTPS) else { return nil }
        var client = CanonCCAPIClient(host: endpoint.host, port: endpoint.port, useHTTPS: endpoint.useHTTPS,
                                      session: session, credential: credential, gate: gate)
        let id = connectionID
        client.isCurrent = { [weak self] in self?.connectionID == id }
        return client
    }

    /// Reads the camera unless a read is running or one finished moments ago.
    public func refreshIfStale() {
        guard !isRefreshing else { return }
        if let lastRead, Date().timeIntervalSince(lastRead) < Self.minRefreshInterval { return }
        refresh()
    }

    /// Reads the current values and the allowed values from the camera. With
    /// `keepStatus`, an error message on screen stays (used right after a failed write).
    public func refresh(keepStatus: Bool = false) {
        guard !isPreview, writeTask == nil else { return }
        guard let client else {
            status = address.isEmpty ? .notSetUp : .failed("Enter your camera login to reconnect.")
            return
        }
        refreshTask?.cancel()
        if settings.isEmpty, status != .loading { status = .loading }
        isRefreshing = true
        let withBattery = lastBattery.map { Date().timeIntervalSince($0) > 60 } ?? true
        refreshTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.isRefreshing = false } }
            do {
                var all = try await client.settings()
                guard !all.isEmpty else { throw CCAPIError.badResponse("No supported settings") }
                try Task.checkCancellation()
                if let tracking = try await Self.optionalReading({ try await client.setting(.tracking) }) {
                    all[.tracking] = tracking
                }
                try Task.checkCancellation()
                let battery = withBattery ? try await Self.optionalReading { try await client.batteryLevels() } : nil
                guard !Task.isCancelled, let self else { return }
                self.lastRead = Date()
                if let battery { self.noteBattery(battery) }
                self.noteReached(true)
                self.confirmedValues = all.mapValues(\.value)
                if all != self.settings { self.settings = all }
                if !keepStatus, self.status != .ready { self.status = .ready }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.noteReached(error)
                let failed = Status.failed(self.message(for: error))
                if self.status != failed { self.status = failed }
                self.log?("exposure refresh failed: \(error)")
            }
        }
    }

    /// Index of the current value in the setting's allowed values; nil if the camera
    /// reports a value outside its own list.
    public func index(of name: CCAPISettingName) -> Int? {
        guard let setting = settings[name] else { return nil }
        return setting.ability.firstIndex(of: setting.value)
    }

    public func isPending(_ name: CCAPISettingName) -> Bool {
        pendingWrites.contains { $0.name == name }
    }

    /// Show each accepted input immediately and deliver its absolute value in tap order.
    public func select(_ name: CCAPISettingName, index: Int) {
        guard status == .ready, isPreview || reachable, var setting = settings[name], setting.isWritable,
              setting.ability.indices.contains(index), isPreview || client != nil else { return }
        let value = setting.ability[index]
        guard value != setting.value else { return }
        if confirmedValues[name] == nil { confirmedValues[name] = setting.value }
        setting.value = value
        settings[name] = setting
        if isPreview { confirmedValues[name] = value; return }
        pendingWrites.append(SettingWrite(name: name, value: value))
        guard writeTask == nil, let client else { return }
        // A bulk read started before this tap must never overwrite its acknowledgement.
        refreshTask?.cancel()
        isRefreshing = false
        writeTask = Task { await drainWrites(using: client) }
    }

    private func drainWrites(using client: CanonCCAPIClient) async {
        while let request = pendingWrites.first {
            guard !Task.isCancelled else { return }
            do {
                let reply = try await client.set(request.name, to: request.value)
                guard !Task.isCancelled else { return }
                confirmedValues[request.name] = reply.value
                pendingWrites.removeFirst()
                if !reply.ability.isEmpty { settings[request.name]?.ability = reply.ability }
                if !isPending(request.name) { settings[request.name]?.value = reply.value }
                if reply.value != request.value ||
                    pendingWrites.contains(where: { settings[$0.name]?.ability.contains($0.value) != true }) {
                    discardQueuedWrites()
                    break
                }
            } catch {
                guard !Task.isCancelled else { return }
                noteReached(error)
                discardQueuedWrites()
                status = .failed(message(for: error))
                writeTask = nil
                // Never retry rejected credentials or restore readiness after a failed login.
                switch error as? CCAPIError {
                case .http(401, _)?, .http(403, _)?: break
                default: refresh(keepStatus: true)
                }
                return
            }
        }
        guard !Task.isCancelled else { return }
        writeTask = nil
        // A setting such as white balance can change another setting's available steps.
        refresh()
    }

    private func discardQueuedWrites() {
        for request in pendingWrites {
            if let value = confirmedValues[request.name] { settings[request.name]?.value = value }
        }
        pendingWrites.removeAll()
    }

    public func interruptSettingWrites() {
        guard let writeTask else { return }
        writeTask.cancel()
        self.writeTask = nil
        discardQueuedWrites()
        lastRead = nil
        status = .loading
    }

    /// The last value read from or accepted by the camera.
    public func confirmedValue(of name: CCAPISettingName) -> String? {
        confirmedValues[name] ?? settings[name]?.value
    }

    /// Picks one of a setting's allowed values by its raw value (the option lists).
    public func select(_ name: CCAPISettingName, value: String) {
        guard let index = settings[name]?.ability.firstIndex(of: value) else { return }
        select(name, index: index)
    }

    /// Steps a setting one allowed value up or down.
    public func step(_ name: CCAPISettingName, by delta: Int) {
        guard let current = index(of: name) else { return }
        let (next, overflow) = current.addingReportingOverflow(delta)
        if !overflow { select(name, index: next) }
    }

    // MARK: Shooting over Wi-Fi

    // Older cameras omit individual status fields or return unsupported/busy.
    // Authentication and transport errors must still disable shooting.
    private static func optionalReading<Value: Sendable>(_ read: () async throws -> Value) async throws -> Value? {
        do { return try await read() }
        catch CCAPIError.http(404, _), CCAPIError.http(503, _), CCAPIError.badResponse, is DecodingError {
            return nil
        }
    }

    /// Checks whether the camera answers, without touching the exposure pages' status.
    /// Launch, every return to the app and every Bluetooth change ask for one; one already
    /// waiting, or one in the last few seconds, answers them all.
    public func probe() {
        guard !isPreview, !probeQueued, !isRefreshing, let client else { return }
        guard reachable else { refresh(); return }
        if let lastProbe, Date().timeIntervalSince(lastProbe) < Self.minProbeInterval { return }
        probeQueued = true
        let asked = connectionID
        enqueue { [weak self] in
            guard !Task.isCancelled, self?.connectionID == asked else { return }
            defer { if self?.connectionID == asked { self?.probeQueued = false } }
            do {
                let battery = try await Self.optionalReading { try await client.batteryLevels() }
                guard !Task.isCancelled, let self, self.connectionID == asked, self.reachable else { return }
                self.noteBattery(battery ?? [])
                if self.productName == nil {
                    let info = try await Self.optionalReading { try await client.deviceInformation() }
                    guard !Task.isCancelled, self.connectionID == asked, self.reachable else { return }
                    self.productName = info?["productname"]
                }
                self.lastProbe = Date()
            } catch {
                if !Task.isCancelled, self?.connectionID == asked { self?.noteReached(error) }
            }
        }
    }

    /// Wait for initial connection before reading the optional battery and shots-left values.
    public func readCameraStatus() async -> Int? {
        guard !isPreview else { return nil }
        let asked = connectionID
        if !reachable {
            refreshIfStale()
            await refreshTask?.value
        }
        guard !Task.isCancelled, connectionID == asked, reachable, let client else { return nil }
        do {
            let levels = try await Self.optionalReading { try await client.batteryLevels() }
            guard !Task.isCancelled, connectionID == asked, reachable else { return nil }
            noteBattery(levels ?? [])
            let shots = try await Self.optionalReading { try await client.recordableShots() }
            guard !Task.isCancelled, connectionID == asked, reachable else { return nil }
            return shots ?? nil
        } catch {
            if !Task.isCancelled, connectionID == asked { noteReached(error) }
            return nil
        }
    }

    /// One still image. `done` gets true when the camera accepted it.
    public func shoot(done: (@MainActor (Bool) -> Void)? = nil) {
        run({ try await $0.shoot(af: false, notAfter: $1) }, name: "shot", expires: true, done: done)
    }

    /// Shooting programs own this task, so cancellation and the scheduled deadline
    /// still apply while it waits for a preceding manual shutter release.
    func scheduledPhoto(notAfter: Date) async -> Bool {
        guard !isPreview, reachable, let client else { return false }
        let endpoint = connectionID
        await commandChain?.value
        guard !Task.isCancelled, reachable, endpoint == connectionID, Date() < notAfter else { return false }
        do {
            try await client.shoot(af: false, notAfter: notAfter)
            guard !Task.isCancelled, endpoint == connectionID else { return false }
            return true
        } catch {
            if !Task.isCancelled, endpoint == connectionID { noteReached(error) }
            log?("scheduled photo not confirmed: \(error)")
            return false
        }
    }

    typealias BoundShutter = @MainActor (CCAPIShutterAction, (@MainActor (Bool) -> Void)?) -> Void

    /// Keep a hold and its release bound to the same camera, even after an address change.
    func boundShutter() -> BoundShutter? {
        guard !isPreview, reachable, let client else { return nil }
        let endpoint = connectionID
        return { [weak self] action, done in
            guard let self else { done?(false); return }
            self.run({ try await $0.shutter(action, notAfter: $1) },
                     name: "shutter \(action)", expires: action != .release, done: done,
                     boundTo: (client, endpoint), releaseOnOldCamera: action == .release)
        }
    }

    /// Starts or stops Movie recording and preserves a camera refusal for the recovery UI.
    func record(start: Bool, failed: @escaping @MainActor (String) -> Void,
                done: @escaping @MainActor (Bool) -> Void) {
        run({ try await $0.record(start: start, notAfter: $1) }, name: start ? "record start" : "record stop",
            expires: true, done: done, failed: failed)
    }

    /// `expires`: drop the command, unsent, when its turn comes more than `commandMaxAge`
    /// after this call (the gate checks just before sending).
    private func run(_ command: @escaping @Sendable (CanonCCAPIClient, Date?) async throws -> Void, name: String,
                     expires: Bool, done: (@MainActor (Bool) -> Void)?,
                     boundTo: (CanonCCAPIClient, UUID)? = nil, releaseOnOldCamera: Bool = false,
                     failed: (@MainActor (String) -> Void)? = nil) {
        guard !isPreview, reachable || releaseOnOldCamera, let client = boundTo?.0 ?? self.client else { done?(false); return }
        let endpoint = boundTo?.1 ?? connectionID
        let notAfter = expires ? Date().addingTimeInterval(Self.commandMaxAge) : nil
        enqueue(cancellable: !releaseOnOldCamera) { [weak self] in
            guard !Task.isCancelled, let self,
                  (self.connectionID == endpoint && self.reachable) || releaseOnOldCamera
            else { done?(false); return }
            do {
                try await command(client, notAfter)
                done?(self.connectionID == endpoint || releaseOnOldCamera)
            } catch is CancellationError {
                self.log?("wifi \(name) dropped: the camera's turn came too late")
                failed?("The command expired before it could be sent.")
                done?(false)
            } catch {
                self.log?("wifi \(name) failed: \(error)")
                failed?(self.message(for: error))
                if self.connectionID == endpoint { self.noteReached(error) }
                done?(false)
            }
        }
    }

    /// Cancel unsent commands. A safety release must run after its press,
    /// even if the user leaves the app or changes the address in the meantime.
    func cancelPendingCommands() {
        for task in cancellableCommands.values { task.cancel() }
        cancellableCommands.removeAll()
        probeQueued = false
    }

    private func enqueue(cancellable: Bool = true, _ operation: @escaping @MainActor () async -> Void) {
        let previous = commandChain
        let key = UUID()
        let task = Task { @MainActor [weak self] in
            await previous?.value
            await operation()
            self?.cancellableCommands.removeValue(forKey: key)
        }
        commandChain = task
        if cancellable { cancellableCommands[key] = task }
    }

    private func noteBattery(_ levels: [Int]) {
        lastBattery = Date()
        if levels != batteryLevels { batteryLevels = levels }
    }

    private func noteReached(_ yes: Bool) {
        if reachable != yes { reachable = yes }
    }

    // A reply is not proof of a usable camera. Only a successful settings
    // read enables control. An optional endpoint cannot revive a failed login.
    func noteReached(_ error: Error) {
        guard !(error is CancellationError) else { return }
        noteReached(false)
        lastRead = nil
        lastProbe = nil
        batteryLevels = []
        productName = nil
        status = .failed(message(for: error))
    }

    private func message(for error: Error) -> String {
        switch error as? CCAPIError {
        case .notReachable?:
            return "Camera not reachable at \(address). Check that it is on the same Wi-Fi with Camera Control API connected. The watch may route through the iPhone: try with the iPhone's Bluetooth off."
        case .http(401, _)?, .http(403, _)?:
            return "Camera login rejected. Check your username and password."
        case .http(let status, let message)?:
            if let message, !message.isEmpty { return "The camera said: \(message) (\(status))." }
            return "The camera answered with error \(status)."
        case .notWritable(let name)?:
            return "\(CCAPIDisplay.label(name)) is set by the camera in this mode."
        case .badResponse?:
            return "The camera sent an answer Trigger can't read."
        case .blocked?:
            return "Connection blocked. Check the camera address and use HTTPS."
        case nil:
            return error.localizedDescription
        }
    }
}
