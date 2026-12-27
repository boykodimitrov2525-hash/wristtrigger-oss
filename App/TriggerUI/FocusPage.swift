import SwiftUI
import TriggerKit

/// Live image with the camera's reported AF frames and a separate pending reticle.
public struct FocusPage: View {
    @ObservedObject private var focus: FocusControl
    @ObservedObject private var remote: CameraRemote
    @ObservedObject private var exposure: ExposureControl
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    private let showCaptureBack: Bool
    private var page: Binding<CameraPage>?

    public init(focus: FocusControl, remote: CameraRemote, exposure: ExposureControl,
                showCaptureBack: Bool = false) {
        self.focus = focus
        self.remote = remote
        self.exposure = exposure
        self.showCaptureBack = showCaptureBack
    }

    init(focus: FocusControl, remote: CameraRemote, exposure: ExposureControl, page: Binding<CameraPage>) {
        self.init(focus: focus, remote: remote, exposure: exposure, showCaptureBack: true)
        self.page = page
    }

    public var body: some View {
        AtlasScreen(title: showCaptureBack ? "Viewfinder" : "Focus", showsBack: page == nil) {
            VStack(spacing: 2) {
                if let unavailableTitle {
                    ViewThatFits(in: .vertical) {
                        unavailable(unavailableTitle)
                        unavailable(unavailableTitle, compact: true)
                    }
                } else if remote.sideways {
                    HStack(spacing: 8) {
                        FocusPad(focus: focus, canMove: !focus.pointIsReadOnly, sharesSwipe: page != nil)
                        VStack(spacing: 3) {
                            feedback
                            buttons
                        }
                        .frame(width: 135)
                    }
                } else {
                    FocusPad(focus: focus, canMove: !focus.pointIsReadOnly, sharesSwipe: page != nil)
                        .overlay(alignment: .bottomTrailing) { feedback }
                        .padding(.horizontal, -6)
                    buttons
                }
                if let page { CameraPageSwipe(remote: remote, page: page) }
            }
        }
        .onAppear { if selected { focus.setVisible(scenePhase == .active && remote.focusPageOn) } }
        .onDisappear { if selected { focus.setVisible(false) } }
        .onChange(of: selected) { _, active in
            focus.setVisible(active && scenePhase == .active && remote.focusPageOn)
        }
        .onChange(of: scenePhase) { _, phase in
            if selected { focus.setVisible(phase == .active && remote.focusPageOn) }
        }
        .onChange(of: exposure.connectionID) { _, _ in
            if selected { focus.setVisible(scenePhase == .active && remote.focusPageOn) }
        }
    }

    private var selected: Bool { page == nil || page?.wrappedValue == .viewfinder }

    private var buttons: some View {
        HStack(spacing: 5) {
            Button(action: focus.center) { CapturePill("Center") }
                .buttonStyle(.plain)
                .accessibilityLabel("Center AF point")
                .disabled(focus.state != .live || focus.pointIsReadOnly)
            FocusButton(remote: remote, wide: true, title: "Hold AF",
                        prominent: focus.state == .live && focus.target == nil, sharesSwipe: page != nil)
                .disabled(!canHoldAF)
        }
    }

    private var unavailableTitle: String? {
        if !remote.focusPageOn { return "Live view is off" }
        if exposure.status == .notSetUp { return "Camera Wi-Fi required" }
        if case .failed = exposure.status, !exposure.reachable { return "Check camera Wi-Fi" }
        if case let .failed(reason) = focus.state {
            return reason == "Camera not reachable over Wi-Fi." ? "Camera Wi-Fi unavailable" : "Preview interrupted"
        }
        return nil
    }

    private var unavailableDetail: String {
        if !remote.focusPageOn { return "Enable Focus preview in Layout & preview." }
        if exposure.status == .notSetUp { return "Enter the camera’s CCAPI address." }
        if case .failed(let reason) = exposure.status, !exposure.reachable { return reason }
        if case let .failed(reason) = focus.state { return reason }
        return "Live view and AF point placement need Wi-Fi."
    }

    private func unavailable(_ title: String, compact: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer(minLength: 0)
            Text(title)
                .font(.headline.weight(.bold))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHint(compact ? unavailableDetail : "")
            // A short rotated screen must still fit the action and the page indicator.
            if !compact {
                Text(unavailableDetail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if remote.bluetoothReady {
                    Text("Bluetooth shooting is ready.")
                        .font(.caption2)
                        .foregroundStyle(.cyan)
                }
            }
            Spacer(minLength: 0)
            if !remote.focusPageOn {
                Button {
                    remote.focusPageOn = true
                    focus.setVisible(true)
                } label: { CapturePill("Enable preview", prominent: true) }
                .buttonStyle(.plain)
            } else if !exposure.reachable {
                NavigationLink {
                    CameraWiFiScreen(exposure: exposure)
                } label: {
                    CapturePill("Camera Wi-Fi", prominent: true)
                }
                .buttonStyle(.plain)
            } else {
                Button(action: focus.retry) {
                    CapturePill(title == "Preview interrupted" ? "Retry preview" : "Retry Wi-Fi", prominent: true)
                }
                    .buttonStyle(.plain)
            }
            if showCaptureBack && page == nil {
                Button("Back to Capture", action: { dismiss() })
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(.white.opacity(0.16), in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    @ViewBuilder private var feedback: some View {
        if let message = focus.pointMessage {
            previewNotice(message, tint: .orange)
        } else if focus.target != nil {
            previewNotice("Moving AF point…", tint: .cyan)
        } else if focus.pointIsReadOnly {
            previewNotice("Preview only", tint: .white)
        } else if focus.pointPlaced {
            previewNotice("AF point placed", tint: .yellow)
        }
    }

    private func previewNotice(_ message: String, tint: Color) -> some View {
        Text(message)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.black.opacity(0.86), in: Capsule())
            .padding(3)
            .allowsHitTesting(false)
    }

    private var canHoldAF: Bool {
        // Mode changes lock as soon as AF starts. Keep the gesture alive until lift.
        remote.focusActive || (focus.state == .live && focus.target == nil && remote.canSelectMode && remote.captureReady)
    }
}

struct FocusPad: View {
    @ObservedObject var focus: FocusControl

    var canMove: Bool = true
    var sharesSwipe = false

    var body: some View {
        GeometryReader { geo in
            let ratio = focus.image.map { CGFloat($0.width) / CGFloat($0.height) } ?? 1.5
            let size = Self.padSize(in: geo.size, aspect: ratio)
            ZStack(alignment: .topLeading) {
                backdrop
                    .frame(width: size.width, height: size.height)
                ForEach(Array(focus.frames.enumerated()), id: \.offset) { item in
                    let rect = item.element
                    let main = rect.width == focus.frames.map(\.width).max()
                    Rectangle()
                        .stroke(main ? Color.yellow : Color.white.opacity(0.8), lineWidth: main ? 2 : 1)
                        .frame(width: max(6, rect.width * size.width), height: max(6, rect.height * size.height))
                        .offset(x: rect.minX * size.width, y: rect.minY * size.height)
                }
                if let target = focus.target {
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(Color.cyan, style: StrokeStyle(lineWidth: 2, dash: [3, 2]))
                        .frame(width: 22, height: 22)
                        .offset(x: target.x * size.width - 11, y: target.y * size.height - 11)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.25), lineWidth: 1))
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { value in
                move(to: value.location, in: size)
            }, including: !sharesSwipe && canMove && focus.state == .live ? .all : .none)
            .gesture(SpatialTapGesture().onEnded { value in
                move(to: value.location, in: size)
            }, including: sharesSwipe && canMove && focus.state == .live ? .all : .none)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement()
            .accessibilityLabel("Live view")
            .accessibilityValue(focus.target != nil ? "AF point pending" : (focus.frames.isEmpty ? "" : "Camera AF point shown"))
            .accessibilityHint(canMove && focus.state == .live ? "Touch the picture to move the AF point" : "")
        }
    }

    private func move(to point: CGPoint, in size: CGSize) {
        guard canMove, focus.state == .live, size.width > 0, size.height > 0 else { return }
        focus.move(to: CGPoint(x: point.x / size.width, y: point.y / size.height))
    }

    @ViewBuilder private var backdrop: some View {
        if let image = focus.image {
            Image(decorative: image, scale: 1)
                .resizable()
                .scaledToFit()
        } else {
            // No picture yet: a dark field with thirds, so the pad still reads as the frame.
            ZStack {
                Color.white.opacity(0.08)
                GeometryReader { g in
                    Path { p in
                        for i in 1...2 {
                            let x = g.size.width * CGFloat(i) / 3, y = g.size.height * CGFloat(i) / 3
                            p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: g.size.height))
                            p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: g.size.width, y: y))
                        }
                    }
                    .stroke(Color.white.opacity(0.15), lineWidth: 1)
                }
                if focus.state == .starting {
                    Text("Starting live view…").font(.caption2).foregroundColor(.secondary)
                }
            }
        }
    }

    /// The largest uncropped image that fits.
    static func padSize(in space: CGSize, aspect: CGFloat) -> CGSize {
        let width = min(space.width, space.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }
}
