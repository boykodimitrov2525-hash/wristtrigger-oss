import Foundation

/// The Bluetooth LE protocol of Canon's BR-E1 wireless remote.
///
/// Canon does not publish it. The UUIDs and the photo and focus bytes match in
/// three independent reverse-engineering projects:
/// - furble (gkoh/furble, `CanonEOSRemote`): lists the EOS R6 Mark II, RP and M6 as
///   confirmed, without saying which of its two Canon protocols each used; an R6 Mark II
///   tester reported this remote protocol working in furble PR #172
/// - ESP32-Canon-BLE-Remote (asteppke): tested on the EOS M50
/// - cannon-bluetooth-remote (ids1024): EOS Rebel T7i
/// Tested 2026-11-29 with this code (Mac probe) on an EOS R6 Mark III: pairing,
/// shutter, half press, held burst, 2 s delay and movie start/stop all work.
/// Canon lists BR-E1 support for the Mark III from firmware 1.1.0.
///
/// Flow: the camera shows Connect to Wireless Remote and advertises
/// `serviceUUID`. The remote connects, writes `0x03 + its name` to the identify
/// characteristic, then writes one byte to the control characteristic for each
/// button press and one for each release. This code identifies on every
/// connection, as furble does (asteppke identifies only when pairing).
/// furble also forces an encrypted link first. CoreBluetooth cannot force
/// that; it bonds only if the camera asks.
public enum CanonRemoteProtocol {
    public static let serviceUUID = "00050000-0000-1000-0000-d8492fffa821"
    public static let identifyCharacteristicUUID = "00050002-0000-1000-0000-d8492fffa821"
    public static let controlCharacteristicUUID = "00050003-0000-1000-0000-d8492fffa821"

    static let identifyPrefix: UInt8 = 0x03

    /// The camera shows this name in its remote settings. The real limit is not
    /// documented; furble sends about 11 characters, so names are kept short.
    public static let maxNameLength = 16

    /// Button bits of a control byte.
    public enum Button: UInt8, Sendable {
        case release = 0x80   // full shutter press
        case focus = 0x40     // half press (autofocus)
        case tele = 0x20      // power zoom in (power zoom lenses only)
        case wide = 0x10      // power zoom out
    }

    /// Mode bits of a control byte. They match the BR-E1's mode switch.
    /// furble uses only `.immediate` (R6 Mark II). `.delay` and `.movie` come from
    /// ids1024; both worked on the R6 Mark III in the 2026-11-29 test: the delay
    /// shot fired about 2 s after the release, and movie presses started and
    /// stopped recording with the camera in movie mode and Remote control on.
    public enum Mode: UInt8, Sendable {
        case immediate = 0x0C
        case delay = 0x04     // shot about 2 s after the release (seen on the R6 Mark III)
        case movie = 0x08     // each full press starts or stops recording
    }

    public static func pressByte(_ button: Button, mode: Mode) -> UInt8 {
        button.rawValue | mode.rawValue
    }

    /// Releasing every button sends the mode bits alone.
    public static func releaseByte(mode: Mode) -> UInt8 {
        mode.rawValue
    }

    /// `0x03` followed by the remote's name: printable ASCII only, cut to `maxNameLength`.
    public static func identifyPayload(name: String) -> Data {
        var payload = Data([identifyPrefix])
        payload.append(contentsOf: sanitizedName(name).utf8)
        return payload
    }

    static func sanitizedName(_ name: String) -> String {
        let ascii = name.unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7F }
        let cleaned = String(String.UnicodeScalarView(ascii)).trimmingCharacters(in: .whitespaces)
        let fallback = cleaned.isEmpty ? "WristTrigger" : cleaned
        return String(fallback.prefix(maxNameLength))
    }
}

/// What a full shutter press does. The app keeps one of these selected.
public enum ShotMode: String, CaseIterable, Sendable {
    case photo
    case timer
    /// Time-lapse: a series of shots at a fixed interval.
    case interval
    case video

    public var protocolMode: CanonRemoteProtocol.Mode {
        switch self {
        case .photo, .interval: return .immediate
        case .timer: return .delay
        case .video: return .movie
        }
    }

    public var title: String {
        switch self {
        case .photo: return "Photo"
        case .timer: return "Timer"
        case .interval: return "Lapse"
        case .video: return "Video"
        }
    }
}
