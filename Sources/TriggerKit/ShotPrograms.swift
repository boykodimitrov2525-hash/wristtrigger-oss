import Foundation

/// The values the time-lapse settings step through. Sliders on a small screen
/// work better over a short list than over every second from 1 to 600.
public enum ShotChoices {
    public static let intervalSeconds = [1, 2, 3, 4, 5, 6, 8, 10, 15, 20, 30, 45, 60, 90, 120, 180, 300, 600]
    public static let intervalShots = [5, 10, 20, 30, 50, 100, 150, 200, 300, 500, 999]

    /// Index of the list value closest to `value`.
    public static func nearestIndex(_ value: Int, in list: [Int]) -> Int {
        // The signed difference may exceed Int.max for an invalid stored preference.
        func distance(_ candidate: Int) -> UInt {
            UInt(bitPattern: max(candidate, value) &- min(candidate, value))
        }
        return list.indices.min { distance(list[$0]) < distance(list[$1]) } ?? 0
    }

    /// Keeps a stored value to one of the list's values.
    public static func snap(_ value: Int, to list: [Int]) -> Int {
        list.isEmpty ? value : list[nearestIndex(value, in: list)]
    }
}

/// Seconds as the watch shows them: "45 s", "1:30 min", "10 min".
public enum ShotTime {
    public static func text(_ seconds: Int) -> String {
        guard seconds >= 60 else { return "\(seconds) s" }
        let minutes = seconds / 60, rest = seconds % 60
        return rest == 0 ? "\(minutes) min" : String(format: "%d:%02d min", minutes, rest)
    }

    /// For the shutter disc: "45" or "1:30".
    public static func clock(_ seconds: Int) -> String {
        seconds < 60 ? "\(seconds)" : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

/// A time-lapse: `shots` photos, one every `intervalSeconds`, the first at once.
public struct IntervalPlan: Equatable, Sendable {
    public let intervalSeconds: Int
    public let shots: Int

    public init(intervalSeconds: Int, shots: Int) {
        self.intervalSeconds = max(1, intervalSeconds)
        self.shots = max(1, shots)
    }

    /// From the first shot to the last, capped at Int.max for oversized inputs.
    public var runSeconds: Int {
        let duration = intervalSeconds.multipliedReportingOverflow(by: shots - 1)
        return duration.overflow ? .max : duration.partialValue
    }
}

/// Progress of a running time-lapse.
public struct IntervalRun: Equatable, Sendable {
    public var taken: Int
    public var missed: Int
    public var unconfirmed = 0
    public let total: Int
    public let interval: TimeInterval
    /// When the next shot is due; nil after the last one.
    public var nextShot: Date?

    public init(taken: Int = 0, missed: Int = 0, total: Int, interval: TimeInterval, nextShot: Date?) {
        self.taken = taken
        self.missed = missed
        self.total = total
        self.interval = interval
        self.nextShot = nextShot
    }
}
