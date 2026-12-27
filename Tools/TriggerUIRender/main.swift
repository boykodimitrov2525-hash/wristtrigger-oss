import AppKit
import SwiftUI
import TriggerKit
import TriggerUI

// Renders every watch screen, the quick-launch faces and the logo concepts into one
// overview sheet (PNG) for review. With --icon <concept>, writes that concept as the
// 1024 px app icon instead.
//   swift run TriggerUIRender <output.png>
//   swift run TriggerUIRender --icon shutter <AppIcon.png>
// Mac fonts stand in for SF Compact, so text is slightly wider than on the watch.

/// Apple Watch screens in points.
let screen45 = CGSize(width: 198, height: 242)
let screen40 = CGSize(width: 162, height: 197)

struct Frame: Identifiable {
    let id: String
    let remote: CameraRemote
    var size = screen45
}

@MainActor
func screenFrames() -> [Frame] {
    [
        Frame(id: "Ready · Photo", remote: .preview(.ready, shotMode: .photo)),
        Frame(id: "Ready · 2 s", remote: .preview(.ready, shotMode: .timer)),
        Frame(id: "Ready · Video", remote: .preview(.ready, shotMode: .video)),
        Frame(id: "Recording", remote: .preview(.ready, shotMode: .video, recordingFor: 12)),
        Frame(id: "Not paired", remote: .preview(.notPaired, cameraName: nil)),
        Frame(id: "Searching", remote: .preview(.searching, cameraName: nil)),
        Frame(id: "Reconnecting (paired)", remote: .preview(.connecting)),
        Frame(id: "Failed", remote: .preview(.failed(title: "Camera not found",
              detail: "Open Connect to Wireless Remote on the camera, then search again."), cameraName: nil)),
        Frame(id: "40 mm · Photo", remote: .preview(.ready, shotMode: .photo), size: screen40),
        Frame(id: "40 mm · Recording", remote: .preview(.ready, shotMode: .video, recordingFor: 75), size: screen40),
        Frame(id: "40 mm · Not paired", remote: .preview(.notPaired, cameraName: nil), size: screen40),
        Frame(id: "Bluetooth off", remote: .preview(.bluetoothOff)),
    ]
}

@MainActor
func timerFrames() -> [Frame] {
    [
        Frame(id: "Timer · 10 s set", remote: .preview(.ready, shotMode: .timer, timerSeconds: 10)),
        Frame(id: "Counting · tap to stop", remote: .preview(.ready, shotMode: .timer, timerSeconds: 10, countdownLeft: 7)),
        Frame(id: "Last 2 s · camera has it", remote: .preview(.ready, shotMode: .timer, timerSeconds: 10, countdownLeft: 1.4)),
        Frame(id: "40 mm · Counting", remote: .preview(.ready, shotMode: .timer, timerSeconds: 5, countdownLeft: 3.2),
              size: screen40),
    ]
}

@MainActor
func programFrames() -> [Frame] {
    [
        Frame(id: "Lapse · 30 shots, every 5 s", remote: .preview(.ready, shotMode: .interval)),
        Frame(id: "Lapse · running 12 of 30", remote: .preview(.ready, shotMode: .interval, intervalTaken: 12)),
        Frame(id: "40 mm · Lapse running", remote: .preview(.ready, shotMode: .interval, intervalShots: 200, intervalTaken: 137),
              size: screen40),
    ]
}

/// Sample camera values for the exposure page, in CCAPI's raw spelling.
@MainActor
func exposureSettings(tvWritable: Bool = true) -> [CCAPISetting] {
    [
        CCAPISetting(name: .iso, value: "800", ability: ["auto", "100", "200", "400", "800", "1600", "3200", "6400"]),
        CCAPISetting(name: .tv, value: "1/250", ability: tvWritable ? ["1/60", "1/125", "1/250", "1/500", "1/1000"] : []),
        CCAPISetting(name: .av, value: "f5.6", ability: ["f2.8", "f4.0", "f5.6", "f8.0", "f11"]),
        CCAPISetting(name: .exposure, value: "+0_1/3", ability: ["-0_2/3", "-0_1/3", "+0.0", "+0_1/3", "+0_2/3"]),
    ]
}

struct ExposureFrame: Identifiable {
    let id: String
    let exposure: ExposureControl
    /// The setting's dial page; nil shows the status page.
    var name: CCAPISettingName? = nil
    var size = screen45
}

@MainActor
func exposureFrames() -> [ExposureFrame] {
    let ready = ExposureControl.preview(.ready, settings: exposureSettings())
    let avMode = ExposureControl.preview(.ready, settings: exposureSettings(tvWritable: false))
    let busy = ExposureControl.preview(.failed("The camera said: Device busy (503)."), settings: exposureSettings())
    return [
        ExposureFrame(id: "ISO · page 2", exposure: ready, name: .iso),
        ExposureFrame(id: "Shutter · page 3", exposure: ready, name: .tv),
        ExposureFrame(id: "Shutter · locked in Av", exposure: avMode, name: .tv),
        ExposureFrame(id: "Aperture · page 4", exposure: ready, name: .av),
        ExposureFrame(id: "Exp. comp · page 5", exposure: ready, name: .exposure),
        ExposureFrame(id: "Write refused", exposure: busy, name: .iso),
        ExposureFrame(id: "Not set up", exposure: .preview(.notSetUp, address: "")),
        ExposureFrame(id: "Camera not reachable", exposure: .preview(.failed(
            "Camera not reachable at 192.168.1.60. Check that it is on the same Wi-Fi with Camera Control API connected. The watch may route through the iPhone: try with the iPhone's Bluetooth off."))),
        ExposureFrame(id: "40 mm · Shutter", exposure: ready, name: .tv, size: screen40),
    ]
}

struct ExposureGrid: View {
    let frames: [ExposureFrame]

    var body: some View {
        let rows = stride(from: 0, to: frames.count, by: 4).map { Array(frames[$0..<min($0 + 4, frames.count)]) }
        VStack(alignment: .leading, spacing: 22) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: 20) {
                    ForEach(rows[row]) { frame in
                        WatchTile(label: frame.id, size: frame.size) {
                            Group {
                                if let name = frame.name {
                                    ExposureDialPage(exposure: frame.exposure, name: name)
                                } else {
                                    ExposureStatusPage(exposure: frame.exposure)
                                }
                            }
                            .padding(.top, 8)
                        }
                    }
                }
            }
        }
    }
}

@MainActor
func cameraSettings(kelvin: Bool = false) -> [CCAPISetting] {
    exposureSettings() + [
        CCAPISetting(name: .afoperation, value: "servo", ability: ["oneshot", "servo", "aifocus"]),
        CCAPISetting(name: .afmethod, value: "expand_cross", ability: ["spot", "1point", "expand_cross", "whole_area"]),
        CCAPISetting(name: .tracking, value: "enable", ability: ["enable", "disable"]),
        CCAPISetting(name: .drive, value: "single", ability: ["single", "highspeed", "lowspeed"]),
        CCAPISetting(name: .metering, value: "evaluative", ability: ["evaluative", "partial", "spot"]),
        CCAPISetting(name: .picturestyle, value: "faithful", ability: ["standard", "portrait", "faithful", "monochrome"]),
        CCAPISetting(name: .wb, value: kelvin ? "colortemp" : "awbwhite", ability: ["auto", "awbwhite", "daylight", "colortemp"]),
        CCAPISetting(name: .colortemperature, value: "5600", ability: stride(from: 2500, through: 10000, by: 100).map(String.init)),
    ]
}

/// The colour page.
struct FocusColorTiles: View {
    var body: some View {
        let exposure = ExposureControl.preview(.ready, settings: cameraSettings(), address: "192.168.1.50", reachable: true)
        let kelvin = ExposureControl.preview(.ready, settings: cameraSettings(kelvin: true), address: "192.168.1.50", reachable: true)
        return HStack(alignment: .top, spacing: 20) {
            WatchTile(label: "Colour") { ColorPage(exposure: exposure).padding(.top, 8) }
            WatchTile(label: "Colour · Kelvin white balance") { ColorPage(exposure: kelvin).padding(.top, 8) }
            WatchTile(label: "40 mm · Colour", size: screen40) { ColorPage(exposure: kelvin).padding(.top, 8) }
            WatchTile(label: "Kelvin · crown dial") { ExposureDialPage(exposure: kelvin, name: .colortemperature).padding(.top, 8) }
            WatchTile(label: "Picture Style · crown dial") { ExposureDialPage(exposure: kelvin, name: .picturestyle).padding(.top, 8) }
        }
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .semibold))
            .foregroundColor(.white)
    }
}

struct WatchTile<Content: View>: View {
    let label: String
    var size = screen45
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 8) {
            content
                .frame(width: size.width, height: size.height)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 36, style: .continuous))
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 46, style: .continuous).fill(Color(white: 0.12)))
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Color(white: 0.75))
        }
    }
}

struct FrameGrid: View {
    let frames: [Frame]
    private let connected = ExposureControl.preview(.ready, reachable: true)

    private func render(_ frame: Frame) -> some View {
        let reachable = frame.remote.status == .ready
        frame.remote.wifi = reachable ? connected : nil
        return TriggerScreen(remote: frame.remote).padding(.top, 8)
    }

    var body: some View {
        let rows = stride(from: 0, to: frames.count, by: 4).map { Array(frames[$0..<min($0 + 4, frames.count)]) }
        VStack(alignment: .leading, spacing: 22) {
            ForEach(rows.indices, id: \.self) { row in
                HStack(alignment: .top, spacing: 20) {
                    ForEach(rows[row]) { frame in
                        WatchTile(label: frame.id, size: frame.size) {
                            render(frame)
                        }
                    }
                }
            }
        }
    }
}

/// A Modular-style watch face with the complications, and the Smart Stack card.
struct QuickLaunchTiles: View {
    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            WatchTile(label: "Watch face · circular") {
                VStack(spacing: 10) {
                    Text("10:09").font(.system(size: 40, weight: .semibold, design: .rounded)).foregroundColor(.white)
                    HStack(spacing: 14) {
                        complicationSlot { QuickLaunch.Circular() }
                        complicationSlot { Image(systemName: "heart.fill").foregroundColor(.red) }
                        complicationSlot { Image(systemName: "sun.max.fill").foregroundColor(.yellow) }
                    }
                }
            }
            WatchTile(label: "Smart Stack · rectangular") {
                VStack(spacing: 8) {
                    Text("10:09").font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundColor(.white)
                    QuickLaunch.Rectangular()
                        .foregroundColor(.white)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.16)))
                        .padding(.horizontal, 8)
                    RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(white: 0.10))
                        .frame(height: 50).padding(.horizontal, 8)
                }
            }
        }
    }

    private func complicationSlot<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .font(.system(size: 20))
            .frame(width: 46, height: 46)
            .background(Circle().fill(Color(white: 0.16)))
    }
}

struct LogoTile: View {
    let concept: LogoConcept

    var body: some View {
        VStack(spacing: 10) {
            AppLogo(concept).frame(width: 150, height: 150).clipShape(Circle())
            HStack(alignment: .bottom, spacing: 14) {
                AppLogo(concept).frame(width: 48, height: 48).clipShape(Circle())
                AppLogo(concept).frame(width: 30, height: 30).clipShape(Circle())
                AppLogo(concept).frame(width: 20, height: 20).clipShape(Circle())
            }
            Text(concept.title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(Color(white: 0.75))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(Color(white: 0.10)))
    }
}

/// Every drawn or symbol glyph, to check them at a glance.
struct GlyphSheet: View {
    static let all: [(CCAPISettingName, [String])] = [
        (.afmethod, ["spot", "1point", "expand_cross", "expand_around", "flexible_zone_1", "flexible_zone_2", "flexible_zone_3", "whole_area"]),
        (.metering, ["evaluative", "partial", "spot", "center_weighted_average"]),
        (.afoperation, ["oneshot", "servo", "aifocus"]),
        (.drive, ["single", "lowspeed", "highspeed", "cont_super_hi", "self_10sec", "self_continuous"]),
        (.wb, ["auto", "awbwhite", "daylight", "shade", "cloudy", "tungsten", "whitefluorescent", "flash", "custom", "colortemp"]),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Self.all, id: \.0) { name, values in
                HStack(spacing: 3) {
                    ForEach(values.prefix(7), id: \.self) { ModeGlyph(name: name, value: $0, size: 24) }
                }
                if values.count > 7 {
                    HStack(spacing: 3) {
                        ForEach(values.dropFirst(7), id: \.self) { ModeGlyph(name: name, value: $0, size: 24) }
                    }
                }
            }
        }
    }
}

@MainActor
func sidewaysRemote() -> CameraRemote {
    let remote = CameraRemote.preview(.ready)
    remote.sideways = true
    // The preview remotes share one defaults suite: don't leave the switch on for the next one.
    UserDefaults(suiteName: "TriggerKit.preview")?.removeObject(forKey: "TriggerKit.sideways")
    return remote
}

/// Pages at the 44 mm screen turned a quarter turn (crown on top): 224 × 184 pt.
struct SidewaysTiles: View {
    var body: some View {
        let size = CGSize(width: 224, height: 184)
        let exposure = ExposureControl.preview(.ready, settings: cameraSettings(kelvin: true), address: "192.168.1.50", reachable: true)
        return VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .top, spacing: 20) {
                WatchTile(label: "Photo", size: size) { TriggerScreen(remote: .preview(.ready, shotMode: .photo)) }
                WatchTile(label: "Timer", size: size) { TriggerScreen(remote: .preview(.ready, shotMode: .timer)) }
                WatchTile(label: "Recording", size: size) { TriggerScreen(remote: .preview(.ready, shotMode: .video, recordingFor: 75)) }
                WatchTile(label: "Lapse", size: size) { TriggerScreen(remote: .preview(.ready, shotMode: .interval, intervalTaken: 12)) }
            }
            HStack(alignment: .top, spacing: 20) {
                WatchTile(label: "ISO", size: size) { ExposureDialPage(exposure: exposure, name: .iso).padding(.top, 8) }
                WatchTile(label: "Kelvin", size: size) { ExposureDialPage(exposure: exposure, name: .colortemperature).padding(.top, 8) }
                WatchTile(label: "Colour", size: size) { ColorPage(exposure: exposure).padding(.top, 8) }
                WatchTile(label: "Not paired", size: size) { TriggerScreen(remote: .preview(.notPaired, cameraName: nil)) }
            }
            HStack(alignment: .top, spacing: 20) {
                WatchTile(label: "Modes", size: size) { ModesPage(exposure: exposure).padding(.top, 8) }
                WatchTile(label: "Focus · starting", size: size) {
                    FocusPage(focus: .preview(.starting), remote: sidewaysRemote(), exposure: exposure).padding(.top, 8)
                }
                WatchTile(label: "Modes (upright)") { ModesPage(exposure: exposure).padding(.top, 8) }
                WatchTile(label: "Glyphs") { GlyphSheet() }
                WatchTile(label: "Focus · starting (upright)") {
                    FocusPage(focus: .preview(.starting), remote: .preview(.ready), exposure: exposure).padding(.top, 8)
                }
            }
        }
    }
}

struct CaptureReview: View {
    private let size = CGSize(width: 205, height: 251)
    private let exposure = ExposureControl.preview(.ready, settings: cameraSettings(), reachable: true)

    private var remote: CameraRemote {
        let remote = CameraRemote.preview(.ready)
        remote.wifi = exposure
        return remote
    }

    private func viewfinder(_ state: FocusControl.State, pending: Bool = false, readOnly: Bool = false) -> some View {
        let frame = CGRect(x: 0.66, y: 0.42, width: 0.13, height: 0.18)
        let focus = FocusControl.preview(state, image: state == .live ? Self.testFrame() : nil,
                                         frames: state == .live ? [frame] : [],
                                         target: state == .live && pending ? CGPoint(x: 0.42, y: 0.36) : nil,
                                         readOnly: readOnly)
        return FocusPage(focus: focus, remote: remote, exposure: exposure, showCaptureBack: true)
    }

    private static func testFrame() -> CGImage? {
        // A 16:9 pattern with marks at all four edges, to reveal accidental cropping.
        guard let context = CGContext(data: nil, width: 320, height: 180, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(red: 0.16, green: 0.26, blue: 0.35, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 180))
        context.setFillColor(red: 0.46, green: 0.57, blue: 0.63, alpha: 1)
        context.fill(CGRect(x: 0, y: 148, width: 320, height: 32))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 32))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 180))
        context.fill(CGRect(x: 304, y: 0, width: 16, height: 180))
        return context.makeImage()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            WatchTile(label: "Capture", size: size) {
                NavigationStack {
                    TriggerScreen(remote: remote, exposure: exposure, focus: .preview(.starting))
                }
            }
            WatchTile(label: "Shot Setup", size: size) { ShotSetupScreen(remote: remote) }
            WatchTile(label: "AF pending", size: size) { viewfinder(.live, pending: true) }
            WatchTile(label: "AF point placed", size: size) { viewfinder(.live) }
            WatchTile(label: "Preview only", size: size) { viewfinder(.live, readOnly: true) }
            WatchTile(label: "Wi-Fi unavailable", size: size) {
                viewfinder(.failed("Camera not reachable over Wi-Fi."))
            }
        }
        .padding(22)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .background(.black)
    }
}

struct Sheet: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            SectionTitle(text: "Sideways, crown on top (44 mm)")
            SidewaysTiles()
            SectionTitle(text: "Colour page")
            FocusColorTiles()
            SectionTitle(text: "Exposure and Digital Crown editors")
            ExposureGrid(frames: exposureFrames())
            SectionTitle(text: "Time-lapse")
            FrameGrid(frames: programFrames())
            SectionTitle(text: "Self-timer")
            FrameGrid(frames: timerFrames())
            SectionTitle(text: "Quick launch")
            QuickLaunchTiles()
            SectionTitle(text: "App logo concepts (A is the icon)")
            HStack(alignment: .top, spacing: 20) {
                ForEach(LogoConcept.allCases) { LogoTile(concept: $0) }
            }
            SectionTitle(text: "Existing screens")
            FrameGrid(frames: screenFrames())
        }
        .padding(28)
        .background(Color(white: 0.06))
        .environment(\.colorScheme, .dark)
    }
}

/// Redraws an image without an alpha channel (app icons must be opaque).
func opaque(_ image: CGImage) -> CGImage? {
    guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return context.makeImage()
}

@MainActor
func write<V: View>(_ view: V, scale: CGFloat, opaque makeOpaque: Bool = false, to path: String) -> Bool {
    let renderer = ImageRenderer(content: view)
    renderer.scale = scale
    guard let rendered = renderer.cgImage, let image = makeOpaque ? opaque(rendered) : rendered else { return false }
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else { return false }
    do {
        try data.write(to: URL(fileURLWithPath: path))
        print("wrote \(path) (\(image.width)x\(image.height))")
        return true
    } catch {
        print("write failed: \(error.localizedDescription)")
        return false
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let ok: Bool
if args.first == "--icon" {
    guard args.count == 3, let concept = LogoConcept(rawValue: args[1]) else {
        print("usage: TriggerUIRender --icon <\(LogoConcept.allCases.map(\.rawValue).joined(separator: "|"))> <out.png>")
        exit(2)
    }
    // 1024 px, square and opaque: Xcode's single-size watchOS icon. watchOS masks it to a circle.
    ok = MainActor.assumeIsolated {
        write(AppLogo(concept).frame(width: 1024, height: 1024), scale: 1, opaque: true, to: args[2])
    }
} else if args.first == "--capture-review", args.count == 2 {
    ok = MainActor.assumeIsolated { write(CaptureReview(), scale: 2, to: args[1]) }
} else if let output = args.first {
    ok = MainActor.assumeIsolated { write(Sheet(), scale: 2, to: output) }
} else {
    print("usage: TriggerUIRender <output.png> | --icon <concept> <out.png>")
    exit(2)
}
exit(ok ? 0 : 1)
