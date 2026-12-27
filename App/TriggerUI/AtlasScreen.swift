import SwiftUI
#if os(watchOS)
import WatchKit

/// Compact displays have less room for the four mode rows. Larger displays
/// place the clock farther down, directly above the reconnect button.
@MainActor
var watchHeaderTopInset: CGFloat {
    WKInterfaceDevice.current().screenBounds.height <= 200 ? 22 : 36
}
#endif

/// A compact header below the system clock. Menus can scroll with large text.
struct AtlasScreen<Trailing: View, Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sideways) private var sideways
    let title: String
    var showsBack = true
    @ViewBuilder let trailing: Trailing
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                if showsBack {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.cyan)
                            .frame(width: 23, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Back")
                }

                Text(title)
                    .font(.footnote.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                trailing
            }
            .frame(height: 30)

            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 9)
        .padding(.bottom, 8)
        #if os(watchOS)
        .padding(.top, sideways ? 0 : watchHeaderTopInset)
        .ignoresSafeArea(.container, edges: .all)
        #endif
        // The root pager rotates as a unit. Only rotate separate destinations here.
        .modifier(Sideways(on: sideways && showsBack))
        .navigationBarBackButtonHidden(true)
    }
}

extension AtlasScreen where Trailing == EmptyView {
    init(title: String, showsBack: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(title: title, showsBack: showsBack, trailing: { EmptyView() }, content: content)
    }
}

struct AtlasRowLabel: View {
    let title: String
    var value: String? = nil
    var selected = false
    var showsChevron = true

    var body: some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 3)
            if let value { Text(value).monospacedDigit().foregroundStyle(.secondary) }
            if selected { Image(systemName: "checkmark").foregroundStyle(.green) }
            if showsChevron {
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .frame(minHeight: 34)
        .contentShape(Rectangle())
    }
}

struct AtlasRows<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .buttonStyle(.plain)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
    }
}

// Use the SwiftUI property wrapper explicitly. Some Command Line Tools releases
// ship the State macro declaration without its expansion plugin.
typealias ViewState<Value> = SwiftUI.State<Value>
