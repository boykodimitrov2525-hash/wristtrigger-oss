import Foundation

/// Turns button events into press and release writes, so that each gesture
/// fires the camera exactly once.
///
/// The watch reports a button in two ways that can overlap:
/// - touch down / touch up (finger on the button). A tap fires one frame;
///   holding keeps the button pressed, which gives a burst in continuous drive.
///   A very quick tap may report no touch at all, only the action.
/// - the button action, which also fires for the Double Tap hand gesture,
///   where no finger touches the screen.
///
/// Rules:
/// - An action during a touch, or within `actionWindow` after a touch ends,
///   belongs to that touch and is ignored.
/// - Any other action is a quick tap or Double Tap and sends a full press and release.
/// - A touch that starts within `touchGuard` after such an action is the system
///   animating the same gesture, and is ignored.
public struct ShutterGestureFilter: Sendable {
    public enum Output: Equatable, Sendable {
        case press
        case release
        case pressAndRelease
    }

    public var actionWindow: TimeInterval = 0.6
    public var touchGuard: TimeInterval = 0.4

    private var touching = false
    private var touchSuppressed = false
    private var actionUsedByTouch = false
    private var lastTouchEnd: Date?
    private var lastActionFire: Date?

    public init() {}

    public mutating func touchDown(at now: Date = Date()) -> Output? {
        guard !touching else { return nil }
        touching = true
        actionUsedByTouch = false
        if let fired = lastActionFire, now.timeIntervalSince(fired) < touchGuard {
            touchSuppressed = true
            return nil
        }
        touchSuppressed = false
        return .press
    }

    public mutating func touchUp(at now: Date = Date()) -> Output? {
        guard touching else { return nil }
        touching = false
        if touchSuppressed {
            touchSuppressed = false
            return nil
        }
        // The touch's own action already arrived: nothing more to swallow.
        lastTouchEnd = actionUsedByTouch ? nil : now
        actionUsedByTouch = false
        return .release
    }

    public mutating func buttonAction(at now: Date = Date()) -> Output? {
        if touching {
            actionUsedByTouch = true
            return nil
        }
        if let end = lastTouchEnd, now.timeIntervalSince(end) < actionWindow {
            lastTouchEnd = nil
            return nil
        }
        lastActionFire = now
        return .pressAndRelease
    }
}
