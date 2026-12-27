import Foundation
import Testing
@testable import TriggerKit

/// The delegate returns its decision directly. No URL task is resumed.
private final class ChallengeSender: NSObject, URLAuthenticationChallengeSender {
    func use(_ credential: URLCredential, for challenge: URLAuthenticationChallenge) {}
    func continueWithoutCredential(for challenge: URLAuthenticationChallenge) {}
    func cancel(_ challenge: URLAuthenticationChallenge) {}
}

@Test func cameraCredentialsStayOnTheSelectedHTTPSOrigin() async throws {
    let credential = URLCredential(user: "tester", password: "example", persistence: .none)
    let delegate = CCAPIAuthDelegate(host: "camera.invalid", port: 8443, credential: credential)
    let session = ExposureControl.cameraSession()
    defer { session.invalidateAndCancel() }
    let url = try #require(URL(string: "https://camera.invalid:8443/ccapi"))
    let task = session.dataTask(with: url)

    func answer(host: String = "camera.invalid", port: Int = 8443, scheme: String = "https",
                method: String = NSURLAuthenticationMethodHTTPBasic,
                failures: Int = 0, proxy: Bool = false) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = proxy
            ? URLProtectionSpace(proxyHost: host, port: port, type: NSURLProtectionSpaceHTTPSProxy,
                                 realm: "Camera", authenticationMethod: method)
            : URLProtectionSpace(host: host, port: port, protocol: scheme,
                                 realm: "Camera", authenticationMethod: method)
        let challenge = URLAuthenticationChallenge(protectionSpace: space, proposedCredential: nil,
                                                    previousFailureCount: failures, failureResponse: nil,
                                                    error: nil, sender: ChallengeSender())
        return await delegate.urlSession(session, task: task, didReceive: challenge)
    }

    for method in [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest] {
        let (decision, login) = await answer(host: "CAMERA.invalid", method: method)
        #expect(decision == .useCredential && login === credential)
        #expect(login?.persistence == URLCredential.Persistence.none)
    }
    for (decision, login) in [await answer(host: "another.invalid"), await answer(port: 443),
                              await answer(scheme: "http"), await answer(failures: 1), await answer(proxy: true)] {
        #expect(decision == .rejectProtectionSpace && login == nil)
    }
    let (decision, login) = await answer(method: NSURLAuthenticationMethodServerTrust)
    #expect(decision == .performDefaultHandling && login == nil)
}

@Test func cameraSessionRefusesRedirectsAndStoredCredentials() async throws {
    let session = ExposureControl.cameraSession()
    defer { session.invalidateAndCancel() }
    let config = session.configuration
    #expect(config.urlCredentialStorage == nil && config.httpCookieStorage == nil)
    #expect(!config.httpShouldSetCookies && config.urlCache == nil)

    let delegate = CCAPIAuthDelegate(host: "camera.invalid", port: 443, credential: nil)
    let url = try #require(URL(string: "https://camera.invalid/ccapi"))
    let task = session.dataTask(with: url)
    for target in ["https://another.invalid/ccapi", "http://camera.invalid/ccapi", "https://camera.invalid/redirect"] {
        let response = try #require(HTTPURLResponse(url: url, statusCode: 307, httpVersion: nil,
                                                   headerFields: ["Location": target]))
        let destination = try #require(URL(string: target))
        let redirect = await delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                 newRequest: URLRequest(url: destination))
        #expect(redirect == nil)
    }
}
