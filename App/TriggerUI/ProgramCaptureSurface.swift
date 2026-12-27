import SwiftUI
import TriggerKit

/// The selected program has its own ready, active, and recovery states.
/// Only the prominent command invokes the remote. Setup and navigation never fire it.
struct ProgramCaptureSurface: View {
    @ObservedObject var remote: CameraRemote

    var body: some View {
        VStack(spacing: 5) {
            HStack(spacing: 4) {
                if remote.canSelectMode {
                    Button {
                        remote.selectMode(.photo)
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.cyan)
                            .frame(width: 23, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back to Capture")
                }
                Text(remote.shotMode.title)
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !remote.captureReady && !remote.programRunning && !remote.videoCommandPending {
                    CameraReconnectButton(remote: remote)
                }
            }
            .frame(height: 34)
            Spacer(minLength: 0)
            details
            Spacer(minLength: 0)
            actions
        }
        .padding(.horizontal, 12)
        #if os(watchOS)
        .padding(.top, remote.sideways ? 2 : watchHeaderTopInset)
        .padding(.bottom, 10)
        .ignoresSafeArea(.container, edges: .all)
        #endif
    }

    private var title: String {
        switch remote.shotMode {
        case .interval: return "Time-lapse"
        default: return remote.shotMode.title
        }
    }

    @ViewBuilder private var details: some View {
        if remote.videoCommandPending {
            message(remote.videoCommandIsStarting ? "Starting…" : "Stopping…", "Waiting for camera response.")
        } else if remote.shotMode == .video, remote.needsRecordingCheck {
            message("Check camera", remote.recordingFailure ?? "Verify whether the camera is recording.")
        } else if let since = remote.recordingSince {
            VStack(spacing: 3) {
                Text("Start sent").font(.headline.weight(.bold))
                Text(since, style: .timer).font(.title2.monospacedDigit())
            }
        } else if let countdown = remote.countdown {
            VStack(spacing: 4) {
                TimelineView(.periodic(from: .now, by: 0.25)) { context in
                    timerNumber(max(0, Int(ceil(countdown.end.timeIntervalSince(context.date)))))
                }
                switch countdown.phase {
                case .watch: Text("Keep Trigger active").font(.caption2)
                case .camera: Text(remote.statusMessage == "Shutter command sent" ? "Shutter command sent" : "Camera handoff").font(.caption2)
                }
            }
        } else if let run = remote.intervalRun {
            VStack(spacing: 4) {
                Text("\(run.taken) / \(run.total) sent").font(.title2.monospacedDigit().weight(.semibold))
                HStack(spacing: 4) {
                    Text("\(run.missed) missed")
                    if run.unconfirmed > 0 { Text("· \(run.unconfirmed) unconfirmed") }
                }
                .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                if let next = run.nextShot {
                    Text(timerInterval: next.addingTimeInterval(-run.interval)...next, countsDown: true)
                        .font(.caption2.monospacedDigit())
                        .accessibilityLabel("Time to next shot")
                }
            }
        } else if let run = remote.lastIntervalRun {
            message(remote.statusMessage ?? "Time-lapse ended", result(run))
        } else if let status = remote.statusMessage, showsResult {
            message(remote.shotMode == .timer && status == "Shutter command sent" ? "Timer ended" : title, status)
        } else if !remote.captureReady {
            message("Disconnected", "Tap the reconnect arrow.")
        } else {
            switch remote.shotMode {
            case .video: message("Ready to record", "Switch the camera to Movie mode.")
            case .timer:
                VStack(spacing: 0) {
                    timerNumber(remote.timerSeconds)
                    Text("Keep Trigger active").font(.caption2)
                }
            case .interval: message("\(remote.intervalShots) shots", "Every \(ShotTime.text(remote.intervalSeconds)). Keep Trigger active.")
            case .photo: EmptyView()
            }
        }
    }

    private func timerNumber(_ seconds: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(seconds.formatted())
                .font(.system(size: 66, weight: .semibold).monospacedDigit())
                .minimumScaleFactor(0.55)
                .lineLimit(1)
            Text("s").font(.footnote.weight(.semibold))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(seconds) seconds")
    }

    private func result(_ run: IntervalRun) -> String {
        let summary = "\(run.taken) sent · \(run.missed) missed"
        return run.unconfirmed == 0 ? summary : summary + " · \(run.unconfirmed) unconfirmed"
    }

    private func message(_ heading: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(heading).font(.title3.weight(.bold)).lineLimit(2).minimumScaleFactor(0.75)
            Text(detail).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var showsResult: Bool {
        guard !remote.programRunning else { return false }
        if remote.lastIntervalRun != nil { return true }
        guard let status = remote.statusMessage else { return false }
        switch remote.shotMode {
        case .timer: return status.contains("Timer") || status == "Shutter command sent"
        case .video: return status == "Stop command sent"
        default: return false
        }
    }

    @ViewBuilder private var actions: some View {
        if remote.videoCommandPending || remote.countdown?.phase == .camera {
            CapturePill(remote.videoCommandPending ? "Please wait" : "Cancel unavailable", subdued: true)
                .disabled(true)
        } else if remote.shotMode == .video, remote.needsRecordingCheck {
            NavigationLink {
                RecordingCheckScreen(remote: remote)
            } label: { CapturePill("Check recording", prominent: true) }
                .buttonStyle(.plain)
        } else if showsResult {
            Button { remote.acknowledgeProgramResult() } label: {
                CapturePill(remote.shotMode == .timer ? "Back to timer" : "Done", prominent: true)
            }
                .buttonStyle(.plain)
        } else {
            Button(action: remote.shutterTapped) {
                CapturePill(command, prominent: true,
                            accent: remote.shotMode == .video ? .red : nil)
            }
                .buttonStyle(.plain)
                .disabled(!remote.captureReady && remote.countdown == nil && remote.intervalRun == nil)
        }
    }

    private var command: String {
        switch remote.shotMode {
        case .video: return remote.recordingSince == nil ? "Record" : "Stop"
        case .timer: return remote.countdown == nil ? "Start timer" : "Cancel timer"
        case .interval: return remote.intervalRun == nil ? "Start lapse" : "Stop lapse"
        case .photo: return "Take photo"
        }
    }
}
