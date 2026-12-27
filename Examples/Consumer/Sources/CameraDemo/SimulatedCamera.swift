import Foundation
import TriggerKit

/// One virtual camera per demo process. Only this ephemeral session uses the
/// protocol. Requests are handled here even if their path is unexpected.
final class SimulatedCamera: URLProtocol, @unchecked Sendable {
    static func makeClient() -> CanonCCAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SimulatedCamera.self]
        return CanonCCAPIClient(host: "demo.invalid", session: URLSession(configuration: config))
    }

    private struct Camera {
        var iso = "100"
        var shots = 12
        var shutterRequests = 0
        var busyOnce = false
    }

    private final class State: @unchecked Sendable {
        let lock = NSLock()
        var camera = Camera()
    }

    private static let state = State()
    static var shutterRequests: Int { state.lock.withLock { state.camera.shutterRequests } }
    static func rejectNextShot() { state.lock.withLock { state.camera.busyOnce = true } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, url.host == "demo.invalid" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let fields = body()
        let (code, json) = Self.state.lock.withLock {
            Self.reply(to: request.httpMethod, path: url.path, fields: fields, camera: &Self.state.camera)
        }
        guard let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]),
              let data = try? JSONSerialization.data(withJSONObject: json) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    private func body() -> [String: Any]? {
        if let data = request.httpBody {
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        return try? JSONSerialization.jsonObject(with: stream) as? [String: Any]
    }

    private static func reply(to method: String?, path: String, fields: [String: Any]?,
                              camera: inout Camera) -> (Int, [String: Any]) {
        let values = ["100", "200", "400", "800", "1600"]
        switch (method, path) {
        case ("GET", "/ccapi"):
            return (200, [:])
        case ("GET", "/ccapi/ver100/shooting/settings/iso"):
            return (200, ["value": camera.iso, "ability": values])
        case ("PUT", "/ccapi/ver100/shooting/settings/iso"):
            guard let iso = fields?["value"] as? String, values.contains(iso) else {
                return (400, ["message": "Unsupported ISO"])
            }
            camera.iso = iso
            return (200, ["value": iso])
        case ("GET", "/ccapi/ver100/shooting/information/recordable"):
            return (200, ["recordableshots": camera.shots])
        case ("POST", "/ccapi/ver100/shooting/control/shutterbutton"):
            camera.shutterRequests += 1
            guard fields?["af"] as? Bool == true else { return (400, ["message": "Expected AF"]) }
            if camera.busyOnce {
                camera.busyOnce = false
                return (503, ["message": "Device busy"])
            }
            guard camera.shots > 0 else { return (503, ["message": "Card full"]) }
            camera.shots -= 1
            return (200, [:])
        default:
            return (404, ["message": "Unsupported demo command"])
        }
    }
}
