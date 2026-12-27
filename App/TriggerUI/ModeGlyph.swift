import SwiftUI
import TriggerKit

/// A small picture for one value of a camera mode, shown beside its name: AF area and
/// metering are drawn like the camera's own viewfinder marks; AF operation, drive and white
/// balance use system symbols. Values without a picture show nothing, so the text stands alone.
public struct ModeGlyph: View {
    let name: CCAPISettingName
    let value: String
    var size: CGFloat = 26

    public init(name: CCAPISettingName, value: String, size: CGFloat = 26) {
        self.name = name
        self.value = value
        self.size = size
    }

    /// True when `body` draws something for this value.
    static func has(_ name: CCAPISettingName, _ value: String) -> Bool {
        switch name {
        case .afmethod: return afArea[value] != nil
        case .metering: return metering.contains(value)
        default: return symbol(name, value) != nil
        }
    }

    public var body: some View {
        Group {
            switch name {
            case .afmethod:
                if let mark = Self.afArea[value] {
                    Canvas { context, canvas in Self.drawAFArea(mark, in: canvas, context: &context) }
                }
            case .metering:
                if Self.metering.contains(value) {
                    Canvas { context, canvas in Self.drawMetering(value, in: canvas, context: &context) }
                }
            default:
                if let symbol = Self.symbol(name, value) {
                    Image(systemName: symbol)
                        .font(.system(size: size * 0.62, weight: .semibold))
                        .foregroundColor(.yellow)
                }
            }
        }
        .frame(width: size, height: size * 0.75)
        .accessibilityHidden(true)
    }

    // MARK: System symbols

    static func symbol(_ name: CCAPISettingName, _ value: String) -> String? {
        switch name {
        case .afoperation:
            return ["oneshot": "1.circle", "servo": "arrow.triangle.2.circlepath", "aifocus": "a.circle"][value]
        case .tracking:
            return ["enable": "person.fill.viewfinder", "disable": "viewfinder"][value]
        case .drive:
            return ["single": "square", "lowspeed": "square.on.square", "highspeed": "square.stack",
                    "cont_super_hi": "square.stack.fill", "self_10sec": "timer", "self_2sec": "timer",
                    "self_continuous": "timer.square"][value]
        case .wb:
            if value.hasPrefix("colortemp") { return "k.circle.fill" }
            return ["auto": "a.circle", "awbwhite": "a.circle.fill", "daylight": "sun.max.fill", "shade": "house.fill",
                    "cloudy": "cloud.fill", "tungsten": "lightbulb.fill", "whitefluorescent": "light.max",
                    "flash": "bolt.fill", "custom": "square.dashed"][value]
        default:
            return nil
        }
    }

    // MARK: AF area

    enum AFMark { case spot, point, cross, around, zone(CGSize), whole }

    static let afArea: [String: AFMark] = [
        "spot": .spot, "1point": .point, "expand_cross": .cross, "expand_around": .around,
        "flexible_zone_1": .zone(CGSize(width: 0.34, height: 0.5)),   // square-ish
        "flexible_zone_2": .zone(CGSize(width: 0.22, height: 0.8)),   // tall
        "flexible_zone_3": .zone(CGSize(width: 0.72, height: 0.34)),  // wide
        "whole_area": .whole,
    ]

    /// The viewfinder as a thin rounded frame with the AF mark inside, yellow like the
    /// active AF frame on the trackpad.
    static func drawAFArea(_ mark: AFMark, in canvas: CGSize, context: inout GraphicsContext) {
        let frame = CGRect(origin: .zero, size: canvas).insetBy(dx: 1, dy: 1)
        context.stroke(Path(roundedRect: frame, cornerRadius: 3), with: .color(.white.opacity(0.45)), lineWidth: 1)
        let centre = CGPoint(x: frame.midX, y: frame.midY)
        let unit = canvas.height * 0.22
        func square(_ side: CGFloat, at point: CGPoint = centre) -> Path {
            Path(CGRect(x: point.x - side / 2, y: point.y - side / 2, width: side, height: side))
        }
        func dots(_ offsets: [(CGFloat, CGFloat)]) {
            for (dx, dy) in offsets {
                context.fill(square(unit * 0.45, at: CGPoint(x: centre.x + dx * unit * 1.25, y: centre.y + dy * unit * 1.25)),
                             with: .color(.yellow))
            }
        }
        switch mark {
        case .spot:
            context.stroke(square(unit * 0.9), with: .color(.yellow), lineWidth: 1.5)
            context.fill(square(unit * 0.3), with: .color(.yellow))
        case .point:
            context.stroke(square(unit * 1.2), with: .color(.yellow), lineWidth: 1.5)
        case .cross:
            context.stroke(square(unit), with: .color(.yellow), lineWidth: 1.5)
            dots([(0, -1), (0, 1), (-1, 0), (1, 0)])
        case .around:
            context.stroke(square(unit), with: .color(.yellow), lineWidth: 1.5)
            dots([(0, -1), (0, 1), (-1, 0), (1, 0), (-1, -1), (1, -1), (-1, 1), (1, 1)])
        case .zone(let part):
            let zone = CGRect(x: centre.x - frame.width * part.width / 2, y: centre.y - frame.height * part.height / 2,
                              width: frame.width * part.width, height: frame.height * part.height)
            context.stroke(brackets(zone, arm: unit * 0.6), with: .color(.yellow), lineWidth: 1.5)
        case .whole:
            context.stroke(brackets(frame.insetBy(dx: 3, dy: 3), arm: unit * 0.8), with: .color(.yellow), lineWidth: 1.5)
        }
    }

    /// Four corner brackets of a rectangle.
    private static func brackets(_ rect: CGRect, arm: CGFloat) -> Path {
        let arm = min(arm, rect.width / 2, rect.height / 2)
        var path = Path()
        for (x, dx) in [(rect.minX, arm), (rect.maxX, -arm)] {
            for (y, dy) in [(rect.minY, arm), (rect.maxY, -arm)] {
                path.move(to: CGPoint(x: x + dx, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + dy))
            }
        }
        return path
    }

    // MARK: Metering

    static let metering: Set<String> = ["evaluative", "partial", "spot", "center_weighted_average"]

    /// Canon's metering marks: a frame with, for evaluative, a ring and a dot; partial, a
    /// ring; spot, a dot; centre-weighted, nothing inside.
    static func drawMetering(_ value: String, in canvas: CGSize, context: inout GraphicsContext) {
        let frame = CGRect(origin: .zero, size: canvas).insetBy(dx: 1.5, dy: 1.5)
        context.stroke(Path(roundedRect: frame, cornerRadius: 3), with: .color(.yellow), lineWidth: 1.5)
        let radius = canvas.height * 0.26
        func circle(_ r: CGFloat) -> Path {
            Path(ellipseIn: CGRect(x: frame.midX - r, y: frame.midY - r, width: r * 2, height: r * 2))
        }
        if value == "evaluative" || value == "partial" {
            context.stroke(circle(radius), with: .color(.yellow), lineWidth: 1.5)
        }
        if value == "evaluative" || value == "spot" {
            context.fill(circle(radius * 0.38), with: .color(.yellow))
        }
    }
}
