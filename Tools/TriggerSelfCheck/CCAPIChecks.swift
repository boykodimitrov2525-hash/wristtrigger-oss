import Foundation
import TriggerKit

// Checks the CCAPI client against a stubbed camera (URLProtocol, no network) and the
// watch display text. main.swift calls runCCAPIChecks() from top-level code.

/// What the stub camera answers to one request.
private enum StubReply {
    case json(status: Int, body: String)
    case failure(URLError.Code)
}

/// One request the stub camera received.
private struct StubRequest: Sendable {
    let method: String
    let url: URL
    let contentType: String?
    let body: Data?
}

/// Shared state between the checks (one detached task) and URLProtocol's loading thread.
private final class StubCamera: @unchecked Sendable {
    static let shared = StubCamera()
    private let lock = NSLock()
    private var replies: [StubReply] = []
    private var received: [StubRequest] = []

    /// Replies for the next requests, in order. The last one repeats.
    func answer(_ replies: StubReply...) {
        lock.lock(); defer { lock.unlock() }
        self.replies = replies
        received = []
    }

    var requests: [StubRequest] {
        lock.lock(); defer { lock.unlock() }
        return received
    }

    fileprivate func take(_ request: StubRequest) -> StubReply {
        lock.lock(); defer { lock.unlock() }
        received.append(request)
        return replies.count > 1 ? replies.removeFirst() : replies.first ?? .json(status: 404, body: "")
    }
}

private final class StubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else { return }
        let recorded = StubRequest(method: request.httpMethod ?? "GET", url: url,
                                   contentType: request.value(forHTTPHeaderField: "Content-Type"),
                                   body: request.httpBody ?? request.httpBodyStream.map(Self.read))
        switch StubCamera.shared.take(recorded) {
        case .failure(let code):
            client?.urlProtocol(self, didFailWithError: URLError(code))
        case .json(let status, let body):
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {}

    private static func read(_ stream: InputStream) -> Data {
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Collects results off the main thread; main.swift's `check` runs on the main thread after.
private final class CheckLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(Bool, String)] = []

    func add(_ ok: Bool, _ label: String) {
        lock.lock(); defer { lock.unlock() }
        items.append((ok, label))
    }

    var all: [(Bool, String)] {
        lock.lock(); defer { lock.unlock() }
        return items
    }
}

private func ccapiError(_ work: () async throws -> Void) async -> Error? {
    do {
        try await work()
        return nil
    } catch {
        return error
    }
}

private func jsonBody(_ data: Data?) -> [String: String]? {
    data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
}

private func runClientChecks(_ log: CheckLog) async {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    let session = URLSession(configuration: configuration)
    let client = CanonCCAPIClient(host: "192.168.1.2", useHTTPS: false, session: session, gate: nil)
    let camera = StubCamera.shared
    // Synthetic replies use CCAPI field names and number formats. The test
    // values and ranges are deliberately independent of any camera profile.
    let tvReply = #"{"value": "1/125", "ability": ["30\"", "0\"5", "1/60", "1/125", "1/250"]}"#

    camera.answer(.json(status: 200, body: #"{"recordableshots":2960,"remainingtime":null}"#))
    let shots = try? await client.recordableShots()
    log.add(shots == 2960 && camera.requests.first?.url.path == "/ccapi/ver100/shooting/information/recordable",
            "CCAPI: camera-reported shots remaining")
    camera.answer(.json(status: 200, body: #"{"recordableshots":null,"remainingtime":3200}"#))
    let movieShots = try? await client.recordableShots()
    log.add(movieShots == nil, "CCAPI: movie recording time does not imply still shots remaining")
    camera.answer(.json(status: 200, body: #"{"recordableshots":0,"remainingtime":null}"#))
    let fullCard = try? await client.recordableShots()
    log.add(fullCard == 0, "CCAPI: zero remaining shots is a reported value")

    camera.answer(.json(status: 200, body: #"{"batterylist":[{"level":true},{"level":"0"},{"level":100},{"level":255},{"level":"-1"}]}"#))
    let levels = try? await client.batteryLevels()
    log.add(levels == [0, 100], "CCAPI: accept zero and full charge, skip invalid percentages")

    // GET one setting.
    camera.answer(.json(status: 200, body: tvReply))
    let tv = try? await client.setting(.tv)
    log.add(tv == CCAPISetting(name: .tv, value: "1/125", ability: ["30\"", "0\"5", "1/60", "1/125", "1/250"]),
            "CCAPI: GET tv decodes value and ability")
    let get = camera.requests.first
    log.add(get?.method == "GET" && get?.url.path == "/ccapi/ver100/shooting/settings/tv"
            && get?.url.port == 8080 && get?.url.scheme == "http",
            "CCAPI: GET goes to http://host:8080/ccapi/ver100/shooting/settings/tv")

    camera.answer(.json(status: 200, body: #"{"ability": [], "value": "f7.1"}"#))
    let av = try? await client.setting(.av)
    log.add(av?.value == "f7.1" && av?.isWritable == false, "CCAPI: empty ability preserves a read-only aperture")

    camera.answer(.json(status: 200, body: #"{"value": 4200, "ability": {"min": 3800, "max": 4400, "step": 200}}"#))
    let range = try? await client.setting(.colortemperature)
    log.add(range?.value == "4200" && range?.ability == ["3800", "4000", "4200", "4400"],
            "CCAPI: numeric value and min/max/step ability become strings")

    // Bulk GET keeps the settings we know and drops the rest.
    let bulk = """
    {"shootingmode": {"value": "m", "ability": ["p", "tv", "av", "m"]},
     "av": {"value": "f5.6", "ability": ["f4.0", "f5.6", "f8.0"]},
     "tv": \(tvReply),
     "iso": {"value": "auto", "ability": ["auto", "100", "200"]},
     "exposure": {"value": "+0_1/3", "ability": ["-0_1/3", "+0.0", "+0_1/3"]},
     "drive": {"value": "single", "ability": ["single", "highspeed"]},
     "wb": {"value": "auto", "ability": ["auto", "daylight"]},
     "colortemperature": {"value": 6100, "ability": {"min": 2700, "max": 9700, "step": 100}},
     "unknownQuality": {"value": {"size": "small"}, "ability": {"size": ["small", "large"]}}}
    """
    camera.answer(.json(status: 200, body: bulk))
    let all = try? await client.settings()
    // Ignore both an unsupported shooting mode and an unknown nested setting.
    log.add(all.map { Set($0.keys) } == Set([.iso, .tv, .av, .exposure, .drive, .wb, .colortemperature])
            && all?[.exposure]?.value == "+0_1/3" && all?[.iso]?.ability == ["auto", "100", "200"]
            && all?[.drive]?.isWritable == true && all?[.colortemperature]?.value == "6100"
            && all?[.colortemperature]?.ability.count == 71
            && all?[.colortemperature]?.ability.first == "2700"
            && all?[.colortemperature]?.ability.last == "9700",
            "CCAPI: bulk GET keeps our settings, numbers and ranges as text")
    log.add(camera.requests.first?.url.path == "/ccapi/ver100/shooting/settings", "CCAPI: bulk GET path")

    camera.answer(.json(status: 200, body: #"{"tv": \#(tvReply), "iso": {"value": "800", "ability": []}}"#))
    let some = try? await client.settings()
    log.add(some.map { Set($0.keys) } == [.tv, .iso], "CCAPI: bulk GET skips names the camera leaves out")

    // PUT.
    camera.answer(.json(status: 200, body: #"{"value": "1/250"}"#))
    let written = try? await client.set(.tv, to: "1/250")
    let put = camera.requests.first
    log.add(put?.method == "PUT" && put?.url.path == "/ccapi/ver100/shooting/settings/tv" && put?.url.port == 8080,
            "CCAPI: set uses PUT on port 8080 and the setting's path")
    log.add(jsonBody(put?.body) == ["value": "1/250"] && put?.contentType == "application/json",
            "CCAPI: PUT body is {\"value\":\"1/250\"} as application/json")
    log.add(written == CCAPISetting(name: .tv, value: "1/250", ability: []) && camera.requests.count == 1,
            "CCAPI: PUT reply {value} decodes with an empty ability, one request")

    // Errors.
    camera.answer(.json(status: 503, body: #"{"message": "Device busy"}"#))
    let busy = await ccapiError { _ = try await client.set(.iso, to: "400") }
    log.add(busy as? CCAPIError == .http(status: 503, message: "Device busy"), "CCAPI: 503 Device busy maps to .http(503, message)")

    camera.answer(.json(status: 400, body: ""))
    let bad = await ccapiError { _ = try await client.setting(.av) }
    log.add(bad as? CCAPIError == .http(status: 400, message: nil), "CCAPI: error without a body maps to .http(400, nil)")

    camera.answer(.failure(.timedOut))
    let timeout = await ccapiError { _ = try await client.settings() }
    if case .notReachable? = timeout as? CCAPIError {
        log.add(true, "CCAPI: timeout maps to .notReachable")
    } else {
        log.add(false, "CCAPI: timeout maps to .notReachable (got \(String(describing: timeout)))")
    }

    camera.answer(.failure(.cannotConnectToHost))
    let refused = await ccapiError { _ = try await client.setting(.tv) }
    if case .notReachable? = refused as? CCAPIError {
        log.add(true, "CCAPI: connection refused maps to .notReachable")
    } else {
        log.add(false, "CCAPI: connection refused maps to .notReachable (got \(String(describing: refused)))")
    }

    for (body, label) in [("<html>not json</html>", "garbage"), ("[1, 2]", "a JSON array"), (#"{"ability": []}"#, "no value")] {
        camera.answer(.json(status: 200, body: body))
        let garbled = await ccapiError { _ = try await client.setting(.tv) }
        if case .badResponse? = garbled as? CCAPIError {
            log.add(true, "CCAPI: \(label) maps to .badResponse")
        } else {
            log.add(false, "CCAPI: \(label) maps to .badResponse (got \(String(describing: garbled)))")
        }
    }

    camera.answer(.json(status: 200, body: #"{"manufacturer": "Canon.Inc", "productname": "Canon EOS R6m3", "count": 3}"#))
    let info = try? await client.deviceInformation()
    log.add(info == ["manufacturer": "Canon.Inc", "productname": "Canon EOS R6m3"]
            && camera.requests.first?.url.path == "/ccapi/ver100/deviceinformation",
            "CCAPI: device information keeps string fields")

    let https = CanonCCAPIClient(host: "camera.local", port: 443, useHTTPS: true, session: session, gate: nil)
    camera.answer(.json(status: 200, body: tvReply))
    _ = try? await https.setting(.tv)
    let secure = camera.requests.first?.url
    log.add(secure?.scheme == "https" && secure?.host == "camera.local" && secure?.port == 443, "CCAPI: HTTPS and port are honoured")

    // Through a gate, the API root is asked before the first request and not again right after.
    let gated = CanonCCAPIClient(host: "192.168.1.2", session: session, gate: CCAPIGate(coolDown: 0))
    camera.answer(.json(status: 200, body: "{}"), .json(status: 200, body: tvReply))
    let first = try? await gated.setting(.tv)
    _ = try? await gated.setting(.tv)
    log.add(first?.value == "1/125" && camera.requests.map(\.url.path)
                == ["/ccapi", "/ccapi/ver100/shooting/settings/tv", "/ccapi/ver100/shooting/settings/tv"],
            "CCAPI: the API root is asked first, once, before other requests")
    let silent = CanonCCAPIClient(host: "192.168.1.2", session: session, gate: CCAPIGate(coolDown: 0))
    camera.answer(.json(status: 503, body: ""))
    let unsent = await ccapiError { _ = try await silent.setting(.tv) }
    log.add(unsent != nil && camera.requests.map(\.url.path) == ["/ccapi"],
            "CCAPI: nothing else is sent when the API root doesn't answer well")
}

/// Events from requests run through a gate, with the time each one began and ended.
private final class GateRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var inFlight = 0
    private(set) var maxInFlight = 0
    private(set) var began: [Int] = []
    private(set) var ended: [Int: Date] = [:]
    private(set) var startedAt: [Int: Date] = [:]

    func begin(_ id: Int) {
        lock.lock(); defer { lock.unlock() }
        inFlight += 1
        maxInFlight = max(maxInFlight, inFlight)
        began.append(id)
        startedAt[id] = Date()
    }

    func end(_ id: Int) {
        lock.lock(); defer { lock.unlock() }
        inFlight -= 1
        ended[id] = Date()
    }

    func snapshot() -> (max: Int, began: [Int], started: [Int: Date], ended: [Int: Date]) {
        lock.lock(); defer { lock.unlock() }
        return (maxInFlight, began, startedAt, ended)
    }
}

private func pause(_ seconds: Double) async {
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
}

// Wait for an observed event. The timeout bounds failures on a stalled executor.
private func observed(_ condition: () async -> Bool) async -> Bool {
    let limit = ContinuousClock.now.advanced(by: .seconds(3))
    while !(await condition()) {
        guard ContinuousClock.now < limit else { return false }
        await pause(0.002)
    }
    return true
}

private func runGateChecks(_ log: CheckLog) async {
    // One at a time, in the order asked.
    let gate = CCAPIGate(coolDown: 0)
    let order = GateRecorder()
    let orderedHold = AsyncStream<Void>.makeStream()
    var enqueuedInOrder = true
    var tasks: [Task<Void, Never>] = []
    for id in 0..<5 {
        tasks.append(Task {
            _ = try? await gate.run { () -> Int in
                order.begin(id)
                if id == 0 { for await _ in orderedHold.stream {} }
                order.end(id)
                return id
            }
        })
        let admitted = await observed {
            if id == 0 { return order.snapshot().began == [0] }
            return await gate.queuedRequestCount == id
        }
        if !admitted { enqueuedInOrder = false; break }
    }
    orderedHold.continuation.finish()
    for task in tasks { await task.value }
    let seen = order.snapshot()
    log.add(seen.max == 1, "CCAPI gate: one request at a time (max \(seen.max))")
    log.add(enqueuedInOrder && seen.began == [0, 1, 2, 3, 4], "CCAPI gate: requests go out in the order asked (\(seen.began))")

    // A started request runs to the end when its caller is cancelled.
    let running = GateRecorder()
    let activeHold = AsyncStream<Void>.makeStream()
    let first = Task { () -> Error? in
        do {
            try await gate.run {
                running.begin(1)
                for await _ in activeHold.stream {}
                running.end(1)
            }
            return nil
        } catch { return error }
    }
    let active = await observed { running.snapshot().began == [1] }
    let second = Task { _ = try? await gate.run { () -> Int in running.begin(2); running.end(2); return 2 } }
    let behindFirst = await observed { await gate.queuedRequestCount == 1 }
    first.cancel()
    activeHold.continuation.finish()
    let firstError = await first.value
    await second.value
    let after = running.snapshot()
    log.add(active && behindFirst && firstError is CancellationError, "CCAPI gate: cancelled caller gets CancellationError")
    log.add(after.ended[1] != nil, "CCAPI gate: a started request isn't cut off by its caller's cancel")
    if let end1 = after.ended[1], let start2 = after.started[2] {
        log.add(start2 >= end1, "CCAPI gate: next request waits for the cancelled one's reply")
    } else {
        log.add(false, "CCAPI gate: next request waits for the cancelled one's reply (missing events)")
    }

    // A caller cancelled while waiting sends nothing.
    let waitingLog = GateRecorder()
    let blocker = GateRecorder()
    let waitingHold = AsyncStream<Void>.makeStream()
    let holder = Task {
        try? await gate.run {
            blocker.begin(0)
            for await _ in waitingHold.stream {}
            blocker.end(0)
        }
    }
    let held = await observed { blocker.snapshot().began == [0] }
    let waiter = Task { () -> Error? in
        do {
            _ = try await gate.run { () -> Int in waitingLog.begin(9); waitingLog.end(9); return 9 }
            return nil
        } catch { return error }
    }
    let queued = await observed { await gate.queuedRequestCount == 1 }
    waiter.cancel()
    waitingHold.continuation.finish()
    let waiterError = await waiter.value
    await holder.value
    log.add(held && queued && waiterError is CancellationError && waitingLog.snapshot().began.isEmpty,
            "CCAPI gate: a caller cancelled while waiting sends nothing")

    // After a request with no answer, the failing caller hears at once, the next request
    // waits out the cool-down, and the cool-down doubles while answers stay away.
    let cooling = CCAPIGate(coolDown: 0.2, maxCoolDown: 1)
    let times = GateRecorder()
    let noAnswer: @Sendable () async throws -> Int = { throw CCAPIError.notReachable("timed out") }
    let failedAt = Date()
    _ = try? await cooling.run(noAnswer)
    let heardAfter = Date().timeIntervalSince(failedAt)
    log.add(heardAfter < 0.1, "CCAPI gate: a caller with no answer hears at once (\(String(format: "%.2f", heardAfter)) s)")
    let secondAt = Date()
    _ = try? await cooling.run(noAnswer)
    let firstPause = Date().timeIntervalSince(secondAt)
    let third = Date()
    _ = try? await cooling.run { () -> Int in times.begin(3); times.end(3); return 3 }
    let secondPause = Date().timeIntervalSince(third)
    log.add(firstPause >= 0.18 && secondPause >= 0.38,
            "CCAPI gate: cool-down after no answer, doubling (\(String(format: "%.2f", firstPause)) s, \(String(format: "%.2f", secondPause)) s)")
    let afterAnswer = Date()
    _ = try? await cooling.run { () -> Int in 4 }
    log.add(Date().timeIntervalSince(afterAnswer) < 0.1, "CCAPI gate: no cool-down after an answer")

    // A caller cancelled during the cool-down sends nothing.
    _ = try? await cooling.run(noAnswer)
    let coolingLog = GateRecorder()
    let inCoolDown = Task { () -> Error? in
        do {
            _ = try await cooling.run { () -> Int in coolingLog.begin(5); coolingLog.end(5); return 5 }
            return nil
        } catch { return error }
    }
    await pause(0.05)
    inCoolDown.cancel()
    let coolError = await inCoolDown.value
    log.add(coolError is CancellationError && coolingLog.snapshot().began.isEmpty,
            "CCAPI gate: a caller cancelled during the cool-down sends nothing")

    // A shot whose turn comes too late isn't sent.
    let late = CCAPIGate(coolDown: 0)
    let lateLog = GateRecorder()
    let busy = Task { _ = try? await late.run { () -> Int in await pause(0.15); return 0 } }
    await pause(0.02)
    let lateError: Error?
    do {
        _ = try await late.run(notAfter: Date().addingTimeInterval(0.05)) { () -> Int in lateLog.begin(6); lateLog.end(6); return 6 }
        lateError = nil
    } catch { lateError = error }
    await busy.value
    log.add(lateError is CancellationError && lateLog.snapshot().began.isEmpty, "CCAPI gate: a too-late shot is dropped unsent")

    let greetingGate = CCAPIGate(coolDown: 0)
    let greetingLog = GateRecorder()
    do {
        _ = try await greetingGate.run(notAfter: Date().addingTimeInterval(0.04), hello: {
            await pause(0.12)
        }) {
            greetingLog.begin(8)
            return 8
        }
        log.add(false, "CCAPI gate: a shot that expires during greeting is dropped")
    } catch {
        log.add(error is CancellationError && greetingLog.snapshot().began.isEmpty,
                "CCAPI gate: a shot that expires during greeting is dropped")
    }

    // A request with no reply is abandoned at its deadline.
    let stuck = CCAPIGate(coolDown: 0)
    let stuckAt = Date()
    let stuckError: Error?
    do {
        _ = try await stuck.run(deadline: 0.1) { () -> Int in try await Task.sleep(nanoseconds: 5_000_000_000); return 7 }
        stuckError = nil
    } catch { stuckError = error }
    let stuckFor = Date().timeIntervalSince(stuckAt)
    if case .notReachable? = stuckError as? CCAPIError, stuckFor < 1 {
        log.add(true, "CCAPI gate: no reply by the deadline counts as not reachable (\(String(format: "%.2f", stuckFor)) s)")
    } else {
        log.add(false, "CCAPI gate: no reply by the deadline counts as not reachable (got \(String(describing: stuckError)) after \(stuckFor) s)")
    }
}

@MainActor
private func runDisplayChecks() {
    typealias D = CCAPIDisplay
    let cases: [(CCAPISettingName, String, String)] = [
        (.tv, "1/125", "1/125"), (.tv, "1/8000", "1/8000"), (.tv, "0\"5", "0.5″"), (.tv, "30\"", "30″"),
        (.tv, "3\"2", "3.2″"), (.tv, "bulb", "Bulb"), (.tv, "1/x", "1/x"),
        (.av, "f5.6", "f/5.6"), (.av, "f10", "f/10"), (.av, "f2.0", "f/2.0"), (.av, "--", "--"),
        (.iso, "auto", "Auto"), (.iso, "25600", "25600"), (.iso, "H1", "H1"),
        (.exposure, "+1_1/3", "+1⅓"), (.exposure, "-0_2/3", "−⅔"), (.exposure, "+0.0", "±0"),
        (.exposure, "-2.0", "−2"), (.exposure, "+3.0", "+3"), (.exposure, "+0_1/2", "+½"), (.exposure, "1/3", "1/3"),
        (.drive, "single", "Single"), (.drive, "highspeed", "High"), (.drive, "cont_super_hi", "High+"),
        (.drive, "self_2sec", "2 s timer"), (.drive, "new_mode", "new_mode"),
    ]
    for (name, raw, expected) in cases {
        let shown = D.text(name, raw)
        check(shown == expected, "CCAPI display: \(name.rawValue) \(raw) -> \(expected)\(shown == expected ? "" : " (got \(shown))")")
    }
    check(CCAPISettingName.allCases.map(D.label) == ["ISO", "Shutter", "Aperture", "Exp. comp", "Drive", "AF", "AF area",
                                                    "Metering", "Tracking", "Picture Style", "White balance", "Kelvin"], "CCAPI display: labels")
}

/// Exercise the production controller through the stub transport, including overlapping taps.
@MainActor
func checkSettingSteps() {
    for name in CCAPISettingName.allCases {
        let options = ["1", "2", "3"]
        let camera = ExposureControl.preview(.ready, settings: [CCAPISetting(name: name, value: "2", ability: options)])
        camera.step(name, by: 1)
        let raised = camera.confirmedValue(of: name)
        camera.step(name, by: 1)
        camera.step(name, by: -1)
        check(raised == "3" && camera.confirmedValue(of: name) == "2",
              "immediate +, upper limit and − for " + name.rawValue)
    }
    let suite = "SettingSteps." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let control = ExposureControl(defaults: defaults, session: URLSession(configuration: config))
    let camera = StubCamera.shared
    let iso = #"{"iso":{"value":"100","ability":["100","200","400"]}}"#
    camera.answer(.json(status: 200, body: "{}"), .json(status: 200, body: iso),
                  .json(status: 404, body: "{}"), .json(status: 200, body: "{}"))
    control.configure(address: "stub.invalid")
    func spin(until finished: () -> Bool) {
        let end = Date().addingTimeInterval(2)
        while !finished() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
    }
    spin { !control.isRefreshing }
    camera.answer(.json(status: 200, body: #"{"value":"200"}"#),
                  .json(status: 200, body: #"{"value":"400"}"#),
                  .json(status: 200, body: #"{"value":"200"}"#),
                  .json(status: 200, body: iso.replacingOccurrences(of: #""value":"100""#, with: #""value":"200""#)),
                  .json(status: 404, body: "{}"))
    control.step(.iso, by: 1)
    control.step(.iso, by: 1)
    control.step(.iso, by: -1)
    spin { camera.requests.count >= 3 && control.confirmedValue(of: .iso) == "200" }
    let sent = camera.requests.filter { $0.method == "PUT" }.compactMap { jsonBody($0.body)?["value"] }
    check(sent == ["200", "400", "200"] && control.settings[.iso]?.value == "200",
          "three rapid ISO taps send three ordered settings and settle on the camera reply")
    spin { !control.isRefreshing }
    camera.answer(.json(status: 503, body: #"{"message":"Device busy"}"#),
                  .json(status: 200, body: iso), .json(status: 404, body: "{}"))
    control.step(.iso, by: 1)
    control.step(.iso, by: -1)
    spin { !control.isPending(.iso) && !control.isRefreshing }
    check(camera.requests.filter { $0.method == "PUT" }.count == 1
          && control.confirmedValue(of: .iso) == "100" && control.settings[.iso]?.value == "100",
          "rejection drops queued steps and restores the camera readback")

}

/// Runs the CCAPI checks. Call from the main thread; it blocks until the stubbed requests finish.
@MainActor
func runCCAPIChecks() {
    let log = CheckLog()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        await runClientChecks(log)
        await runGateChecks(log)
        done.signal()
    }
    let finished = done.wait(timeout: .now() + 30) == .success
    for (ok, label) in log.all { check(ok, label) }
    check(finished, "CCAPI: stubbed client checks finished within 30 s")
    runDisplayChecks()
}
