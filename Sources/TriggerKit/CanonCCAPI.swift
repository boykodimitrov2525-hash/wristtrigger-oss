import Foundation

// A small client for Canon's Camera Control API (CCAPI): HTTP + JSON on the camera's
// Wi-Fi address. It reads and writes the exposure settings the watch shows. No UI, no
// state; any URLSession works, so the watch and a phone relay can share it.
//
// Formats below were checked against real camera replies and other clients:
//   [R5m2]  GET captures from an EOS R5 Mark II, fw 1.3.0:
//           https://github.com/pedz/Canon-CCAPI-Project/tree/main/results
//   [R6m3]  EOS R6 Mark III fw 1.1.0 field notes (port 8080, ver100, 400/503 messages):
//           https://github.com/js051/open-eos-control/blob/main/docs/validation/eos-r6-mark-iii-android-ccapi.md
//   [mocks] ccapi-js test server: https://github.com/daviande/ccapi-js/blob/main/packages/msw-mocks/src/handlers.js
//   [link]  linkacam client, notes from Canon's reference:
//           https://github.com/linkacam/canon-client/blob/main/src/Canon/Canon.ts
//   [cano]  Canomate busy retry: https://github.com/horshack-dpreview/Canomate/blob/master/canomate.py
//   [errs]  Canon's 503 messages: https://github.com/stefaema/CCAPI/blob/main/ccapi/errors.py
//   [man]   R6 Mark III manual, CCAPI setup (HTTP/HTTPS ports, user authentication):
//           https://cam.start.canon/en/C022/manual/html/UG-07_Network_0080.html

/// The settings the watch can read and change. Raw values are the CCAPI path names under
/// /ccapi/<version>/shooting/settings/.
public enum CCAPISettingName: String, CaseIterable, Sendable {
    case iso, tv, av
    /// Exposure compensation.
    case exposure
    case drive
    /// AF operation: One-Shot, Servo, AI Focus.
    case afoperation
    /// AF area: spot, 1-point, expand, flexible zones, whole area.
    case afmethod
    /// Metering mode: evaluative, partial, spot, centre-weighted.
    case metering
    /// Subject tracking on or off (a ver110 setting on the R6 Mark III).
    case tracking = "trackingsetting"
    case picturestyle
    /// White balance.
    case wb
    /// Kelvin for white balance "colortemp": a number, 2500–10000 in steps of 100 on the R6 Mark III.
    case colortemperature

    /// API version the camera lists the setting under (its topurlfordev, 2026-11-30).
    var version: String { self == .tracking ? "ver110" : "ver100" }
    /// The camera wants a number, not a string, for this setting's value.
    var isNumeric: Bool { self == .colortemperature }
}

/// One setting as the camera reports it.
public struct CCAPISetting: Equatable, Sendable {
    public let name: CCAPISettingName
    /// Raw camera value, e.g. "1/125", "f5.6", "auto".
    public var value: String
    /// Values the camera accepts now. Empty: the setting can't be changed in the current
    /// mode (the camera sends `"ability": []`, e.g. Av in Tv mode [R5m2]).
    public var ability: [String]
    public var isWritable: Bool { !ability.isEmpty }

    public init(name: CCAPISettingName, value: String, ability: [String]) {
        self.name = name
        self.value = value
        self.ability = ability
    }
}

/// A manual shutter button action for `CanonCCAPIClient.shutter(_:)`.
public enum CCAPIShutterAction: Equatable, Sendable {
    case halfPress(af: Bool)
    case fullPress(af: Bool)
    case release
}

public enum CCAPIError: Error, Equatable, Sendable {
    /// Timeout, connection refused, no route, Wi-Fi gone.
    case notReachable(String)
    /// Non-2xx reply. `message` is the camera's `{"message": "..."}`, e.g. 503
    /// "Device busy", "Live view not started", "Mode not supported". A 400 can report
    /// "Invalid parameter" for a value outside the ability list [R6m3][errs][link].
    case http(status: Int, message: String?)
    /// For callers that check `isWritable` first. The client itself never throws it.
    case notWritable(CCAPISettingName)
    /// The reply was not the JSON this client expects.
    case badResponse(String)
    /// The system refused plain HTTP to this address (App Transport Security, URLError -1022).
    case blocked(String)
}

/// Reads and writes camera settings over CCAPI. The secure default uses system TLS trust.
/// Opt into HTTP only for an isolated local camera network without credentials.
public struct CanonCCAPIClient: Sendable {
    public let host: String
    public let port: Int
    public let useHTTPS: Bool
    private let session: URLSession
    private let timeout: TimeInterval
    private let authDelegate: CCAPIAuthDelegate
    private let gate: CCAPIGate?
    // Controller-owned clients revalidate after waiting for the camera's turn.
    var isCurrent: (@MainActor @Sendable () -> Bool)?

    /// - Parameters:
    ///   - host: The camera's IP address or host name, without scheme or port.
    ///   - timeout: Positive per-request timeout in seconds. The gate reserves two
    ///     additional seconds within its one-day upper bound.
    ///   - credential: User name and password when the camera's "User authentic." is on.
    ///     It answers the camera's Basic or Digest challenge.
    ///   - gate: Share one gate per camera. The default serializes requests on this
    ///     client and greets the API root. Use nil only for isolated protocol tests.
    public init(host: String, port: Int? = nil, useHTTPS: Bool = true, session: URLSession = ExposureControl.cameraSession(),
                timeout: TimeInterval = 6, credential: URLCredential? = nil, gate: CCAPIGate? = CCAPIGate()) {
        self.host = host
        self.port = port ?? (useHTTPS ? 443 : 8080)
        self.useHTTPS = useHTTPS
        self.session = session
        self.timeout = timeout
        self.authDelegate = CCAPIAuthDelegate(host: host, port: self.port, credential: credential)
        self.gate = gate
    }

    /// GET /ccapi/ver100/deviceinformation. String fields only: manufacturer, productname,
    /// guid, serialnumber, macaddress, firmwareversion [R5m2].
    public func deviceInformation() async throws -> [String: String] {
        let object = try Self.jsonObject(await send("GET", path: "deviceinformation"))
        return object.compactMapValues { $0 as? String }
    }

    /// GET /ccapi/ver110/devicestatus/batterylist: the charge of each battery in percent,
    /// e.g. two with a grip: `{"batterylist": [{"position": "grip01", "name": "LP-E6P",
    /// "level": "72", ...}, ...]}` (R6 Mark III with BG-R20, 2026-12-01). The ver100 `battery`
    /// path reports nothing useful with a grip.
    public func batteryLevels() async throws -> [Int] {
        let object = try Self.jsonObject(await send("GET", path: "devicestatus/batterylist", version: "ver110"))
        let list = object["batterylist"] as? [Any] ?? []
        return list.compactMap { entry in
            // The watch displays the lowest level. An invalid slot must not
            // turn into a low-battery warning or hide a valid second battery.
            guard let slot = entry as? [String: Any],
                  let raw = slot["level"], let text = Self.string(raw),
                  let percent = Int(text), (0...100).contains(percent) else { return nil }
            return percent
        }
    }

    /// The camera's still-shot capacity at its current recording settings.
    public func recordableShots() async throws -> Int? {
        struct Recordable: Decodable {
            let recordableshots: Int?
        }
        let data = try await send("GET", path: "shooting/information/recordable")
        let count = try JSONDecoder().decode(Recordable.self, from: data).recordableshots
        return count.flatMap { $0 >= 0 ? $0 : nil }
    }

    /// GET /ccapi/ver100/shooting/settings. The reply holds every setting as
    /// `{"tv": {"value": ..., "ability": [...]}, ...}` [R5m2]; only the five names here are
    /// kept, and names the camera leaves out (or sends in a shape this client can't read)
    /// are skipped.
    public func settings() async throws -> [CCAPISettingName: CCAPISetting] {
        let object = try Self.jsonObject(await send("GET", path: "shooting/settings"))
        var result: [CCAPISettingName: CCAPISetting] = [:]
        for name in CCAPISettingName.allCases {
            guard let entry = object[name.rawValue] as? [String: Any],
                  let setting = try? Self.setting(name, from: entry) else { continue }
            result[name] = setting
        }
        return result
    }

    /// GET /ccapi/ver100/shooting/settings/<name>: `{"value": "1/125", "ability": [...]}`.
    public func setting(_ name: CCAPISettingName) async throws -> CCAPISetting {
        try Self.setting(name, from: Self.jsonObject(await send("GET", path: Self.path(name), version: name.version)))
    }

    /// PUT /ccapi/ver100/shooting/settings/<name> with `{"value": value}`. Returns the
    /// camera's reply read like a GET. Canon documents the reply as `{"value": ...}` only
    /// [link][mocks], so `ability` is usually empty here: keep the list from the last read.
    @discardableResult
    public func set(_ name: CCAPISettingName, to value: String) async throws -> CCAPISetting {
        let typed: Any
        if name.isNumeric, let number = Int(value) { typed = number } else { typed = value }
        let body = try JSONSerialization.data(withJSONObject: ["value": typed])
        return try Self.setting(name, from: Self.jsonObject(await send("PUT", path: Self.path(name), version: name.version, body: body)))
    }

    // MARK: - Shooting control

    /// POST /ccapi/ver100/shooting/control/shutterbutton `{"af": af}`: one full press and
    /// release, one still image. Tested on the R6 Mark III (2026-11-30): `{}` and 200.
    /// With a gate and `notAfter`, a shot whose turn comes later than that isn't sent.
    public func shoot(af: Bool, notAfter: Date? = nil) async throws {
        _ = try await send("POST", path: "shooting/control/shutterbutton", body: Self.body(["af": af]), notAfter: notAfter)
    }

    /// POST /ccapi/ver100/shooting/control/shutterbutton/manual: hold or let go of the shutter.
    /// On the R6 Mark III (2026-11-30) `half_press` takes `af` true or false (true answers
    /// 503 "AF NG" when it can't focus), and `release` is only accepted with `"af": true`.
    public func shutter(_ action: CCAPIShutterAction, notAfter: Date? = nil) async throws {
        let body: [String: Any] = switch action {
        case .halfPress(let af): ["action": "half_press", "af": af]
        case .fullPress(let af): ["action": "full_press", "af": af]
        case .release: ["action": "release", "af": true]
        }
        _ = try await send("POST", path: "shooting/control/shutterbutton/manual", body: Self.body(body), notAfter: notAfter, cleanup: action == .release)
    }

    /// POST /ccapi/ver100/shooting/control/recbutton `{"action": "start" | "stop"}`. Needs the
    /// camera in movie mode; otherwise 503 "Mode not supported" (seen on the R6 Mark III).
    public func record(start: Bool, notAfter: Date? = nil) async throws {
        _ = try await send("POST", path: "shooting/control/recbutton", body: Self.body(["action": start ? "start" : "stop"]),
                           notAfter: notAfter)
    }

    // MARK: - Live view and AF point

    /// POST /ccapi/ver100/shooting/liveview: starts live view over the network at 480×320
    /// ("small"), keeping the camera's own screen on. Seen on the R6 Mark III (2026-11-30).
    public func startLiveView() async throws {
        _ = try await send("POST", path: "shooting/liveview",
                           body: Self.body(["liveviewsize": "small", "cameradisplay": "on"]))
    }

    /// Stops network live view. The R6 Mark III needs `cameradisplay` here too.
    public func stopLiveView() async throws {
        _ = try await send("POST", path: "shooting/liveview",
                           body: Self.body(["liveviewsize": "off", "cameradisplay": "on"]), cleanup: true)
    }

    /// GET /ccapi/ver100/shooting/liveview/flipdetail?kind=both: the current frame (JPEG) and
    /// its info (AF frames, sensor size) in one reply. 503 "Live view not started" before start.
    public func liveViewFrame() async throws -> CCAPILiveViewFrame {
        try CCAPILiveViewFrame.parse(await send("GET", path: "shooting/liveview/flipdetail", query: "kind=both"))
    }

    /// PUT /ccapi/ver100/shooting/liveview/afframeposition: moves the AF point so its centre
    /// is at (x, y) in sensor coordinates (`CCAPILiveViewFrame.sensorSize`). Needs live view.
    public func setAFPoint(x: Int, y: Int, notAfter: Date? = nil) async throws {
        _ = try await send("PUT", path: "shooting/liveview/afframeposition",
                           body: Self.body(["positionx": x, "positiony": y]), notAfter: notAfter)
    }

    private static func body(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object)
    }

    // MARK: - Transport

    private static func path(_ name: CCAPISettingName) -> String { "shooting/settings/\(name.rawValue)" }

    private func url(_ path: String, version: String = "ver100", query: String? = nil) -> URL? {
        guard CameraEndpoint.validHost(host, useHTTPS: useHTTPS), (1...65535).contains(port) else { return nil }
        var parts = URLComponents()
        parts.scheme = useHTTPS ? "https" : "http"
        // A bare IPv6 address needs brackets in a URL.
        parts.host = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        parts.port = port
        parts.path = "/ccapi/\(version)/\(path)"
        parts.query = query
        return parts.url
    }

    private func send(_ method: String, path: String, version: String = "ver100", query: String? = nil,
                      body: Data? = nil, notAfter: Date? = nil, cleanup: Bool = false) async throws -> Data {
        guard timeout.isFinite, timeout > 0, timeout <= 86_400 - 2 else {
            throw CCAPIError.badResponse("Invalid request timeout")
        }
        guard useHTTPS || !authDelegate.hasCredential else { throw CCAPIError.blocked("Credentials require HTTPS.") }
        guard let url = url(path, version: version, query: query) else { throw CCAPIError.notReachable("Not a valid camera address: \(host)") }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (prepared, session, delegate) = (request, session, authDelegate)
        let validate: @Sendable () async throws -> Void = {
            try Task.checkCancellation()
            if !cleanup, let isCurrent, !(await isCurrent()) { throw CancellationError() }
            if let notAfter, Date() >= notAfter { throw CancellationError() }
        }
        try await validate()
        guard let gate else { return try await Self.exchange(prepared, session: session, delegate: delegate) }
        // The API root, asked first after any pause: see `CCAPIGate.run(hello:)`.
        var hello: (@Sendable () async throws -> Void)?
        if let root = url.rootOfAPI {
            let greeting = URLRequest(url: root, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
            hello = {
                try await validate()
                _ = try await Self.exchange(greeting, session: session, delegate: delegate)
            }
        }
        return try await gate.run(notAfter: notAfter, deadline: timeout + 2, hello: hello) {
            try await validate()
            return try await Self.exchange(prepared, session: session, delegate: delegate)
        }
    }

    /// One request and its reply: the body of a 2xx reply, or the error.
    private static func exchange(_ request: URLRequest, session: URLSession,
                                 delegate: CCAPIAuthDelegate?) async throws -> Data {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: delegate)
        } catch {
            throw map(error)
        }
        guard let http = response as? HTTPURLResponse else { throw CCAPIError.badResponse("Not an HTTP reply") }
        guard (200..<300).contains(http.statusCode) else {
            // Error bodies are {"message": "Device busy"} [cano][R6m3]; some have no body.
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            throw CCAPIError.http(status: http.statusCode, message: object?["message"] as? String)
        }
        return data
    }

    private static func map(_ error: Error) -> Error {
        if error is CancellationError { return error }
        guard let urlError = error as? URLError else { return CCAPIError.notReachable(error.localizedDescription) }
        switch urlError.code {
        case .cancelled:
            return CancellationError()
        case .badServerResponse, .cannotParseResponse, .cannotDecodeContentData, .cannotDecodeRawData,
             .zeroByteResource:
            return CCAPIError.badResponse(urlError.localizedDescription)
        case .userAuthenticationRequired, .userCancelledAuthentication:
            return CCAPIError.http(status: 401, message: nil)
        case .appTransportSecurityRequiresSecureConnection:
            return CCAPIError.blocked(urlError.localizedDescription)
        default:
            // timedOut, cannotConnectToHost, networkConnectionLost, notConnectedToInternet,
            // cannotFindHost, and TLS failures (the camera's certificate is self-signed).
            return CCAPIError.notReachable(urlError.localizedDescription)
        }
    }

    // MARK: - Decoding

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
            throw CCAPIError.badResponse("Not JSON (\(data.count) bytes)")
        }
        guard let object = parsed as? [String: Any] else { throw CCAPIError.badResponse("JSON is not an object") }
        return object
    }

    private static func setting(_ name: CCAPISettingName, from object: [String: Any]) throws -> CCAPISetting {
        guard let value = object["value"].flatMap(string) else {
            throw CCAPIError.badResponse("No readable value for \(name.rawValue)")
        }
        return CCAPISetting(name: name, value: value, ability: ability(object["ability"]))
    }

    /// Most settings list their choices [R5m2][R6m3]. For color temperature,
    /// expand the inclusive range using the camera's minimum, maximum and step.
    /// Missing or unsupported shapes produce an empty list.
    private static func ability(_ raw: Any?) -> [String] {
        if let list = raw as? [Any] { return list.compactMap(string) }
        guard let range = raw as? [String: Any],
              let min = (range["min"] as? NSNumber)?.doubleValue,
              let max = (range["max"] as? NSNumber)?.doubleValue,
              let step = (range["step"] as? NSNumber)?.doubleValue,
              step > 0, max >= min, (max - min) / step < 1000 else { return [] }
        let count = Int(((max - min) / step).rounded(.down))
        return (0...count).map { number(min + Double($0) * step) }
    }

    private static func string(_ raw: Any) -> String? {
        if let text = raw as? String { return text }
        // JSONSerialization gives NSNumber for both numbers and booleans; skip booleans.
        if let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() { return number(value.doubleValue) }
        return nil
    }

    private static func number(_ value: Double) -> String {
        value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }
}

/// Lets one request at a time reach the camera, in the order they were asked for.
///
/// Why: the R6 Mark III showed Err 70 after bursts of side-by-side requests (live view,
/// AF point, settings, probes) and after requests were cut off mid-reply (2026-11-30).
/// That these caused it is a suspicion, not a measurement, and the camera may well
/// answer requests in parallel; one at a time is simply the gentlest pattern. So:
/// - a request goes out only when the one before it has its answer or has given up;
/// - cancelling the caller doesn't cut off a request already sent: the caller gets
///   `CancellationError` once the reply is in. A request with no reply at all is still
///   abandoned after its `deadline`, and URLSession's own timeout also closes it;
/// - a caller cancelled while still waiting sends nothing;
/// - after a request with no answer, the next one waits: `coolDown`, doubling for each
///   further unanswered request up to `maxCoolDown`, back to none after any answer;
/// - the first request after `greetAfter` seconds without an answer is preceded by a GET of
///   the API root (`/ccapi`). On the R6 Mark III with firmware 1.1.2, every session whose
///   first request was the root answered (2026-12-01 02:04, 02:27), and every one whose
///   first request was a `ver100` path got no reply and ended in Err 61 or Err 70 (23:56,
///   23:59, 00:00, 02:12, and the watch app twice). Not a controlled test.
public actor CCAPIGate {
    private let coolDown: TimeInterval
    private let maxCoolDown: TimeInterval
    private var busy = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    // Let the package self-check observe admission without relying on task scheduling delays.
    package var queuedRequestCount: Int { waiting.count }
    private var unanswered = 0
    private var notBefore: Date?
    private let greetAfter: TimeInterval
    private var lastAnswer: Date?

    public init(coolDown: TimeInterval = 1.5, maxCoolDown: TimeInterval = 8, greetAfter: TimeInterval = 5) {
        self.coolDown = coolDown.isFinite ? max(0, coolDown) : 1.5
        self.maxCoolDown = maxCoolDown.isFinite ? min(86400, max(0, maxCoolDown)) : 8
        self.greetAfter = greetAfter.isFinite ? max(0, greetAfter) : 5
    }

    /// - Parameters:
    ///   - notAfter: Send nothing (throw `CancellationError`) if the turn comes later than
    ///     this. For shots: a shot seconds after the tap is worse than none.
    ///   - deadline: Seconds after which a request with no reply is abandoned and counts as
    ///     not reachable, so a camera that never answers can't hold the gate for good.
    ///   - hello: The API root request. Sent first when the camera hasn't answered anything
    ///     for `greetAfter` seconds; if it fails, `request` is not sent.
    public func run<T: Sendable>(notAfter: Date? = nil, deadline: TimeInterval? = nil,
                                 hello: (@Sendable () async throws -> Void)? = nil,
                                 _ request: @escaping @Sendable () async throws -> T) async throws -> T {
        if let deadline, !deadline.isFinite || !(0...86400).contains(deadline) {
            throw CCAPIError.badResponse("Invalid request deadline")
        }
        await acquire()
        defer { release() }
        if let delay = notBefore?.timeIntervalSinceNow, delay > 0 {
            try await Task.sleep(for: .seconds(delay))
        }
        try Task.checkCancellation()
        if let notAfter, Date() > notAfter { throw CancellationError() }
        if let hello, lastAnswer.map({ Date().timeIntervalSince($0) > greetAfter }) ?? true {
            let greeted = await Task { await Self.attempt(hello, deadline: deadline) }.value
            note(greeted)
            try Task.checkCancellation()
            _ = try greeted.get()
        }
        if let notAfter, Date() > notAfter { throw CancellationError() }
        // Not a child task: the caller's cancellation doesn't reach the request.
        let outcome = await Task { await Self.attempt(request, deadline: deadline) }.value
        note(outcome)
        try Task.checkCancellation()
        return try outcome.get()
    }

    private static func attempt<T: Sendable>(_ request: @escaping @Sendable () async throws -> T,
                                             deadline: TimeInterval?) async -> Result<T, Error> {
        do {
            guard let deadline else { return .success(try await request()) }
            return .success(try await withThrowingTaskGroup(of: T?.self) { group in
                group.addTask { try await request() }
                group.addTask {
                    try await Task.sleep(for: .seconds(deadline))
                    return nil
                }
                defer { group.cancelAll() }
                guard let first = try await group.next(), let value = first else {
                    throw CCAPIError.notReachable("No reply within \(Int(deadline.rounded())) s")
                }
                return value
            })
        } catch {
            return .failure(error)
        }
    }

    private func note<T>(_ outcome: Result<T, Error>) {
        if case .failure(let error) = outcome, case .notReachable? = error as? CCAPIError {
            unanswered += 1
            let pause = min(coolDown * pow(2, Double(unanswered - 1)), maxCoolDown)
            notBefore = pause > 0 ? Date().addingTimeInterval(pause) : nil
            lastAnswer = nil
        } else {
            unanswered = 0
            notBefore = nil
            lastAnswer = Date()
        }
    }

    private func acquire() async {
        guard busy else {
            busy = true
            return
        }
        await withCheckedContinuation { waiting.append($0) }  // release() hands the turn over
    }

    private func release() {
        if waiting.isEmpty {
            busy = false
        } else {
            waiting.removeFirst().resume()
        }
    }
}

/// Answers HTTP Basic or Digest challenges with one credential, once; a second challenge
/// means the camera refused it, and the 401 reply comes back as `.http(401, ...)`.
final class CCAPIAuthDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let host: String
    private let port: Int
    private let credential: URLCredential?
    var hasCredential: Bool { credential != nil }

    init(host: String, port: Int, credential: URLCredential?) {
        self.host = host
        self.port = port
        self.credential = credential
    }

    // Camera commands never follow redirects, even when no login was supplied.
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest:
            guard let credential, challenge.previousFailureCount == 0,
                  !space.isProxy(), space.protocol?.lowercased() == "https",
                  space.host.lowercased() == host.lowercased(), space.port == port else {
                return (.rejectProtectionSpace, nil)
            }
            return (.useCredential, credential)
        default:
            return (.performDefaultHandling, nil)
        }
    }
}

/// Watch-friendly text for CCAPI values.
public enum CCAPIDisplay {
    /// Human-readable value for the watch, e.g. tv "1/125" -> "1/125", tv "0\"5" -> "0.5″",
    /// tv "30\"" -> "30″", av "f5.6" -> "f/5.6", iso "auto" -> "Auto", exposure "+1_1/3" ->
    /// "+1⅓". Never throws; unknown formats fall back to the raw value.
    public static func text(_ name: CCAPISettingName, _ raw: String) -> String {
        let shown: String?
        switch name {
        case .tv: shown = shutter(raw)
        case .av: shown = aperture(raw)
        case .iso: shown = iso(raw)
        case .exposure: shown = compensation(raw)
        case .drive: shown = drive[raw]
        case .afoperation: shown = ["oneshot": "One-Shot", "servo": "Servo", "aifocus": "AI Focus"][raw]
        case .afmethod: shown = afMethod[raw]
        case .tracking: shown = ["enable": "On", "disable": "Off"][raw]
        case .metering: shown = ["evaluative": "Evaluative", "partial": "Partial", "spot": "Spot",
                                 "center_weighted_average": "Centre-weighted"][raw]
        case .picturestyle: shown = pictureStyle(raw)
        case .wb: shown = whiteBalance(raw)
        case .colortemperature: shown = isDigits(raw) ? "\(raw) K" : nil
        }
        return shown ?? raw
    }

    /// AF area names as the R6 Mark III's ability list spells them (2026-11-30).
    private static let afMethod = [
        "spot": "Spot", "1point": "1-point", "expand_cross": "Expand +", "expand_around": "Expand around",
        "flexible_zone_1": "Zone 1", "flexible_zone_2": "Zone 2", "flexible_zone_3": "Zone 3", "whole_area": "Whole area",
    ]

    private static func pictureStyle(_ raw: String) -> String? {
        if raw.hasPrefix("userdef"), let n = Int(raw.dropFirst(7)) { return "User \(n)" }
        return ["standard": "Standard", "portrait": "Portrait", "landscape": "Landscape", "neutral": "Neutral",
                "faithful": "Faithful", "monochrome": "Monochrome", "auto": "Auto", "finedetail": "Fine Detail"][raw]
    }

    private static func whiteBalance(_ raw: String) -> String? {
        if raw.hasPrefix("colortemp") { return raw == "colortemp" ? "Kelvin" : "Kelvin \(raw.dropFirst(9))" }
        return ["auto": "AWB", "awbwhite": "AWB White", "daylight": "Daylight", "shade": "Shade", "cloudy": "Cloudy",
                "tungsten": "Tungsten", "whitefluorescent": "Fluorescent", "flash": "Flash", "custom": "Custom"][raw]
    }

    /// Short label: "ISO", "Shutter", "Aperture", "Exp. comp", "Drive".
    public static func label(_ name: CCAPISettingName) -> String {
        switch name {
        case .iso: return "ISO"
        case .tv: return "Shutter"
        case .av: return "Aperture"
        case .exposure: return "Exp. comp"
        case .drive: return "Drive"
        case .afoperation: return "AF"
        case .afmethod: return "AF area"
        case .tracking: return "Tracking"
        case .metering: return "Metering"
        case .picturestyle: return "Picture Style"
        case .wb: return "White balance"
        case .colortemperature: return "Kelvin"
        }
    }

    private static func isDigits<S: StringProtocol>(_ text: S) -> Bool {
        !text.isEmpty && text.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Fractions "1/125"; whole and tenth seconds `30"`, `3"2`, `0"5` [R5m2]; "bulb" as the
    /// bulb-mode value (Canon's shooting mode is spelled "bulb" too [R5m2]).
    private static func shutter(_ raw: String) -> String? {
        if raw == "bulb" { return "Bulb" }
        let fraction = raw.split(separator: "/", omittingEmptySubsequences: false)
        if fraction.count == 2, isDigits(fraction[0]), isDigits(fraction[1]) { return raw }
        let seconds = raw.split(separator: "\"", omittingEmptySubsequences: false)
        guard seconds.count == 2, isDigits(seconds[0]), seconds[1].isEmpty || isDigits(seconds[1]) else { return nil }
        return seconds[1].isEmpty ? "\(seconds[0])″" : "\(seconds[0]).\(seconds[1])″"
    }

    /// "f5.6", "f10", "f2.0" [R5m2][mocks]. The digits are kept as the camera shows them.
    private static func aperture(_ raw: String) -> String? {
        guard raw.hasPrefix("f") else { return nil }
        let number = raw.dropFirst()
        let parts = number.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), parts.allSatisfy({ isDigits($0) }) else { return nil }
        return "f/\(number)"
    }

    /// "auto" or a plain number "100" ... "25600" [R5m2][R6m3].
    private static func iso(_ raw: String) -> String? {
        if raw == "auto" { return "Auto" }
        return isDigits(raw) ? raw : nil
    }

    /// Thirds are `whole_1/3`, whole stops `whole.0`: "+0.0", "-1_1/3", "+2.0" [R5m2][mocks].
    /// Half stops are guessed as "_1/2" or ".5" (no capture seen). Shown with a real minus.
    private static func compensation(_ raw: String) -> String? {
        guard let signChar = raw.first, signChar == "+" || signChar == "-" else { return nil }
        let body = raw.dropFirst()
        let whole: Substring
        var fraction = ""
        if let underscore = body.firstIndex(of: "_") {
            whole = body[..<underscore]
            switch body[body.index(after: underscore)...] {
            case "1/3": fraction = "⅓"
            case "2/3": fraction = "⅔"
            case "1/2": fraction = "½"
            default: return nil
            }
        } else if let dot = body.firstIndex(of: ".") {
            whole = body[..<dot]
            switch body[body.index(after: dot)...] {
            case "0": fraction = ""
            case "5": fraction = "½"
            default: return nil
            }
        } else {
            whole = body
        }
        guard isDigits(whole), let stops = Int(whole) else { return nil }
        if stops == 0 && fraction.isEmpty { return "±0" }
        return (signChar == "-" ? "−" : "+") + (stops == 0 ? "" : String(stops)) + fraction
    }

    /// The R6 Mark III reported these seven drive names in this order [R5m2][mocks].
    /// Unknown modes fall back to the raw name.
    private static let drive: [String: String] = [
        "single": "Single",
        "cont_super_hi": "High+",
        "highspeed": "High",
        "lowspeed": "Low",
        "self_10sec": "10 s timer",
        "self_2sec": "2 s timer",
        "self_continuous": "Timer cont.",
    ]
}

// MARK: - Live view frames

/// One AF frame from live view info, in sensor coordinates.
public struct CCAPIAFFrame: Equatable, Sendable {
    public let x: Int, y: Int, width: Int, height: Int
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

/// A live view reply from `flipdetail?kind=both`.
public struct CCAPILiveViewFrame: Sendable {
    /// The JPEG, 480×320 for "small" on the R6 Mark III.
    public let jpeg: Data?
    /// Width and height of the coordinate space AF frames use (the sensor: 6960×4640 on the R6 Mark III).
    public let sensorSize: (width: Int, height: Int)?
    public let afFrames: [CCAPIAFFrame]

    public init(jpeg: Data?, sensorSize: (width: Int, height: Int)?, afFrames: [CCAPIAFFrame]) {
        self.jpeg = jpeg
        self.sensorSize = sensorSize
        self.afFrames = afFrames
    }

    /// The reply is a run of chunks: 0xFF 0x00, kind (0x00 JPEG, 0x01 info JSON), a 4-byte
    /// big-endian length, the data, then 0xFF 0xFF. Seen on the R6 Mark III (2026-11-30).
    public static func parse(_ data: Data) throws -> CCAPILiveViewFrame {
        let bytes = [UInt8](data)
        var i = 0
        var jpeg: Data?
        var info: [String: Any]?
        while i + 7 <= bytes.count, bytes[i] == 0xFF, bytes[i + 1] == 0x00 {
            let kind = bytes[i + 2]
            let length = Int(bytes[i + 3]) << 24 | Int(bytes[i + 4]) << 16 | Int(bytes[i + 5]) << 8 | Int(bytes[i + 6])
            let start = i + 7
            guard length >= 0, length <= bytes.count - start else { break }  // no overflow on 32-bit watches
            let chunk = Data(bytes[start..<(start + length)])
            switch kind {
            case 0x00: jpeg = chunk
            case 0x01: info = (try? JSONSerialization.jsonObject(with: chunk)) as? [String: Any]
            default: break
            }
            i = start + length + 2  // skip the 0xFF 0xFF end marker
        }
        guard jpeg != nil || info != nil else { throw CCAPIError.badResponse("No live view chunks (\(bytes.count) bytes)") }
        let live = info?["liveviewdata"] as? [String: Any] ?? info ?? [:]
        let image = live["image"] as? [String: Any]
        let size: (width: Int, height: Int)? = {
            guard let w = image?["sizex"] as? Int, let h = image?["sizey"] as? Int, w > 0, h > 0 else { return nil }
            return (w, h)
        }()
        let frames = (live["afframe"] as? [[String: Any]] ?? []).compactMap { f -> CCAPIAFFrame? in
            guard let x = f["x"] as? Int, let y = f["y"] as? Int, let w = f["width"] as? Int, let h = f["height"] as? Int
            else { return nil }
            return CCAPIAFFrame(x: x, y: y, width: w, height: h)
        }
        return CCAPILiveViewFrame(jpeg: jpeg, sensorSize: size, afFrames: frames)
    }
}

private extension URL {
    /// `http://host:port/ccapi` for any URL under it; nil elsewhere.
    var rootOfAPI: URL? {
        guard var parts = URLComponents(url: self, resolvingAgainstBaseURL: false), parts.path.hasPrefix("/ccapi") else { return nil }
        parts.path = "/ccapi"
        parts.query = nil
        return parts.url
    }
}
