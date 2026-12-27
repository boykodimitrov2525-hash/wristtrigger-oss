import Foundation

/// One self-timer shot. The camera's own 2 s timer (the BR-E1 delay press) covers the
/// last two seconds, so the shot still fires if the watch drops the link then; the
/// watch counts the seconds before that and can cancel them.
public struct SelfTimerPlan: Equatable, Sendable {
    /// What the camera's delay press waits after its release (seen on the R6 Mark III).
    public static let cameraSeconds = 2
    public static let range: ClosedRange<Int> = 2...30

    public let totalSeconds: Int

    public init(seconds: Int) {
        totalSeconds = min(max(seconds, Self.range.lowerBound), Self.range.upperBound)
    }

    /// Seconds the watch counts before it sends the camera's delay press. 0: send it at once.
    public var watchSeconds: Int { totalSeconds - Self.cameraSeconds }

    /// True when the camera's own 2 s timer is the whole delay.
    public var cameraOnly: Bool { watchSeconds == 0 }
}

/// A countdown the app shows around the shutter.
public struct Countdown: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        /// The watch is counting. A tap cancels.
        case watch
        /// The camera has the delay press; it fires on its own.
        case camera
    }

    public var end: Date
    /// Length of the whole countdown, for the ring.
    public var total: TimeInterval
    public var phase: Phase

    public init(end: Date, total: TimeInterval, phase: Phase) {
        self.end = end
        self.total = total
        self.phase = phase
    }
}
