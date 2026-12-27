import SwiftUI
import TriggerKit

// Exposure control: swipe left from the shutter for ISO, then shutter speed, aperture and
// exposure compensation, one per page. On each page the Digital Crown turns the value like
// a camera dial, one allowed value per detent; − and + do the same. Before the camera is
// reachable, a single page explains what is missing.

/// The exposure pages for the root page view: one dial per setting, or one status page.
public struct ExposurePages: View {
    @ObservedObject private var exposure: ExposureControl

    public init(exposure: ExposureControl) {
        self.exposure = exposure
    }

    public var body: some View {
        let names = ExposureControl.shown.filter { exposure.settings[$0] != nil }
        if names.isEmpty {
            ExposureStatusPage(exposure: exposure)
                .tag(ExposureControl.statusPage)
        } else {
            ForEach(names, id: \.self) { name in
                ExposureDialPage(exposure: exposure, name: name)
                    .tag(name.rawValue)
            }
        }
    }
}

/// Shown until the camera's values are in: not set up, connecting, or not reachable.
public struct ExposureStatusPage: View {
    @ObservedObject private var exposure: ExposureControl

    public init(exposure: ExposureControl) {
        self.exposure = exposure
    }

    // No reading on appear: page views rebuild often, and a read that redraws the page
    // would start the next read. ExposureControl reads when the page is turned to.
    public var body: some View {
        content
    }

    @ViewBuilder private var content: some View {
        switch exposure.status {
        case .notSetUp:
            ExposureMessage(symbol: "slider.horizontal.3", tint: .secondary, title: "Exposure",
                            detail: "Enable Camera Control API on the camera, then enter its address in More settings › Camera Wi-Fi.")
        case .failed(let message):
            ExposureMessage(symbol: "exclamationmark.triangle.fill", tint: .orange, title: "No camera",
                            detail: message, actionTitle: "Try again") { exposure.refresh() }
        case .ready:
            ExposureMessage(symbol: "slider.horizontal.3", tint: .secondary, title: "Unavailable",
                            detail: "The camera did not report these settings in its current mode.")
        case .loading:
            ExposureMessage(symbol: "wifi", tint: .secondary, title: "Connecting…",
                            detail: "Reaching the camera at \(exposure.address).")
        }
    }
}

/// Camera values and legal steps come from the connected camera.
public struct ExposureDialPage: View {
    @ObservedObject private var exposure: ExposureControl
    private let name: CCAPISettingName

    public init(exposure: ExposureControl, name: CCAPISettingName) {
        self.exposure = exposure
        self.name = name
    }

    public var body: some View {
        AtlasScreen(title: CCAPIDisplay.label(name)) {
            if let setting = exposure.settings[name] {
                dial(setting)
            } else if exposure.status == .ready {
                Text("Camera did not report this setting.").font(.footnote)
            } else if exposure.status == .notSetUp {
                NavigationLink { CameraWiFiScreen(exposure: exposure) } label: {
                    CapturePill("Set up camera Wi-Fi")
                }
                .buttonStyle(.plain)
            } else {
                ExposureStatusPage(exposure: exposure)
            }
        }
        .onAppear { exposure.refreshIfStale() }
    }

    private func dial(_ setting: CCAPISetting) -> some View {
        let options = setting.ability
        let index = exposure.index(of: name)
        let editable = exposure.status == .ready && setting.isWritable
        let position = Binding<Int>(
            get: { exposure.index(of: name) ?? 0 },
            set: { exposure.select(name, index: $0) }
        )
        return VStack(spacing: 4) {
            Spacer(minLength: 0)
            Text(CCAPIDisplay.text(name, setting.value))
                .font(.system(size: 58, weight: .semibold).monospacedDigit())
                .multilineTextAlignment(.center)
                .lineLimit(name == .picturestyle || name == .afmethod || name == .metering || name == .wb ? 2 : 1)
                .minimumScaleFactor(0.35)
                .accessibilityLabel(CCAPIDisplay.label(name))
                .accessibilityValue(CCAPIDisplay.text(name, setting.value))

            if case let .failed(reason) = exposure.status {
                Button { exposure.refresh() } label: {
                    Label(reason, systemImage: "arrow.clockwise").lineLimit(2)
                }
                .font(.caption2).foregroundStyle(.orange)
                .accessibilityHint("Retry camera read")
            } else if exposure.isPending(name) {
                Text("Sending…").font(.caption2).foregroundStyle(.cyan)
            } else if !setting.isWritable {
                Text("Set by camera mode").font(.caption2)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                StepPill(symbol: "minus", enabled: editable && (index ?? 0) > 0) {
                    exposure.step(name, by: -1)
                }
                .accessibilityLabel("Previous " + CCAPIDisplay.label(name))
                StepPill(symbol: "plus", enabled: editable && (index ?? -1) < options.count - 1) {
                    if exposure.index(of: name) == nil { exposure.select(name, index: 0) }
                    else { exposure.step(name, by: 1) }
                }
                .accessibilityLabel("Next " + CCAPIDisplay.label(name))
            }
        }
        .modifier(CameraSettingCrown(position: position, count: editable ? options.count : 0))
    }
}

private struct CameraSettingCrown: ViewModifier {
    @Binding var position: Int
    let count: Int
    #if os(watchOS)
    @FocusState private var focused: Bool
    #endif

    func body(content: Content) -> some View {
        #if os(watchOS)
        if count > 1 {
            content
                .focusable()
                .focused($focused)
                .digitalCrownRotation(
                    Binding(get: { Double(position) }, set: { position = Int($0.rounded()) }),
                    from: 0, through: Double(count - 1), by: 1, sensitivity: .low,
                    isContinuous: false, isHapticFeedbackEnabled: true
                )
                .onAppear { focused = true }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// − or + as a 44 pt pill, styled like the AF button so white stays the shutter's colour.
struct StepPill: View {
    let symbol: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white.opacity(enabled ? 1 : 0.25))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Capsule().fill(Color.white.opacity(enabled ? 0.18 : 0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Icon, title and a short explanation, with an optional button.
struct ExposureMessage: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        WatchScroll {
            VStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.title3)
                    .foregroundColor(tint)
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(ActionButtonStyle(prominent: true))
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 6)
        }
    }
}
