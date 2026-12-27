import SwiftUI
import TriggerKit

@main
struct CameraDemo {
    @MainActor static func main() async {
        switch Array(CommandLine.arguments.dropFirst()) {
        case []:
            DemoApp.main()
        case ["--check"]:
            do { try await checkCamera() }
            catch {
                print("Demo failed: \(error)")
                exit(1)
            }
        default:
            print("Usage: CameraDemo [--check]")
            exit(2)
        }
    }

    private static func checkCamera() async throws {
        let camera = SimulatedCamera.makeClient()
        func check(_ passed: Bool, _ message: String) throws {
            guard passed else { throw CCAPIError.badResponse(message) }
            print(message)
        }
        print("TriggerKit / Simulated camera / Offline")
        let original = try await camera.setting(.iso)
        let capacity = try await camera.recordableShots()
        try check(original.value == "100" && capacity == 12, "ISO 100 · 12 shots left")
        try await camera.set(.iso, to: "400")
        try check(try await camera.setting(.iso).value == "400", "ISO 400 confirmed by readback")
        try await camera.shoot(af: true, notAfter: Date().addingTimeInterval(2))
        try check(try await camera.recordableShots() == 11, "Shutter accepted · 11 shots left")
        SimulatedCamera.rejectNextShot()
        do {
            try await camera.shoot(af: true)
            throw CCAPIError.badResponse("Expected a busy response")
        } catch CCAPIError.http(status: 503, message: "Device busy") {}
        try check(try await camera.recordableShots() == 11, "Busy · no retry · 11 shots left")
        do {
            try await camera.shoot(af: true, notAfter: .distantPast)
            throw CCAPIError.badResponse("Expected an expired command")
        } catch is CancellationError {}
        try check(SimulatedCamera.shutterRequests == 2, "Expired shot blocked before dispatch")
    }
}

private struct DemoApp: App {
    var body: some Scene {
        Window("WristTrigger · TriggerKit", id: "remote") {
            RemoteView()
                .preferredColorScheme(.dark)
                .onAppear {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
        }
        .windowResizability(.contentSize)
    }
}

private struct RemoteView: View {
    @State private var camera = SimulatedCamera.makeClient()
    @State private var iso: CCAPISetting?
    @State private var left: Int?
    @State private var sending = false
    @State private var simulateBusy = false
    @State private var message = "Reading camera settings…"
    private let accent = Color(red: 0.99, green: 0.69, blue: 0.25)

    var body: some View {
        VStack(spacing: 22) {
            HStack {
                Label("TriggerKit", systemImage: "camera.aperture").font(.title2.bold())
                Spacer()
                Text("OFFLINE SIMULATOR").font(.caption.bold()).tracking(1).foregroundStyle(accent)
            }
            VStack(spacing: 14) {
                HStack {
                    Text("ISO \(iso?.value ?? "—")")
                    Spacer()
                    Label(left.map { "\($0) left" } ?? "—", systemImage: "sdcard")
                }
                .font(.system(.title2, design: .monospaced).weight(.medium))
                HStack(spacing: 5) {
                    ForEach(0..<12, id: \.self) { slot in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(slot < 12 - (left ?? 12) ? accent : Color.white.opacity(0.18))
                            .frame(height: 8)
                    }
                }
                .accessibilityHidden(true)
                Text(message).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(18).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))

            HStack {
                ForEach(iso?.ability ?? [], id: \.self) { value in
                    Button(value) { send(.iso(value)) }
                        .buttonStyle(.borderedProminent)
                        .tint(iso?.value == value ? accent : Color.gray.opacity(0.3))
                        .foregroundStyle(iso?.value == value ? Color.black : Color.white)
                        .accessibilityLabel("ISO \(value)")
                }
            }
            .frame(height: 28).disabled(sending)
            Button { send(.shot) } label: {
                Circle().fill(.white).padding(6)
                    .overlay(Circle().strokeBorder(.white, lineWidth: 2))
                    .frame(width: 76, height: 76)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Take simulated photo")
            .disabled(sending || (left ?? 0) <= 0)
            .keyboardShortcut(.space, modifiers: [])
            Toggle("Simulate a busy camera on the next shot", isOn: $simulateBusy)
                .disabled(sending || (left ?? 0) <= 0)
            Text("No camera connected. No files written. Relaunch to reset.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(26).frame(width: 428)
        .task { send(.read) }
    }

    enum Command { case read, iso(String), shot }

    private func send(_ command: Command) {
        guard !sending else { return }
        sending = true
        let expires = Date().addingTimeInterval(2)
        Task { @MainActor in
            defer { sending = false }
            do {
                switch command {
                case .read:
                    iso = try await camera.setting(.iso)
                    left = try await camera.recordableShots()
                    message = "Choose ISO, then click the shutter or press Space."
                case .iso(let value):
                    try await camera.set(.iso, to: value)
                    iso = try await camera.setting(.iso)
                    message = iso?.value == value ? "ISO \(value) confirmed by readback." : "Check ISO."
                case .shot:
                    if simulateBusy {
                        SimulatedCamera.rejectNextShot()
                        simulateBusy = false
                    }
                    try await camera.shoot(af: true, notAfter: expires)
                    left = try await camera.recordableShots()
                    message = left == 0 ? "Card full. Relaunch to reset." : "Simulated shot accepted."
                }
            } catch CCAPIError.http(status: 503, message: "Device busy") {
                message = "Camera busy. No retry. Press again when ready."
            } catch {
                message = "Command failed. No automatic retry."
            }
        }
    }
}
