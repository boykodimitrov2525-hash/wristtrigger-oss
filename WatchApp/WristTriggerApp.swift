import SwiftUI
import TriggerKit
import TriggerUI

@main
struct WristTriggerApp: App {
    @StateObject private var remote = WristTriggerApp.makeRemote()
    @StateObject private var exposure: ExposureControl
    @StateObject private var focus: FocusControl
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TriggerView(remote: remote, exposure: exposure, focus: focus)
                .task {
                    guard Self.previewState == nil else { return }
                    remote.wifi = exposure  // shutter over Wi-Fi when the Bluetooth link is down
                    remote.start()
                    exposure.probe()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            guard Self.previewState == nil else { return }
            if phase == .active {
                remote.resume()
                if exposure.status == .loading { exposure.refreshIfStale() }
            } else {
                remote.suspend()
                exposure.interruptSettingWrites()
            }
        }
    }

    init() {
        let exposure = Self.makeExposure()
        _exposure = StateObject(wrappedValue: exposure)
        _focus = StateObject(wrappedValue: FocusControl(exposure: exposure))
    }

    /// Debug builds only: `WRIST_PREVIEW=photo|timer|lapse|video|recording|reconnecting|pair`
    /// shows that screen without Bluetooth (the Simulator has none).
    /// From a shell: `SIMCTL_CHILD_WRIST_PREVIEW=photo xcrun simctl launch <device> local.wristtrigger.watch`
    private static let previewState: String? = {
        #if DEBUG && targetEnvironment(simulator)
        return ProcessInfo.processInfo.environment["WRIST_PREVIEW"] ?? "photo"
        #elseif targetEnvironment(simulator)
        return "photo"
        #elseif DEBUG
        return ProcessInfo.processInfo.environment["WRIST_PREVIEW"]
        #else
        return nil
        #endif
    }()

    private static func makeRemote() -> CameraRemote {
        switch previewState {
        case "photo": return .preview(.ready, shotMode: .photo)
        case "timer": return .preview(.ready, shotMode: .timer)
        case "lapse": return .preview(.ready, shotMode: .interval, intervalTaken: 12)
        case "video": return .preview(.ready, shotMode: .video)
        case "recording": return .preview(.ready, shotMode: .video, recordingFor: 12)
        case "reconnecting": return .preview(.connecting)
        case "pair": return .preview(.notPaired, cameraName: nil)
        case nil: return CameraRemote(remoteName: "WristTrigger")
        default: return .preview(.ready, shotMode: .photo)
        }
    }

    private static func makeExposure() -> ExposureControl {
        previewState == nil ? ExposureControl() : .preview(.notSetUp, address: "")
    }
}
