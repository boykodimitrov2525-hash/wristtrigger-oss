import SwiftUI
import TriggerKit
#if os(watchOS)
import WatchKit
#endif

/// Capture opens directly. Camera and program controls have their own destinations.
public struct TriggerView: View {
    @ObservedObject private var remote: CameraRemote
    @ObservedObject private var exposure: ExposureControl
    private let focus: FocusControl

    public init(remote: CameraRemote, exposure: ExposureControl, focus: FocusControl) {
        self.remote = remote
        self.exposure = exposure
        self.focus = focus
    }

    public var body: some View {
        NavigationStack {
            TriggerScreen(remote: remote, exposure: exposure, focus: focus)
                .modifier(SidewaysPage(on: remote.sideways))
                .modifier(Sideways(on: remote.sideways))
        }
        // Pairing can start several settings pages deep. Always show its Cancel button at the root.
        .id(remote.isPairing)
        .environmentObject(exposure)
        .environment(\.sideways, remote.sideways)
        .onChange(of: remote.pressCount) { _, _ in
            if remote.shotMode != .video { Haptics.play(.click) }  // video plays start/stop below
        }
        .onChange(of: remote.recordingSince) { old, new in
            if old == nil, new != nil, remote.statusMessage == "Start command sent" { Haptics.play(.start) }
            if old != nil, new == nil, remote.statusMessage == "Stop command sent" { Haptics.play(.stop) }
        }
        // CameraRemote handles self-timer haptics while the app is active.
    }
}

/// Rotate each screen inside the native navigation stack. Rotating the stack itself
/// can break watchOS transitions and keep the Back button from dismissing a page.
struct Sideways: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            GeometryReader { screen in
                content
                    .padding(.leading, 32) // Clear the system clock after rotation.
                    .frame(width: screen.size.height, height: screen.size.width)
                    .rotationEffect(.degrees(90))
                    .position(x: screen.size.width / 2, y: screen.size.height / 2)
            }
            .ignoresSafeArea()
        } else {
            content
        }
    }
}

private struct SidewaysKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The app is drawn turned (see `Sideways`).
    var sideways: Bool {
        get { self[SidewaysKey.self] }
        set { self[SidewaysKey.self] = newValue }
    }
}

/// Keep the root controls clear of the watch’s rounded corners.
struct SidewaysPage: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.padding(.vertical, 6).padding(.horizontal, 10).ignoresSafeArea()  // clear of the rounded corners
        } else {
            content
        }
    }
}

enum CameraPage: Int, CaseIterable {
    case viewfinder, capture, controls

    var title: String {
        switch self {
        case .viewfinder: "Viewfinder"
        case .capture: "Capture"
        case .controls: "Controls"
        }
    }
}

/// The screen for the current status, without navigation. The UI render tool draws this.
public struct TriggerScreen: View {
    @ObservedObject private var remote: CameraRemote

    private let exposure: ExposureControl?
    private let focus: FocusControl?
    @ViewState private var page: CameraPage = .capture
    @GestureState(resetTransaction: Transaction(animation: .easeOut(duration: 0.18))) private var dragX: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(remote: CameraRemote, exposure: ExposureControl? = nil, focus: FocusControl? = nil) {
        self.remote = remote
        self.exposure = exposure
        self.focus = focus
    }

    private var pageSelection: Binding<CameraPage> {
        Binding(get: { page }, set: { destination in
            guard destination != page, remote.canSelectMode,
                  !remote.photoQueued, !remote.photoHeld, !remote.focusActive else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { page = destination }
        })
    }

    private var canPage: Bool {
        remote.canSelectMode && !remote.photoQueued && !remote.photoHeld && !remote.focusActive
    }

    private func pager(focus: FocusControl, exposure: ExposureControl) -> some View {
        GeometryReader { space in
            let width = space.size.width
            HStack(spacing: 0) {
                FocusPage(focus: focus, remote: remote, exposure: exposure, page: pageSelection)
                    .frame(width: width, height: space.size.height)
                    .accessibilityHidden(page != .viewfinder)
                    .allowsHitTesting(page == .viewfinder)
                ShutterScreen(remote: remote, page: pageSelection)
                    .frame(width: width, height: space.size.height)
                    .accessibilityHidden(page != .capture)
                    .allowsHitTesting(page == .capture)
                CaptureControlsScreen(remote: remote, exposure: exposure, focus: focus, page: pageSelection)
                    .frame(width: width, height: space.size.height)
                    .accessibilityHidden(page != .controls)
                    .allowsHitTesting(page == .controls)
            }
            .offset(x: -CGFloat(page.rawValue) * width + (reduceMotion || !canPage ? 0 : dragX))
            .frame(width: width, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 10, coordinateSpace: .local)
                .updating($dragX) { drag, offset, _ in
                    guard canPage, abs(drag.translation.width) > abs(drag.translation.height) * 1.4 else { return }
                    let lower = page == .controls ? 0 : -width
                    let upper = page == .viewfinder ? 0 : width
                    offset = min(upper, max(lower, drag.translation.width))
                }
                .onEnded { drag in
                    let x = drag.translation.width
                    guard canPage, abs(x) > abs(drag.translation.height) * 1.4,
                          abs(x) >= 24,
                          max(abs(x), abs(drag.predictedEndTranslation.width)) >= width * 0.3,
                          let destination = CameraPage(rawValue: page.rawValue + (x < 0 ? 1 : -1))
                    else { return }
                    pageSelection.wrappedValue = destination
                })
        }
        .ignoresSafeArea(.container, edges: .all)
    }

    public var body: some View {
        if showsCapture {
            Group {
                if remote.shotMode == .photo, let focus, let exposure {
                    pager(focus: focus, exposure: exposure)
                } else {
                    ShutterScreen(remote: remote, page: nil)
                }
            }
            .onChange(of: remote.shotMode) { _, mode in
                if mode != .photo { page = .capture }
            }
        } else if remote.status == .notPaired || remote.status == .searching {
            PairScreen(remote: remote, exposure: exposure)
        } else {
            StatusScreen(remote: remote, exposure: exposure)
        }
    }

    private var showsCapture: Bool {
        if remote.isPairing || remote.status == .searching { return false }
        if remote.recordingUncertain || remote.programRunning { return true }
        if remote.usesWiFi { return true }
        if remote.status == .ready || (remote.status == .connecting && remote.isPaired) { return true }
        return exposure.map { !$0.address.isEmpty } ?? false
    }
}

// MARK: Shutter

struct ShutterScreen: View {
    @ObservedObject var remote: CameraRemote
    let page: Binding<CameraPage>?

    var body: some View {
        if remote.shotMode == .photo {
            photoSurface
        } else {
            ProgramCaptureSurface(remote: remote)
        }
    }

    private var photoSurface: some View {
        VStack(spacing: 4) {
            if remote.photoQueued {
                photoFeedback(
                    title: "Shot queued",
                    detail: "Waiting for camera to reconnect.",
                    action: "Cancel queued shot",
                    perform: remote.cancelQueuedPhoto
                )
            } else if remote.statusMessage == "Photo expired" {
                photoFeedback(
                    title: "Shot expired",
                    detail: "Camera didn’t return in time.",
                    action: "Try again",
                    enabled: remote.captureReady,
                    perform: {
                        guard remote.captureReady else { return }
                        remote.shutterAction()
                    }
                )
            } else {
                photoControls
                    .overlay(alignment: .topTrailing) {
                        if !remote.sideways && !remote.captureReady { CameraReconnectButton(remote: remote) }
                    }
            }
            if let page { CameraPageSwipe(remote: remote, page: page) }
        }
        .padding(.horizontal, 12)
        #if os(watchOS)
        .overlay(alignment: .topLeading) {
            if !remote.sideways {
                Text("Trigger")
                    .font(.footnote.weight(.bold))
                    .padding(.leading, 14)
                    .offset(y: -20)
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.isHeader)
            }
        }
        .padding(.top, remote.sideways ? 0 : 42)
        .padding(.bottom, remote.sideways ? 5 : 10)
        .ignoresSafeArea(.container, edges: .all)
        #else
        .padding(.bottom, 5)
        #endif
    }

    private var photoControls: some View {
        let layout = remote.sideways ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 3))
        let buttons = remote.sideways ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 5))
        return layout {
            GeometryReader { space in
                let feedback = photoStatus
                let feedbackHeight: CGFloat = feedback == nil ? 0 : 20
                let diameter = min(120, space.size.width, max(0, space.size.height - feedbackHeight))
                VStack(spacing: 3) {
                    ShutterButton(remote: remote, diameter: diameter, sharesSwipe: page != nil, primary: (page?.wrappedValue ?? .capture) == .capture)
                        .disabled(!remote.photoHeld && !remote.captureReady && remote.status != .connecting)
                        .onDisappear { remote.shutterUp() }
                    if let feedback {
                        Text(feedback)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .frame(height: 17)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            buttons {
                // Keep the page indicator visible on a 40 mm watch. Never replace
                // a held AF control before its release has been sent.
                if remote.sideways && !remote.captureReady && !remote.focusActive {
                    CameraReconnectButton(remote: remote)
                } else {
                    FocusButton(remote: remote, wide: true, compact: true, sharesSwipe: page != nil)
                        .disabled(!remote.focusActive && !remote.captureReady)
                }
                ModeButton(remote: remote)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var photoStatus: String? {
        if remote.photoHeld { return "Shutter held" }
        if remote.statusMessage == "Shutter command accepted" { return "Shutter command sent" }
        return remote.statusMessage
    }

    private func photoFeedback(title: String, detail: String, action: String, enabled: Bool = true,
                               perform: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Spacer(minLength: 0)
            Text(title).font(.headline.weight(.bold))
            Text(detail).font(.caption2).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button(action: perform) { CapturePill(action, prominent: true) }
                .buttonStyle(.plain)
                .disabled(!enabled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Visible page position and the adjustable control for VoiceOver.
struct CameraPageSwipe: View {
    @ObservedObject var remote: CameraRemote
    @Binding var page: CameraPage

    private var canNavigate: Bool {
        remote.canSelectMode && !remote.photoQueued && !remote.photoHeld && !remote.focusActive
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(CameraPage.allCases, id: \.self) { item in
                Circle().fill(.white.opacity(page == item ? 1 : 0.5)).frame(width: 6, height: 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(page.title)
        .accessibilityValue("Page \(page.rawValue + 1) of \(CameraPage.allCases.count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: move(by: 1)
            case .decrement: move(by: -1)
            @unknown default: break
            }
        }
        .disabled(!canNavigate)
    }

    private func move(by offset: Int) {
        guard canNavigate, let destination = CameraPage(rawValue: page.rawValue + offset) else { return }
        page = destination
    }
}

private struct CaptureControlsScreen: View {
    @ObservedObject var remote: CameraRemote
    @ObservedObject var exposure: ExposureControl
    let focus: FocusControl
    @Binding var page: CameraPage

    var body: some View {
        AtlasScreen(title: "Controls", showsBack: false) {
            VStack(spacing: 0) {
                controls
                CameraPageSwipe(remote: remote, page: $page)
            }
        }
    }

    private var controls: some View {
        WatchScroll {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 4) {
                exposureControl(.iso, mark: "ISO")
                exposureControl(.av, mark: "AV")
                exposureControl(.tv, mark: "TV")
                control("Exposure compensation", icon: "plusminus.circle") {
                    ExposureDialPage(exposure: exposure, name: .exposure)
                }
                control("Camera Status", icon: "battery.75percent") {
                    CameraStatusScreen(remote: remote, exposure: exposure)
                }
                control("Focus", icon: "scope") {
                    FocusPage(focus: focus, remote: remote, exposure: exposure)
                }
                control("Shooting modes", icon: "camera") {
                    ShotSetupScreen(remote: remote)
                }
                control("AF settings", icon: "viewfinder") {
                    FocusTypesScreen(exposure: exposure)
                }
                control("Color", icon: "paintpalette") {
                    ColorPage(exposure: exposure)
                }
                control("Drive & metering", icon: "square.stack") {
                    DriveMeteringScreen(exposure: exposure)
                }
                control("Trigger Settings", icon: "gearshape") {
                    SettingsScreen(remote: remote)
                }
            }
        }
        .clipped()
    }

    private func control<Destination: View>(
        _ title: String, icon: String, @ViewBuilder destination: () -> Destination
    ) -> some View {
        control(title, destination: destination) { Image(systemName: icon) }
    }

    private func exposureControl(_ name: CCAPISettingName, mark: String) -> some View {
        control(CCAPIDisplay.label(name)) {
            ExposureDialPage(exposure: exposure, name: name)
        } label: {
            Text(mark)
        }
    }

    private func control<Destination: View, Mark: View>(
        _ title: String, @ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Mark
    ) -> some View {
        NavigationLink(destination: destination) {
            label()
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 43)
                .background(.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
                .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

struct CameraReconnectButton: View {
    @ObservedObject var remote: CameraRemote

    var body: some View {
        Button {
            remote.wifi?.probe()
            remote.reconnect()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.cyan)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reconnect camera")
    }
}

private func cameraDisplayName(_ productName: String?) -> String {
    let name = productName ?? "Camera"
    if name.lowercased().contains("r6m3") || name.lowercased().contains("r6 mark iii") { return "R6 III" }
    return name.replacingOccurrences(of: "Canon EOS ", with: "")
}

struct CapturePill: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    var arrow = false
    var subdued = false
    var prominent = false
    var accent: Color?
    var compact = false

    init(_ title: String, arrow: Bool = false, subdued: Bool = false, prominent: Bool = false,
         accent: Color? = nil, compact: Bool = false) {
        self.title = title
        self.arrow = arrow
        self.subdued = subdued
        self.prominent = prominent
        self.accent = accent
        self.compact = compact
    }

    private var backgroundColor: Color {
        guard isEnabled else { return .white.opacity(0.18) }
        return accent ?? (prominent ? .white : .white.opacity(subdued ? 0.11 : 0.16))
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1).minimumScaleFactor(compact ? 0.65 : 0.82)
            if arrow { Image(systemName: "chevron.right").font(.caption2.weight(.bold)) }
        }
        .font((compact ? Font.caption2 : .footnote).weight(.semibold))
        .foregroundStyle(prominent && isEnabled ? .black : .white)
        .padding(.horizontal, 5)
        .frame(maxWidth: .infinity, minHeight: compact ? 28 : 44)
        .background(Capsule().fill(backgroundColor))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .opacity(isEnabled ? 1 : 0.65)
    }
}

/// Shows that video is recording, counted from the presses this app sent.
struct RecordingCheckScreen: View {
    @ObservedObject var remote: CameraRemote
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AtlasScreen(title: "Recording check") {
            WatchScroll {
                VStack(spacing: 5) {
                    Text(remote.recordingFailure ?? "Check the camera’s red REC indicator.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if remote.videoCommandPending {
                        ProgressView()
                        Text("Waiting for camera…").font(.caption2)
                    } else {
                        if remote.canSendRecoveryStop {
                            Button(action: remote.sendRecoveryStop) { CapturePill("Send Wi-Fi Stop", prominent: true) }
                                .buttonStyle(.plain)
                        }
                        Button {
                            remote.confirmRecording(onCamera: false)
                            dismiss()
                        } label: { CapturePill("Camera is stopped") }
                            .buttonStyle(.plain)
                        Button {
                            remote.confirmRecording(onCamera: true)
                            dismiss()
                        } label: { CapturePill("Camera is recording") }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .onChange(of: remote.statusMessage) { _, message in
            if message == "Stop command sent" { dismiss() }
        }
    }
}

struct ShutterButton: View {
    @ObservedObject var remote: CameraRemote
    var diameter: CGFloat? = nil
    var sharesSwipe = false
    var primary = true

    var body: some View {
        let mode = remote.shotMode
        let state = FaceState(remote)
        // Self-timer, and time-lapse start or stop on a completed tap only, so a page
        // swipe that begins on the button does nothing. Photo and video follow the finger.
        let tapOnly = remote.usesTapOnly
        let button = CameraPressButton(action: tapOnly ? remote.shutterTapped : remote.shutterAction,
            sharesSwipe: sharesSwipe, onPressChange: { pressed in
                guard !tapOnly else { return }
                pressed ? remote.shutterDown() : remote.shutterUp()
            }, face: { pressed in
                ShutterFace(state: state, pressed: pressed, diameter: diameter)
            })
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint(mode == .photo ? "Hold to keep the shutter pressed" : "")
        #if os(watchOS)
        if #available(watchOS 11.0, *), mode == .photo, primary {
            button.handGestureShortcut(.primaryAction)
        } else {
            button
        }
        #else
        button
        #endif
    }

    private var accessibilityLabel: String {
        switch remote.shotMode {
        case .photo: return "Shutter"
        case .timer:
            return remote.countdown?.phase == .watch
                ? "Cancel self-timer"
                : "Shutter with \(remote.timerSeconds) second delay"
        case .interval:
            if let run = remote.intervalRun { return "Stop time-lapse, \(run.taken) of \(run.total) taken" }
            return "Start time-lapse: \(remote.intervalShots) shots, every \(ShotTime.text(remote.intervalSeconds))"

        case .video: return remote.recordingSince == nil ? "Start recording" : "Stop recording"
        }
    }
}

/// What the shutter face draws, copied out of CameraRemote for the button style.
struct FaceState {
    let mode: ShotMode
    let recording: Bool
    let countdown: Countdown?
    let intervalRun: IntervalRun?
    let timerSeconds: Int
    let intervalSeconds: Int
    let intervalShots: Int

    @MainActor init(_ remote: CameraRemote) {
        mode = remote.shotMode
        recording = remote.recordingSince != nil
        countdown = remote.countdown
        intervalRun = remote.intervalRun
        timerSeconds = remote.timerSeconds
        intervalSeconds = remote.intervalSeconds
        intervalShots = remote.intervalShots
    }

    var running: Bool { countdown != nil || intervalRun != nil }
}

struct ShutterFace: View {
    let state: FaceState
    let pressed: Bool
    var diameter: CGFloat? = nil

    var body: some View {
        ZStack {
            // Dimmed while a countdown or time-lapse runs, so the yellow ring is the bright part.
            Circle().strokeBorder(Color.white.opacity(state.running ? 0.25 : 0.94), lineWidth: 2.5)
            if let countdown = state.countdown {
                CountdownRing(countdown: countdown)
            } else if let run = state.intervalRun {
                IntervalRing(run: run)
            }
            inner
        }
        .frame(width: diameter, height: diameter)
        .frame(maxWidth: diameter ?? 112, maxHeight: diameter ?? 112)
        .aspectRatio(1, contentMode: .fit)
        .scaleEffect(pressed ? 0.95 : 1)
        .animation(.easeOut(duration: 0.1), value: pressed)
        .contentShape(Circle())
    }

    @ViewBuilder private var inner: some View {
        switch state.mode {
        case .photo:
            Circle().fill(Color.white).padding(pressed ? 13 : 9)
        case .timer:
            disc { TimerNumber(countdown: state.countdown, timerSeconds: state.timerSeconds) }
        case .interval:
            disc {
                if let run = state.intervalRun {
                    DiscLabel(number: "\(run.taken)", caption: "of \(run.total)")
                } else {
                    DiscLabel(number: "\(state.intervalShots)", caption: "every \(ShotTime.text(state.intervalSeconds))")
                }
            }

        case .video:
            if state.recording {
                // Scaled, not padded: the shutter is smaller on the watch than in the Mac render.
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.red)
                    .aspectRatio(1, contentMode: .fit)
                    .scaleEffect(pressed ? 0.38 : 0.42)
            } else {
                Circle().fill(Color.red).padding(pressed ? 13 : 9)
            }
        }
    }

    private func disc<Label: View>(@ViewBuilder _ label: () -> Label) -> some View {
        ZStack {
            Circle().fill(Color.white)
            label()
        }
        .padding(pressed ? 13 : 9)
    }
}

/// Fills around the shutter as the time-lapse goes: shots done (taken or missed) of all.
struct IntervalRing: View {
    let run: IntervalRun

    var body: some View {
        let done = Double(run.taken + run.missed) / Double(max(run.total, 1))
        Circle()
            .trim(from: 0, to: min(1, max(0.02, done)))
            .stroke(Color.yellow, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .rotationEffect(.degrees(-90))
    }
}

/// A big number with a small caption under it, sized to the disc so it fits 40 mm too.
struct DiscLabel: View {
    let number: String
    let caption: String

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            VStack(spacing: 0) {
                Text(number)
                    .font(.system(size: d * (number.count > 3 ? 0.3 : 0.4), weight: .bold, design: .rounded)
                        .monospacedDigit())
                    .foregroundColor(.black)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(caption)
                    .font(.system(size: max(9, d * 0.115), weight: .semibold, design: .rounded))
                    .foregroundColor(.black.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(width: d, height: d)
        }
    }
}


/// Sweeps around the shutter while the watch counts. Once the camera has the press,
/// the ring turns full and blinks each second, like the camera's own timer lamp.
struct CountdownRing: View {
    let countdown: Countdown

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: false)) { context in
            let remaining = countdown.end.timeIntervalSince(context.date)
            if remaining > 0 {
                let stroke = StrokeStyle(lineWidth: 5, lineCap: .round)
                if countdown.phase == .camera {
                    let lit = remaining.truncatingRemainder(dividingBy: 1) > 0.35
                    Circle().stroke(Color.yellow.opacity(lit ? 1 : 0.3), style: stroke)
                } else {
                    Circle()
                        .trim(from: 0, to: min(1, remaining / max(countdown.total, 0.1)))
                        .stroke(Color.yellow, style: stroke)
                        .rotationEffect(.degrees(-90))
                }
            }
        }
    }
}

/// The number inside the Timer shutter: the delay when idle, then the seconds left.
/// Number and caption scale with the disc, so they fit the 40 mm watch too, and keep
/// their place when the count starts. While the watch counts, the caption says a tap stops it.
struct TimerNumber: View {
    let countdown: Countdown?
    let timerSeconds: Int

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { context in
            let number = countdown.map { max(0, Int($0.end.timeIntervalSince(context.date).rounded(.up))) }
                ?? timerSeconds
            let caption: String = switch countdown?.phase {
            case nil: "sec"
            case .watch: "tap to stop"
            case .camera: " "
            }
            DiscLabel(number: "\(number)", caption: caption)
        }
    }
}

struct FocusButton: View {
    @ObservedObject var remote: CameraRemote
    var wide = false
    var title = "AF"
    var prominent = false
    var compact = false
    var sharesSwipe = false
    @ViewState private var pressedHere = false

    var body: some View {
        let active = remote.focusActive  // stays lit for the minimum hold after the finger lifts
        CameraPressButton(action: remote.focusAction, sharesSwipe: sharesSwipe, onPressChange: { pressed in
                pressedHere = pressed
                pressed ? remote.focusDown() : remote.focusUp()
            }, face: { pressed in
                CapturePill(title, prominent: pressed || active || prominent, compact: compact)
                    .frame(width: wide ? nil : 44)
            })
            .onDisappear {
                // Both pages can have an AF button. Only release the hold we started.
                guard pressedHere else { return }
                pressedHere = false
                remote.focusUp()
            }
            .accessibilityLabel("Autofocus")
            .accessibilityHint("Half press. Hold to keep it pressed; it keeps tracking in Servo AF.")
    }
}

struct ModeButton: View {
    @ObservedObject var remote: CameraRemote

    var body: some View {
        NavigationLink {
            ShotSetupScreen(remote: remote)
        } label: {
            CapturePill(remote.shotMode.title, arrow: !remote.sideways, compact: true)
        }
        .buttonStyle(.plain)
        .disabled(!remote.canSelectMode)
        .accessibilityLabel("Shot Setup, \(remote.shotMode.title) selected")
    }
}

public struct ShotSetupScreen: View {
    @ObservedObject private var remote: CameraRemote
    @Environment(\.dismiss) private var dismiss

    public init(remote: CameraRemote) {
        self.remote = remote
    }

    public var body: some View {
        AtlasScreen(title: "Shot Setup") {
            WatchScroll {
                if remote.canSelectMode {
                    AtlasRows {
                        ForEach([ShotMode.photo, .video, .timer, .interval], id: \.self) { mode in
                            if mode != .photo { Divider() }
                            Button {
                                remote.selectMode(mode)
                                dismiss()
                            } label: {
                                AtlasRowLabel(title: mode.title, selected: remote.shotMode == mode)
                            }
                            .accessibilityAddTraits(remote.shotMode == mode ? .isSelected : [])
                        }
                    }
                    NavigationLink {
                        ProgramDefaultsScreen(remote: remote)
                    } label: { AtlasRowLabel(title: "Program settings") }
                    .buttonStyle(.plain)
                } else {
                    Text("Finish the current run").font(.headline)
                    Text("Mode changes are available once the active run ends.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Back to run", action: { dismiss() })
                        .buttonStyle(ActionButtonStyle(prominent: true))
                }
            }
        }
    }
}

extension ShotMode {
    var symbol: String {
        switch self {
        case .photo: return "camera.fill"
        case .timer: return "timer"
        case .interval: return "timelapse"
        case .video: return "video.fill"
        }
    }
}

private struct CameraPressButton<Face: View>: View {
    let action: () -> Void
    let sharesSwipe: Bool
    let onPressChange: (Bool) -> Void
    let face: (Bool) -> Face

    var body: some View {
        let button = Button(action: action) { EmptyView() }
        if sharesSwipe {
            button.buttonStyle(SwipePressStyle(onPressChange: onPressChange, face: face))
        } else {
            button.buttonStyle(PressStyle(onPressChange: onPressChange, face: face))
        }
    }
}

private struct SwipePressStyle<Face: View>: PrimitiveButtonStyle {
    let onPressChange: (Bool) -> Void
    let face: (Bool) -> Face

    func makeBody(configuration: Configuration) -> some View {
        SwipePressFace(action: configuration.trigger, onPressChange: onPressChange, face: face)
    }
}

private struct SwipePressFace<Face: View>: View {
    let action: () -> Void
    let onPressChange: (Bool) -> Void
    let face: (Bool) -> Face
    @GestureState private var held = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        // A drag that starts before the hold threshold never starts a camera press.
        let press = LongPressGesture(minimumDuration: 0.25, maximumDistance: 10)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .exclusively(before: TapGesture())
        face(held)
            .gesture(press.updating($held) { value, held, _ in
                if case .first(.second(true, _)) = value { held = true }
            }.onEnded { value in
                if case .second = value { action() }
            }, including: isEnabled ? .all : .none)
            .onChange(of: held) { _, held in
                onPressChange(held)
                // Account for the hold's button action while the camera press is active.
                if held { action() }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if isEnabled { action() } }
    }
}

/// Reports touch down and up, so a hold keeps the camera's button pressed.
/// The button action still fires for quick taps and Double Tap; CameraRemote
/// filters the overlap so each gesture sends one press.
struct PressStyle<Face: View>: ButtonStyle {
    let onPressChange: (Bool) -> Void
    let face: (Bool) -> Face

    func makeBody(configuration: Configuration) -> some View {
        face(configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in onPressChange(pressed) }
    }
}

// MARK: Pairing

/// Use the same confirmation for first pairing, retries and camera replacement.
private struct PairCameraButton<Label: View>: View {
    let remote: CameraRemote
    @ViewBuilder let label: () -> Label
    @ViewState private var confirmRemoval = false
    @ViewState private var bluetoothUnavailable = false

    var body: some View {
        Button { search() } label: { label() }
            .alert("Clear camera Wi-Fi?", isPresented: $confirmRemoval) {
                Button("Clear and search", role: .destructive) { search(clearingWiFi: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Starting a search removes the camera address and login, even if you cancel the search later.")
            }
            .alert("Bluetooth unavailable", isPresented: $bluetoothUnavailable) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Check Bluetooth and app permissions, then try again. Your camera Wi-Fi settings are unchanged.")
            }
    }

    private func search(clearingWiFi: Bool = false) {
        switch remote.pairNewCamera(clearingWiFi: clearingWiFi) {
        case .started: break
        case .confirmWiFiRemoval: confirmRemoval = true
        case .bluetoothUnavailable: bluetoothUnavailable = true
        }
    }
}

struct PairScreen: View {
    @ObservedObject var remote: CameraRemote
    var exposure: ExposureControl? = nil

    private var searching: Bool { remote.isPairing || remote.status == .searching }

    var body: some View {
        AtlasScreen(title: "Connect", showsBack: false) {
            WatchScroll {
                VStack(alignment: .leading, spacing: 6) {
                    Text(searching ? "Searching…" : "Pair your camera")
                        .font(.headline.weight(.bold))
                    Text(searching
                         ? "Keep the camera nearby and in pairing mode."
                         : "On the camera, open Connect to Wireless Remote and choose Add a device.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if searching {
                        ProgressView()
                        Button("Cancel", action: remote.cancelPairing)
                            .buttonStyle(ActionButtonStyle(prominent: false))
                    } else {
                        PairCameraButton(remote: remote) { Text("Search") }
                            .buttonStyle(ActionButtonStyle(prominent: true))
                        if let exposure {
                            NavigationLink("Camera Wi-Fi") { CameraWiFiScreen(exposure: exposure) }
                                .buttonStyle(ActionButtonStyle(prominent: false))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: Status

struct StatusScreen: View {
    @ObservedObject var remote: CameraRemote
    var exposure: ExposureControl? = nil

    var body: some View {
        AtlasScreen(title: "Connection", showsBack: false) {
            WatchScroll {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline.weight(.bold))
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if remote.status == .starting || remote.status == .connecting { ProgressView() }
                    if remote.isPairing {
                        Button("Cancel", action: remote.cancelPairing)
                            .buttonStyle(ActionButtonStyle(prominent: false))
                    } else {
                        actions
                        if let exposure {
                            NavigationLink("Camera Wi-Fi") { CameraWiFiScreen(exposure: exposure) }
                                .buttonStyle(ActionButtonStyle(prominent: false))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var title: String {
        switch remote.status {
        case .starting: return "Starting Bluetooth"
        case .bluetoothOff: return "Bluetooth is off"
        case .bluetoothUnauthorized: return "Bluetooth not allowed"
        case .bluetoothUnsupported: return "No Bluetooth LE"
        case .connecting: return remote.isPairing ? "Pairing…" : "Waiting for camera"
        case .failed(let title, _): return title
        case .ready, .notPaired, .searching: return ""
        }
    }

    private var message: String? {
        switch remote.status {
        case .bluetoothOff: return "Turn on Bluetooth in Control Center."
        case .bluetoothUnauthorized: return "Allow Bluetooth for this app in Settings › Privacy & Security."
        case .bluetoothUnsupported: return "This device can't connect to the camera."
        case .connecting:
            return remote.isPairing ? "Press SET when the camera asks."
                : "Turn on \(remote.cameraName ?? "the camera") and keep it close."
        case .failed(_, let detail): return detail
        default: return nil
        }
    }

    @ViewBuilder private var actions: some View {
        switch remote.status {
        case .failed:
            if remote.isPaired {
                Button("Try again", action: remote.reconnect)
                    .buttonStyle(ActionButtonStyle(prominent: true))
                PairCameraButton(remote: remote) { Text("Pair new camera") }
                    .buttonStyle(ActionButtonStyle(prominent: false))
                NavigationLink("Settings") { SettingsScreen(remote: remote) }
                    .buttonStyle(ActionButtonStyle(prominent: false))
            } else {
                PairCameraButton(remote: remote) { Text("Try again") }
                    .buttonStyle(ActionButtonStyle(prominent: true))
            }
        case .connecting:
            Button("Try again", action: remote.reconnect)
                .buttonStyle(ActionButtonStyle(prominent: false))
        default:
            EmptyView()
        }
    }
}

public struct CameraControlsScreen: View {
    @ObservedObject var remote: CameraRemote
    @ObservedObject var exposure: ExposureControl
    let focus: FocusControl

    public init(remote: CameraRemote, exposure: ExposureControl, focus: FocusControl) {
        self.remote = remote
        self.exposure = exposure
        self.focus = focus
    }

    public var body: some View {
        AtlasScreen(title: "Camera") {
            WatchScroll {
                VStack(spacing: 3) {
                    AtlasRows {
                        row("Exposure") { ExposureMenu(exposure: exposure) }
                        Divider()
                        row("Focus") { FocusTypesScreen(exposure: exposure) }
                        Divider()
                        row("Color") { ColorPage(exposure: exposure) }
                        Divider()
                        row("Drive & metering") { DriveMeteringScreen(exposure: exposure) }
                    }
                    NavigationLink {
                        SettingsScreen(remote: remote)
                    } label: {
                        AtlasRowLabel(title: "Trigger Settings")
                            .background(.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .onAppear { exposure.refreshIfStale() }
    }

    private func row<Destination: View>(_ title: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink(destination: destination) { AtlasRowLabel(title: title) }
    }
}

private struct ExposureMenu: View {
    @ObservedObject var exposure: ExposureControl

    var body: some View {
        AtlasScreen(title: "Exposure") {
            WatchScroll {
                if exposure.settings.isEmpty {
                    ExposureStatusPage(exposure: exposure)
                } else {
                    AtlasRows {
                        ForEach([CCAPISettingName.iso, .tv, .av, .exposure], id: \.self) { name in
                            if let setting = exposure.settings[name] {
                                if name != .iso { Divider() }
                                if setting.isWritable {
                                    NavigationLink {
                                        ExposureDialPage(exposure: exposure, name: name)
                                    } label: {
                                        AtlasRowLabel(title: CCAPIDisplay.label(name), value: CCAPIDisplay.text(name, setting.value))
                                    }
                                } else {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(CCAPIDisplay.label(name)).font(.footnote.weight(.medium))
                                            Text("Set by camera mode").font(.caption2).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Text(CCAPIDisplay.text(name, setting.value)).font(.footnote.monospacedDigit())
                                        Image(systemName: "lock").font(.caption2)
                                    }
                                    .padding(.horizontal, 11)
                                    .frame(minHeight: 34)
                                }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { exposure.refreshIfStale() }
    }
}

// MARK: Settings

struct SettingsScreen: View {
    @ObservedObject var remote: CameraRemote
    var body: some View {
        AtlasScreen(title: "Settings") {
            WatchScroll {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Shooting").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    AtlasRows {
                        NavigationLink {
                            PressDurationsScreen(remote: remote, selected: .shutter)
                        } label: {
                            AtlasRowLabel(title: "Shutter hold", value: String(format: "%.1f s", remote.tapHoldSeconds))
                        }
                        Divider()
                        NavigationLink {
                            PressDurationsScreen(remote: remote, selected: .focus)
                        } label: {
                            AtlasRowLabel(title: "AF hold", value: String(format: "%.1f s", remote.focusHoldSeconds))
                        }
                        Divider()
                        NavigationLink {
                            TimerLengthScreen(seconds: $remote.timerSeconds)
                        } label: {
                            AtlasRowLabel(title: "Timer", value: "\(remote.timerSeconds) s")
                        }
                        Divider()
                        NavigationLink {
                            SettingsDirectory(remote: remote)
                        } label: {
                            AtlasRowLabel(title: "More settings")
                        }
                    }
                }
            }
        }
    }

}

private struct PressDurationsScreen: View {
    enum Duration { case shutter, focus }

    @ObservedObject var remote: CameraRemote
    @ViewState var selected: Duration
    @Environment(\.dismiss) private var dismiss
    #if os(watchOS)
    @FocusState private var crownFocused: Bool
    #endif

    private var range: ClosedRange<Double> {
        selected == .shutter ? CameraRemote.tapHoldRange : CameraRemote.focusHoldRange
    }

    private var duration: Binding<Double> {
        selected == .shutter ? $remote.tapHoldSeconds : $remote.focusHoldSeconds
    }

    var body: some View {
        AtlasScreen(title: "Hold times") {
            VStack(alignment: .leading, spacing: 6) {
                AtlasRows {
                    row("Shutter hold", seconds: remote.tapHoldSeconds, key: .shutter)
                    Divider()
                    row("AF hold", seconds: remote.focusHoldSeconds, key: .focus)
                }
                Spacer(minLength: 0)
                Button("Done") { dismiss() }
                    .buttonStyle(ActionButtonStyle(prominent: true))
            }
            .accessibilityAdjustableAction { direction in
                let delta: Double
                switch direction {
                case .increment: delta = 0.1
                case .decrement: delta = -0.1
                @unknown default: return
                }
                duration.wrappedValue = min(max(duration.wrappedValue + delta, range.lowerBound), range.upperBound)
            }
            #if os(watchOS)
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation(duration, from: range.lowerBound, through: range.upperBound, by: 0.1,
                                  sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            .onAppear { crownFocused = true }
            #endif
        }
    }

    private func row(_ title: String, seconds: Double, key: Duration) -> some View {
        Button {
            selected = key
            #if os(watchOS)
            crownFocused = true
            #endif
        } label: {
            AtlasRowLabel(title: title, value: String(format: "%.1f s", seconds),
                          selected: selected == key, showsChevron: false)
        }
        .accessibilityAddTraits(selected == key ? .isSelected : [])
    }
}

struct SettingsDirectory: View {
    @ObservedObject var remote: CameraRemote
    @EnvironmentObject private var exposure: ExposureControl

    var body: some View {
        AtlasScreen(title: "More settings") {
            WatchScroll {
                AtlasRows {
                    NavigationLink {
                        AtlasScreen(title: "Layout & preview") {
                            WatchScroll {
                                AtlasRows {
                                    NavigationLink {
                                        LayoutPreferenceScreen(sideways: $remote.sideways)
                                    } label: { AtlasRowLabel(title: "Layout", value: remote.sideways ? "Sideways" : "Upright") }
                                    Divider()
                                    NavigationLink {
                                        PreviewPreferenceScreen(enabled: $remote.focusPageOn)
                                    } label: { AtlasRowLabel(title: "Focus preview", value: remote.focusPageOn ? "On" : "Off") }
                                }
                            }
                        }
                    } label: { AtlasRowLabel(title: "Layout & preview") }
                    Divider()
                    NavigationLink {
                        ProgramDefaultsScreen(remote: remote)
                    } label: { AtlasRowLabel(title: "Shooting defaults") }
                    Divider()
                    NavigationLink {
                        CameraWiFiScreen(exposure: exposure)
                    } label: { AtlasRowLabel(title: "Camera Wi-Fi") }
                    Divider()
                    NavigationLink {
                        ConnectionSettings(remote: remote)
                    } label: { AtlasRowLabel(title: "Connection") }
                }
            }
        }
    }
}

private struct LayoutPreferenceScreen: View {
    @Binding var sideways: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AtlasScreen(title: "Layout") {
            VStack(alignment: .leading, spacing: 7) {
                AtlasRows {
                    Toggle(isOn: $sideways) { Text("Sideways").font(.footnote.weight(.medium)) }
                        .padding(.horizontal, 11)
                        .frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                Button("Done") { dismiss() }
                    .buttonStyle(ActionButtonStyle(prominent: true))
            }
        }
    }
}

private struct PreviewPreferenceScreen: View {
    @Binding var enabled: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AtlasScreen(title: "Focus preview") {
            VStack(alignment: .leading, spacing: 7) {
                AtlasRows {
                    Toggle(isOn: $enabled) { Text("Live view").font(.footnote.weight(.medium)) }
                        .padding(.horizontal, 11)
                        .frame(minHeight: 44)
                }
                Text("Camera Wi-Fi required.")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Done") { dismiss() }
                    .buttonStyle(ActionButtonStyle(prominent: true))
            }
        }
    }
}

struct ProgramDefaultsScreen: View {
    @ObservedObject var remote: CameraRemote

    var body: some View {
        AtlasScreen(title: "Programs") {
            WatchScroll {
                AtlasRows {
                    NavigationLink {
                        TimerLengthScreen(seconds: $remote.timerSeconds)
                    } label: { AtlasRowLabel(title: "Timer", value: "\(remote.timerSeconds) s") }
                    Divider()
                    NavigationLink {
                        AtlasScreen(title: "Time-lapse setup") {
                            WatchScroll {
                                ChoiceSlider(title: "Every", value: $remote.intervalSeconds,
                                             choices: ShotChoices.intervalSeconds, text: ShotTime.text)
                                ChoiceSlider(title: "Shots", value: $remote.intervalShots,
                                             choices: ShotChoices.intervalShots, text: { "\($0)" })
                            }
                        }
                    } label: { AtlasRowLabel(title: "Time-lapse", value: "\(remote.intervalShots) shots") }
                }
                .disabled(!remote.canSelectMode)
            }
        }
    }
}

private struct ConnectionSettings: View {
    @ObservedObject var remote: CameraRemote
    @EnvironmentObject private var exposure: ExposureControl

    var body: some View {
        AtlasScreen(title: "Connection") {
            WatchScroll {
                VStack(alignment: .leading, spacing: 6) {
                    AtlasRows {
                        AtlasRowLabel(title: "Camera", value: cameraDisplayName(remote.cameraName ?? exposure.productName), showsChevron: false)
                        Divider()
                        AtlasRowLabel(title: "Remote", value: remote.remoteName, showsChevron: false)
                    }
                    AtlasRows {
                        PairCameraButton(remote: remote) { AtlasRowLabel(title: "Pair another camera") }
                        Divider()
                        NavigationLink {
                            ForgetScreen(remote: remote)
                        } label: { AtlasRowLabel(title: "Forget camera") }
                    }
                }
            }
        }
        .onAppear { exposure.refreshIfStale() }
    }
}

/// Confirms Forget, so a slip doesn't wipe the pairing.
struct ForgetScreen: View {
    @ObservedObject var remote: CameraRemote

    var body: some View {
        AtlasScreen(title: "Forget camera") {
            WatchScroll {
                VStack(spacing: 8) {
                    Text("Forget \(remote.cameraName ?? "camera")?")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    Text("Remove Bluetooth and Wi-Fi settings from this watch. Clear the remote on the camera separately.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Forget", action: remote.forget)
                        .buttonStyle(ActionButtonStyle(prominent: false, destructive: true))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// Changes the timer preset without arming a shot.
private struct TimerLengthScreen: View {
    @Binding var seconds: Int
    @ViewState private var draft: Int
    @Environment(\.dismiss) private var dismiss
    #if os(watchOS)
    @FocusState private var crownFocused: Bool
    #endif

    init(seconds: Binding<Int>) {
        _seconds = seconds
        _draft = State(initialValue: seconds.wrappedValue)
    }

    var body: some View {
        AtlasScreen(title: "Timer length") {
            VStack(spacing: 4) {
                Spacer(minLength: 0)
                Text(draft.formatted())
                    .font(.system(size: 60, weight: .semibold).monospacedDigit())
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                Text("seconds").font(.caption2)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    StepPill(symbol: "minus", enabled: draft > SelfTimerPlan.range.lowerBound) {
                        draft -= 1
                    }
                    .frame(minWidth: 44)
                    .accessibilityLabel("Shorter timer")
                    Button {
                        seconds = draft
                        dismiss()
                    } label: {
                        Text("Save Timer")
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                    }
                    .buttonStyle(SettingConfirmationStyle(horizontalPadding: 5))
                    StepPill(symbol: "plus", enabled: draft < SelfTimerPlan.range.upperBound) {
                        draft += 1
                    }
                    .frame(minWidth: 44)
                    .accessibilityLabel("Longer timer")
                }
            }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: draft = min(draft + 1, SelfTimerPlan.range.upperBound)
                case .decrement: draft = max(draft - 1, SelfTimerPlan.range.lowerBound)
                @unknown default: break
                }
            }
            #if os(watchOS)
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation(
                Binding(get: { Double(draft) }, set: { draft = Int($0.rounded()) }),
                from: Double(SelfTimerPlan.range.lowerBound),
                through: Double(SelfTimerPlan.range.upperBound), by: 1, sensitivity: .low,
                isContinuous: false, isHapticFeedbackEnabled: true
            )
            .onAppear { crownFocused = true }
            #endif
        }
    }
}

/// A titled slider that steps through a fixed list of values (index-based), for long ranges
/// such as 1 s to 10 min. The Digital Crown moves it once selected.
struct ChoiceSlider: View {
    let title: String
    @Binding var value: Int
    let choices: [Int]
    let text: (Int) -> String

    var body: some View {
        let index = Binding<Double>(
            get: { Double(ShotChoices.nearestIndex(value, in: choices)) },
            set: { value = choices[min(max(Int($0.rounded()), 0), choices.count - 1)] })
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).font(.footnote)
                Spacer(minLength: 4)
                Text(text(value))
                    .font(.footnote.monospacedDigit().weight(.semibold))
            }
            Slider(value: index, in: 0...Double(choices.count - 1), step: 1)
                .accessibilityLabel(title)
                .accessibilityValue(text(value))
        }
    }
}

// MARK: Helpers

/// A compact confirmation capsule with a full-height touch target.
struct SettingConfirmationStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var horizontalPadding: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, horizontalPadding)
            .frame(minWidth: 68, minHeight: 32)
            .background(.white, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}

/// Full-width capsule button. Drawn by hand so it looks the same on the watch
/// and in the Mac render, which cannot draw the native watch button.
struct ActionButtonStyle: ButtonStyle {
    let prominent: Bool
    var destructive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundColor(destructive ? .red : (prominent ? .black : .white))
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(Capsule().fill(prominent ? Color.white : Color.white.opacity(0.18)))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

/// Scrolls on the watch, where text can outgrow small screens. Plain on the Mac,
/// because ImageRenderer does not draw scroll views.
struct WatchScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(watchOS)
        ScrollView { content }
        #else
        content
        #endif
    }
}

enum Haptics {
    enum Kind { case click, start, stop }

    static func play(_ kind: Kind) {
        #if os(watchOS)
        let type: WKHapticType
        switch kind {
        case .click: type = .click
        case .start: type = .start
        case .stop: type = .stop
        }
        WKInterfaceDevice.current().play(type)
        #endif
    }
}
