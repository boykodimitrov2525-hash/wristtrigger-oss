import SwiftUI
import TriggerKit

/// Camera-reported options have separate destinations from live point placement.
struct FocusTypesScreen: View {
    @ObservedObject var exposure: ExposureControl

    var body: some View {
        CameraOptionMenu(title: "Focus controls", exposure: exposure,
                         names: [.afoperation, .afmethod, .tracking])
    }
}

struct DriveMeteringScreen: View {
    @ObservedObject var exposure: ExposureControl

    var body: some View {
        CameraOptionMenu(title: "Drive & metering", exposure: exposure, names: [.drive, .metering])
    }
}

struct CameraOptionMenu: View {
    let title: String
    @ObservedObject var exposure: ExposureControl
    let names: [CCAPISettingName]

    var body: some View {
        AtlasScreen(title: title) {
            WatchScroll {
                if exposure.settings.isEmpty {
                    ExposureStatusPage(exposure: exposure)
                } else {
                    AtlasRows {
                        ForEach(names, id: \.self) { name in
                            if name != names.first { Divider() }
                            NavigationLink {
                                ExposureDialPage(exposure: exposure, name: name)
                            } label: {
                                AtlasRowLabel(title: CCAPIDisplay.label(name), value: exposure.settings[name].map {
                                    CCAPIDisplay.text(name, $0.value)
                                })
                            }
                        }
                    }
                }
            }
        }
        .onAppear { exposure.refreshIfStale() }
    }
}

/// The colour page, after the exposure dials: Picture Style and white balance (each opens
/// its list), and the Kelvin value with − / + when white balance is set to Kelvin.
public struct ColorPage: View {
    @ObservedObject private var exposure: ExposureControl

    public init(exposure: ExposureControl) {
        self.exposure = exposure
    }

    public var body: some View {
        AtlasScreen(title: "Color") {
            WatchScroll {
                if exposure.settings[.picturestyle] == nil && exposure.settings[.wb] == nil {
                    ExposureStatusPage(exposure: exposure)
                } else {
                    AtlasRows {
                        colorOption(.picturestyle)
                        if exposure.settings[.picturestyle] != nil && exposure.settings[.wb] != nil { Divider() }
                        colorOption(.wb)
                        if exposure.settings[.wb]?.value.hasPrefix("colortemp") == true,
                           let kelvin = exposure.settings[.colortemperature] {
                            Divider()
                            NavigationLink {
                                ExposureDialPage(exposure: exposure, name: .colortemperature)
                            } label: {
                                AtlasRowLabel(title: "Kelvin", value: CCAPIDisplay.text(.colortemperature, kelvin.value))
                            }
                        }
                    }
                }
            }
        }
        .onAppear { exposure.refreshIfStale() }
    }

    @ViewBuilder private func colorOption(_ name: CCAPISettingName) -> some View {
        if let setting = exposure.settings[name] {
            NavigationLink {
                ExposureDialPage(exposure: exposure, name: name)
            } label: {
                AtlasRowLabel(title: CCAPIDisplay.label(name), value: CCAPIDisplay.text(name, setting.value))
            }
        }
    }
}

/// The modes page: drive, AF operation, AF area and metering as a two-by-two grid of cards,
/// each opening its list.
public struct ModesPage: View {
    @ObservedObject private var exposure: ExposureControl

    public init(exposure: ExposureControl) {
        self.exposure = exposure
    }

    static let rows: [(CCAPISettingName, String)] = [
        (.drive, "square.stack.3d.down.right"), (.afoperation, "scope"),
        (.afmethod, "viewfinder"), (.metering, "circle.dashed.inset.filled"),
    ]

    public var body: some View {
        if Self.rows.allSatisfy({ exposure.settings[$0.0] == nil }) {
            ExposureStatusPage(exposure: exposure)
        } else {
            VStack(spacing: 6) {
                Text("Modes").font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                Spacer(minLength: 0)
                ForEach([0, 2], id: \.self) { first in
                    HStack(spacing: 6) {
                        ForEach(Self.rows[first..<first + 2], id: \.0) { name, symbol in
                            ColorRow(exposure: exposure, name: name, symbol: symbol, compact: true)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
        }
    }
}

/// A setting's name and current value as a tappable card that opens its option list.
struct ColorRow: View {
    @ObservedObject var exposure: ExposureControl
    let name: CCAPISettingName
    let symbol: String
    /// Half-width card: no symbol or chevron, smaller value.
    var compact = false

    var body: some View {
        let setting = exposure.settings[name]
        NavigationLink {
            ExposureDialPage(exposure: exposure, name: name)
        } label: {
            HStack(spacing: 8) {
                // The current value's own picture where it has one, else the row's symbol.
                let glyph = setting.flatMap { ModeGlyph.has(name, $0.value) ? $0.value : nil }
                if !compact {
                    if let glyph {
                        ModeGlyph(name: name, value: glyph)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.yellow)
                            .frame(width: 22)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(CCAPIDisplay.label(name))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        // In a half-width card the picture sits beside the label, so the value keeps the full width.
                        if compact, let glyph {
                            Spacer(minLength: 0)
                            ModeGlyph(name: name, value: glyph, size: 20)
                        }
                    }
                    Text(setting.map { CCAPIDisplay.text(name, $0.value) } ?? "–")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundColor(setting?.isWritable == false ? .secondary : .white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: compact ? 0 : 4)
                if !compact { Image(systemName: "chevron.right").font(.caption2).foregroundColor(.secondary) }
            }
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, 8)
            .frame(minHeight: compact ? 56 : nil)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.1)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(setting == nil)
        .accessibilityLabel("\(CCAPIDisplay.label(name)): \(setting.map { CCAPIDisplay.text(name, $0.value) } ?? "not reported")")
    }
}

/// Kelvin with − / + in the camera's steps (100 K on the R6 Mark III). The next page to
/// the right turns the same value with the crown.
struct KelvinRow: View {
    @ObservedObject var exposure: ExposureControl
    let setting: CCAPISetting

    var body: some View {
        let index = exposure.index(of: .colortemperature)
        HStack(spacing: 6) {
            StepPill(symbol: "minus", enabled: (index ?? 0) > 0) { exposure.step(.colortemperature, by: -1) }
                .accessibilityLabel("Cooler")
            Text(CCAPIDisplay.text(.colortemperature, setting.value))
                .font(.system(size: 18, weight: .semibold, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity)
            StepPill(symbol: "plus", enabled: index.map { $0 < setting.ability.count - 1 } == true) {
                exposure.step(.colortemperature, by: 1)
            }
            .accessibilityLabel("Warmer")
        }
    }
}
