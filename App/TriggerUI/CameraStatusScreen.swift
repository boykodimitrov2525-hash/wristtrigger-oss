import SwiftUI
import TriggerKit

struct CameraStatusScreen: View {
    @ObservedObject var remote: CameraRemote
    @ObservedObject var exposure: ExposureControl
    @ViewState private var shotsLeft: Int?
    @ViewState private var isChecking = true
    @ViewState private var refresh = UUID()

    private var connection: String {
        if exposure.reachable || remote.bluetoothReady { return "Online" }
        return isChecking ? "Checking…" : "Offline"
    }

    private var battery: String? {
        guard exposure.reachable, let minimum = exposure.batteryLevels.min() else { return nil }
        return minimum.formatted() + "%"
    }

    var body: some View {
        AtlasScreen(title: "Camera Status") {
            WatchScroll {
                VStack(spacing: 7) {
                    AtlasRows {
                        AtlasRowLabel(title: "Connection", value: connection, showsChevron: false)
                        Divider()
                        AtlasRowLabel(title: "Battery", value: battery ?? "—", showsChevron: false)
                        Divider()
                        AtlasRowLabel(title: "Shots left",
                                      value: exposure.reachable ? shotsLeft?.formatted() ?? "—" : "—",
                                      showsChevron: false)
                    }
                    Button {
                        refresh = UUID()
                    } label: { CapturePill("Refresh", subdued: true) }
                        .buttonStyle(.plain)
                        .disabled(isChecking)
                }
            }
        }
        .task(id: Read(connectionID: exposure.connectionID, request: refresh)) {
            isChecking = true
            shotsLeft = nil
            let count = await exposure.readCameraStatus()
            guard !Task.isCancelled else { return }
            shotsLeft = count
            isChecking = false
        }
    }

    private struct Read: Equatable {
        let connectionID: UUID
        let request: UUID
    }
}
