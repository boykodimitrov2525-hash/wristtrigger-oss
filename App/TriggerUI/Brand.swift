import SwiftUI

// App logo concepts and the quick-launch complication faces. Plain SwiftUI, so the
// Mac render tool draws exactly what the watch and the icon export use.

/// Logo concepts for the app icon. The icon is drawn full-bleed square; watchOS masks it to a circle.
public enum LogoConcept: String, CaseIterable, Identifiable, Sendable {
    case shutter
    case countdown
    case aperture
    case signal

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .shutter: return "A · Shutter"
        case .countdown: return "B · Countdown"
        case .aperture: return "C · Aperture"
        case .signal: return "D · Signal"
        }
    }
}

public struct AppLogo: View {
    let concept: LogoConcept

    public init(_ concept: LogoConcept) {
        self.concept = concept
    }

    public var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                background(s)
                art(s)
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder private func background(_ s: CGFloat) -> some View {
        switch concept {
        case .shutter:
            // Lighter than the watch's black home screen, so the disc edge shows at 20–30 px.
            RadialGradient(colors: [Color(white: 0.34), Color(white: 0.13)],
                           center: .init(x: 0.35, y: 0.3), startRadius: 0, endRadius: s * 0.85)
        case .countdown:
            LinearGradient(colors: [Color(white: 0.17), Color(white: 0.04)], startPoint: .top, endPoint: .bottom)
        case .aperture:
            LinearGradient(colors: [Color(red: 1.0, green: 0.56, blue: 0.0), Color(red: 0.91, green: 0.2, blue: 0.11)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        case .signal:
            LinearGradient(colors: [Color(red: 0.04, green: 0.52, blue: 1.0), Color(red: 0.0, green: 0.25, blue: 0.66)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    @ViewBuilder private func art(_ s: CGFloat) -> some View {
        switch concept {
        case .shutter:
            ShutterMark(lineFraction: 0.12)
                .frame(width: s * 0.62, height: s * 0.62)
        case .countdown:
            ZStack {
                Circle().stroke(Color.white.opacity(0.22), lineWidth: s * 0.07)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Color(red: 1.0, green: 0.84, blue: 0.04),
                            style: StrokeStyle(lineWidth: s * 0.07, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Circle().fill(Color.white).padding(s * 0.105)
            }
            .frame(width: s * 0.6, height: s * 0.6)
        case .aperture:
            ApertureMark()
                .fill(Color.white, style: FillStyle(eoFill: true))
                .frame(width: s * 0.64, height: s * 0.64)
        case .signal:
            SignalMark()
                .frame(width: s, height: s)
        }
    }
}

/// The app's shutter button as a mark: a ring and a filled disc.
public struct ShutterMark: View {
    /// Ring width as a fraction of the mark's size.
    let lineFraction: CGFloat

    public init(lineFraction: CGFloat = 0.12) {
        self.lineFraction = lineFraction
    }

    public var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().stroke(Color.white, lineWidth: s * lineFraction)
                Circle().fill(Color.white).padding(s * lineFraction * 1.9)
            }
            .padding(s * lineFraction / 2)
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// A disc with a six-blade aperture opening; the blade edges run from the opening to the rim.
struct ApertureMark: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let hole = r * 0.42
        var path = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        let vertices = (0..<6).map { i -> CGPoint in
            let a = Double(i) * .pi / 3 - .pi / 2
            return CGPoint(x: c.x + hole * cos(a), y: c.y + hole * sin(a))
        }
        path.addLines(vertices)
        path.closeSubpath()
        // Blade edges: thin cuts from each opening corner, tangent-ish toward the rim.
        for (i, v) in vertices.enumerated() {
            let a = Double(i) * .pi / 3 - .pi / 2 + .pi / 2.4
            let end = CGPoint(x: v.x + r * 1.2 * cos(a), y: v.y + r * 1.2 * sin(a))
            let w = r * 0.045
            let n = CGPoint(x: -sin(a) * w, y: cos(a) * w)
            var cut = Path()
            cut.move(to: CGPoint(x: v.x - n.x, y: v.y - n.y))
            cut.addLine(to: CGPoint(x: end.x - n.x, y: end.y - n.y))
            cut.addLine(to: CGPoint(x: end.x + n.x, y: end.y + n.y))
            cut.addLine(to: CGPoint(x: v.x + n.x, y: v.y + n.y))
            cut.closeSubpath()
            path.addPath(cut.intersection(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))))
        }
        return path
    }
}

/// A shutter disc sending two waves toward the camera (upper right).
struct SignalMark: View {
    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let center = CGPoint(x: s * 0.42, y: s * 0.58)
            ZStack {
                Circle().fill(Color.white)
                    .frame(width: s * 0.30, height: s * 0.30)
                    .position(center)
                ForEach([0.29, 0.41], id: \.self) { radius in
                    Path { p in
                        p.addArc(center: center, radius: s * radius, startAngle: .degrees(-78),
                                 endAngle: .degrees(-12), clockwise: false)
                    }
                    .stroke(Color.white, style: StrokeStyle(lineWidth: s * 0.06, lineCap: .round))
                }
            }
            .frame(width: s, height: s)
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

// MARK: Quick launch faces

/// Watch-face complication and Smart Stack faces. The widget extension wraps these in
/// WidgetKit; tapping any of them opens the app.
public enum QuickLaunch {
    /// Circular complication: the shutter mark.
    public struct Circular: View {
        public init() {}
        public var body: some View {
            ShutterMark(lineFraction: 0.13)
                .padding(9)
                .accessibilityLabel("Open Trigger")
        }
    }

    /// Smart Stack and rectangular complication.
    public struct Rectangular: View {
        public init() {}
        public var body: some View {
            HStack(spacing: 8) {
                ShutterMark(lineFraction: 0.13)
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Trigger")
                        .font(.headline)
                    Text("Camera remote")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Open Trigger, camera remote")
        }
    }
}
