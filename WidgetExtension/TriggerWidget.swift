import SwiftUI
import TriggerUI
import WidgetKit

// Quick launch: a static complication and Smart Stack widget. Tapping it opens the app.
// The faces live in TriggerUI so the Mac render tool draws the same thing.

struct LaunchEntry: TimelineEntry {
    let date: Date
}

struct LaunchProvider: TimelineProvider {
    func placeholder(in context: Context) -> LaunchEntry { LaunchEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (LaunchEntry) -> Void) {
        completion(LaunchEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LaunchEntry>) -> Void) {
        completion(Timeline(entries: [LaunchEntry(date: .now)], policy: .never))
    }
}

struct LaunchView: View {
    @Environment(\.widgetFamily) private var family

    var body: some View {
        content.containerBackground(for: .widget) { Color.clear }
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .accessoryCircular:
            QuickLaunch.Circular().widgetAccentable()
        case .accessoryCorner:
            ShutterMark(lineFraction: 0.14)
                .widgetAccentable()
                .widgetLabel("Trigger")
        case .accessoryRectangular:
            QuickLaunch.Rectangular()
        default:
            Label("Trigger", systemImage: "camera.aperture")
        }
    }
}

@main
struct TriggerLaunchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TriggerLaunch", provider: LaunchProvider()) { _ in
            LaunchView()
        }
        .configurationDisplayName("Trigger")
        .description("Opens the camera remote.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}
