import Foundation
import Testing
@testable import TriggerKit

/// All URLs, including errors and data from live view, stay inside this process.
final class CameraStub: URLProtocol, @unchecked Sendable {
    private struct Entry {
        let path: String
        let action: String?
    }
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [Entry] = []
        func append(_ entry: Entry) { lock.withLock { entries.append(entry) } }
        func snapshot() -> [Entry] { lock.withLock { entries } }
        func clear() { lock.withLock { entries.removeAll() } }
    }
    private static let log = Log()
    static var requests: [String] { log.snapshot().map(\.path) }
    static var actions: [String] { log.snapshot().compactMap(\.action) }

    // Start and stop are sent to the same URL. Check the actual command, including
    // when URLSession has converted the request body to a stream.
    private static func action(in request: URLRequest) -> String? {
        guard request.httpMethod == "POST" else { return nil }
        let object: Any?
        if let data = request.httpBody {
            object = try? JSONSerialization.jsonObject(with: data)
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            object = try? JSONSerialization.jsonObject(with: stream)
        } else { return nil }
        let fields = object as? [String: Any]
        return (fields?["action"] ?? fields?["liveviewsize"]) as? String
    }

    static func session() -> URLSession {
        log.clear()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CameraStub.self]
        return URLSession(configuration: config)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let host = url.host ?? ""
        let path = url.path
        Self.log.append(Entry(path: (request.httpMethod ?? "") + " " + url.absoluteString,
                              action: Self.action(in: request)))
        if host == "untrusted.invalid" || host == "login.invalid" {
            let code: URLError.Code = host == "untrusted.invalid" ? .serverCertificateUntrusted : .userAuthenticationRequired
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        }
        var code = 200
        var body = "{}"
        if path.hasSuffix("/settings") {
            switch host {
            case "unauthorized.invalid": code = 401
            case "forbidden.invalid": code = 403
            case "missing.invalid": code = 404
            case "redirect.invalid": code = 302
            case "empty.invalid": break
            case "html.invalid": body = "<html>Not a camera</html>"
            default: body = #"{"iso":{"value":"100","ability":["100","200"]}}"#
            }
        } else if path.hasSuffix("/flipdetail") && host == "live-login.invalid" {
            code = 401
        } else if path.hasSuffix("/settings/iso") && host == "expired.invalid" {
            code = 401
        } else if path.hasSuffix("/trackingsetting") {
            code = host == "rejected.invalid" ? 401 : 404
        } else if path.hasSuffix("/recordable") {
            code = host == "locked.invalid" ? 403 : 404
        } else if host == "partial.invalid" && path.hasSuffix("/batterylist") {
            code = 503
        } else if path.hasSuffix("/deviceinformation") {
            body = #"{"productname":"Test Camera"}"#
        } else if host == "grip.invalid" && path.hasSuffix("/batterylist") {
            body = #"{"batterylist":[{"level":-1},{"level":"73"},{"level":false},{"level":"101"},{"level":51},{"level":3.5},null]}"#
        } else if path.hasSuffix("/batterylist") {
            body = #"{"batterylist":[{"level":"63"}]}"#
        } else if path.hasSuffix("/shutterbutton") && host == "expired.invalid" {
            code = 401
        }
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil,
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
func waitFor(_ predicate: () -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(3))
    while !predicate() && ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(10)) }
    try #require(predicate())
}

@Suite(.serialized)
@MainActor
struct ConnectionTests {
    @Test func invalidGripReadingsDoNotMaskTheLowestValidBattery() async throws {
        let camera = CanonCCAPIClient(host: "grip.invalid", session: CameraStub.session())
        let levels = try await camera.batteryLevels()
        #expect(levels == [73, 51])
        #expect(levels.min() == 51)
    }

    @Test func parseAddresses() {
        #expect(CameraEndpoint("camera.local")?.port == 443)
        #expect(CameraEndpoint("[fe80::1]:8443")?.port == 8443)
        #expect(CameraEndpoint("192.168.3.2", useHTTPS: false)?.port == 8080)
        #expect(CameraEndpoint("172.31.0.4:80", useHTTPS: false)?.port == 80)
        for value in ["172.32.0.1", "8.8.8.8", "camera.local", "10.0.0.999", "127.1", "::1"] {
            #expect(CameraEndpoint(value, useHTTPS: false) == nil)
        }
        for value in ["", "http://host", "name@host", "camera#frag", "host:0", "[bad]:90",
                      "host:65536", "host:+8", "10.0.0.999", "bad host", "user:pass@camera"] {
            #expect(CameraEndpoint(value) == nil)
        }
    }

    @Test func secureDefaultsAndRootGreeting() async throws {
        let session = CameraStub.session()
        let camera = CanonCCAPIClient(host: "camera.invalid", session: session)
        _ = try await camera.settings()
        #expect(CameraStub.requests == ["GET https://camera.invalid:443/ccapi",
                                        "GET https://camera.invalid:443/ccapi/ver100/shooting/settings"])
        let credential = URLCredential(user: "user", password: "example", persistence: .none)
        let insecure = CanonCCAPIClient(host: "10.0.0.3", useHTTPS: false,
                                        session: session, credential: credential)
        await #expect(throws: CCAPIError.self) { _ = try await insecure.settings() }
        let publicHost = CanonCCAPIClient(host: "camera.invalid", useHTTPS: false, session: session)
        await #expect(throws: CCAPIError.self) { _ = try await publicHost.settings() }
        #expect(CameraStub.requests.count == 2)
    }

    @Test func rejectedEndpointsNeverEnableShooting() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let wifi = ExposureControl(defaults: defaults, session: CameraStub.session())
        let remote = CameraRemote(defaults: defaults)
        remote.wifi = wifi
        for host in ["unauthorized", "forbidden", "missing", "html", "empty", "redirect", "rejected"] {
            try #require(wifi.configure(address: host + ".invalid"))
            try await waitFor { !wifi.isRefreshing }
            if case .failed = wifi.status {} else { Issue.record("Expected rejected camera: \(host)") }
            #expect(!remote.captureReady)
            remote.shutterAction()
        }
        #expect(CameraStub.requests.allSatisfy { $0.hasPrefix("GET ") })
    }

    @Test func forgetClearsBothLinksAndQueuedCommands() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(UUID().uuidString, forKey: "TriggerKit.cameraIdentifier")
        defaults.set("Test", forKey: "TriggerKit.cameraName")
        let session = CameraStub.session()
        let wifi = ExposureControl(defaults: defaults, session: session)
        let remote = CameraRemote(defaults: defaults)
        remote.wifi = wifi
        try #require(wifi.configure(address: "camera.invalid"))
        try await waitFor { wifi.reachable }
        #expect(remote.isPaired && remote.captureReady)
        let oldClient = try #require(wifi.client)
        let oldID = wifi.connectionID
        let focus = FocusControl(exposure: wifi)
        focus.setVisible(true)
        remote.shutterAction()
        remote.forget()
        remote.shutterAction()
        #expect(!remote.isPaired && !remote.captureReady)
        #expect(wifi.address.isEmpty && wifi.settings.isEmpty && wifi.batteryLevels.isEmpty)
        #expect(wifi.status == .notSetUp && focus.state == .off)
        #expect(ExposureControl(defaults: defaults, session: session).address.isEmpty)
        try #require(wifi.configure(address: "camera.invalid"))
        try await waitFor { wifi.reachable }
        #expect(oldID != wifi.connectionID)
        await #expect(throws: CancellationError.self) { try await oldClient.shoot(af: false) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(!CameraStub.requests.contains { $0.hasPrefix("POST ") })
        #expect(remote.pressCount == 0)
    }

    @Test func credentialsAndInsecureOptInAreSessionOnly() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("10.0.0.45", forKey: "TriggerKit.ccapiAddress")
        let session = CameraStub.session()
        let wifi = ExposureControl(defaults: defaults, session: session)
        #expect(wifi.address.isEmpty)
        #expect(!wifi.configure(address: "10.0.0.1", useHTTPS: false, username: "test", password: "example"))
        #expect(!wifi.configure(address: "camera.invalid", username: "test"))
        try #require(wifi.configure(address: "camera.invalid", username: "test", password: "example"))
        try await waitFor { wifi.reachable }
        let restored = ExposureControl(defaults: defaults, session: session)
        #expect(restored.requiresLogin && restored.client == nil && !restored.reachable)
        #expect(!defaults.persistentDomain(forName: suite)!.values.contains { $0 as? String == "example" })
        try #require(wifi.configure(address: "10.0.0.2", useHTTPS: false))
        try await waitFor { wifi.reachable }
        #expect(ExposureControl(defaults: defaults, session: session).address.isEmpty)
        #expect(CameraStub.requests.contains("GET http://10.0.0.2:8080/ccapi"))
    }

    @Test func switchingCamerasReleasesOnlyTheOriginalHold() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let wifi = ExposureControl(defaults: defaults, session: CameraStub.session())
        let remote = CameraRemote(defaults: defaults)
        remote.wifi = wifi
        try #require(wifi.configure(address: "first.invalid"))
        try await waitFor { remote.captureReady }
        remote.shutterDown()
        try await waitFor { remote.pressCount == 1 }
        try #require(remote.photoHeld)
        try #require(wifi.configure(address: "second.invalid"))
        #expect(!remote.photoHeld)
        try await waitFor { wifi.reachable && CameraStub.requests.filter { $0.hasPrefix("POST ") }.count == 2 }
        remote.shutterUp()
        let manual = "POST https://first.invalid:443/ccapi/ver100/shooting/control/shutterbutton/manual"
        #expect(CameraStub.requests.filter { $0.hasPrefix("POST ") } == [manual, manual])
        #expect(CameraStub.actions == ["full_press", "release"])
    }

    @Test func invalidTimeoutDoesNotSend() async throws {
        let session = CameraStub.session()
        for timeout in [0, -1, .nan, Double.infinity] {
            let client = CanonCCAPIClient(host: "camera.invalid", session: session, timeout: timeout)
            await #expect(throws: CCAPIError.self) { _ = try await client.settings() }
        }
        #expect(CameraStub.requests.isEmpty)
    }

    @Test func optionalStatusDoesNotDisableCapture() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let wifi = ExposureControl(defaults: defaults, session: CameraStub.session())
        try #require(wifi.configure(address: "partial.invalid"))
        try await waitFor { wifi.reachable }
        #expect(await wifi.readCameraStatus() == nil)
        try #require(wifi.reachable && wifi.status == .ready)
        #expect(CameraStub.requests.contains { $0.hasSuffix("/recordable") })
        wifi.probe()
        try await waitFor { wifi.productName == "Test Camera" || !wifi.reachable }
        #expect(wifi.reachable && wifi.status == .ready)
        #expect(wifi.batteryLevels.isEmpty)
    }

    @Test func statusWaitsForSetupAndRejectsLostAccess() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let wifi = ExposureControl(defaults: defaults, session: CameraStub.session())
        try #require(wifi.configure(address: "locked.invalid"))
        #expect(await wifi.readCameraStatus() == nil)
        #expect(CameraStub.requests.contains { $0.hasSuffix("/recordable") })
        #expect(!wifi.reachable)
        guard case .failed = wifi.status else {
            Issue.record("Status endpoint rejected the login")
            return
        }
    }

    @Test func connectionLossDisablesFurtherCommands() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let wifi = ExposureControl(defaults: defaults, session: CameraStub.session())
        try #require(wifi.configure(address: "expired.invalid"))
        try await waitFor { wifi.reachable }
        wifi.shoot()
        wifi.shoot()
        try await waitFor { !wifi.reachable }
        try await Task.sleep(for: .milliseconds(60))
        #expect(CameraStub.requests.filter { $0.hasPrefix("POST ") }.count == 1)
    }
}
