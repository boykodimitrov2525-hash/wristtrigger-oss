import Foundation
import TriggerKit

// No radio access. Supply a camera address explicitly to read its model over HTTPS.
if let host = CommandLine.arguments.dropFirst().first {
    let client = CanonCCAPIClient(host: host, port: 443, useHTTPS: true, gate: CCAPIGate())
    let info = try await client.deviceInformation()
    print(info["productname"] ?? "Camera model unavailable")
} else {
    let plan = SelfTimerPlan(seconds: 10)
    print("Timer: \(plan.watchSeconds) seconds on the host, \(SelfTimerPlan.cameraSeconds) on the camera.")
}
