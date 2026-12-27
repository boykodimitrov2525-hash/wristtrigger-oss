#if os(watchOS)
import WatchKit
#endif

/// Feedback for foreground shooting programs. No-op off the watch.
enum Haptic {
    case tick
    case finalTick
    case cancelled
    case failed

    @MainActor
    func play() {
        #if os(watchOS)
        let type: WKHapticType
        switch self {
        case .tick: type = .click
        case .finalTick: type = .directionUp
        case .cancelled: type = .stop
        case .failed: type = .failure
        }
        WKInterfaceDevice.current().play(type)
        #endif
    }
}
