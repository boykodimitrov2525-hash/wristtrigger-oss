import Foundation
import Testing
import TriggerKit

@Test func bluetoothShutterSequence() {
    typealias Remote = CanonRemoteProtocol
    #expect(Remote.pressByte(.release, mode: .immediate) == 0x8c)
    #expect(Remote.releaseByte(mode: .immediate) == 0x0c)
}

@Test func focusGeometryHandlesInvalidValues() {
    let point = FocusControl.sensorPoint(CGPoint(x: CGFloat.nan, y: 1), sensor: (12, Int.max))
    #expect(point.0 == 0 && point.1 == Int.max)
    let frame = CCAPIAFFrame(x: 0, y: 0, width: 1, height: 1)
    #expect(FocusControl.normalized([frame], sensor: (0, 0)).isEmpty)
}
