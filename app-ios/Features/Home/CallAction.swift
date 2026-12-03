#if os(iOS)
import SwiftUI

struct CallAction: View {
    let title: String
    let symbol: String
    var active = false
    var color: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CallControlLabel(title: title) {
                CallControlIcon(symbol: symbol, active: active, color: color)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
        }
        .buttonStyle(CallControlStyle())
        .accessibilityLabel(Text(verbatim: title))
    }
}

struct CallActionMenu<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        CallControlLabel(title: "Mehr") {
            Menu(content: content) {
                CallControlIcon(symbol: "ellipsis")
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .frame(width: 52, height: 52)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Mehr")
        }
    }
}

private struct CallControlLabel<Control: View>: View {
    let title: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        VStack(spacing: 6) {
            control()
            Text(verbatim: title)
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: 84)
        .contentShape(.rect)
    }
}

private struct CallControlIcon: View {
    let symbol: String
    var active = false
    var color: Color?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(active && color == nil ? .black : .white)
            .frame(width: 52, height: 52)
            .background { if let color { Circle().fill(color) } else if active { Circle().fill(.white) } }
    }
}

private struct CallControlStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
    }
}
#endif
