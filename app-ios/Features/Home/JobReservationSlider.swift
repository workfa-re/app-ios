import SwiftUI

struct JobReservationSlider: View {
    let isValid: Bool
    let sending: Bool
    let confirmed: Bool
    let confirm: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.layoutDirection) private var direction
    @ScaledMetric(relativeTo: .body) private var scaledHeight: CGFloat = 62
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.32, bounce: 0.12)))
    private var translation: CGFloat = 0

    private var available: Bool { isValid && !sending && !confirmed }
    private var height: CGFloat { min(max(60, scaledHeight), 88) }
    private var sign: CGFloat { direction == .rightToLeft ? -1 : 1 }

    var body: some View {
        GeometryReader { proxy in
            let diameter = height - 8
            let travel = max(1, proxy.size.width - height)
            let progress = sending || confirmed ? 1 : min(1, max(0, translation / travel))
            ZStack(alignment: .leading) {
                Capsule().fill(JobBridgeTheme.fieldSurface)
                Capsule()
                    .fill(JobBridgeTheme.accent.opacity(reduceTransparency ? 0.18 : 0.11))
                    .opacity(0.35 + progress * 0.65)
                Text(confirmed ? "Bewerbung gesendet" : sending ? "Wird gesendet …" : "Zum Bewerben schieben")
                    .font(.body.weight(.medium))
                    .foregroundStyle(confirmed ? .primary : .secondary)
                    .padding(.leading, sending || confirmed ? 6 : diameter)
                    .padding(.trailing, sending || confirmed ? diameter : 6)
                    .frame(maxWidth: .infinity)
                    .opacity(sending || confirmed ? 1 : max(0, 1 - progress * 1.8))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)

                ZStack {
                    if sending && !confirmed {
                        ProgressView().tint(JobBridgeTheme.accent)
                    } else {
                        Image(systemName: confirmed ? "checkmark" : "arrow.forward")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(confirmed ? .green : JobBridgeTheme.accent)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(width: diameter, height: diameter)
                .background { if reduceTransparency { Circle().fill(.background) } }
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("applicationSlide"))
                    .updating($translation) { value, distance, _ in
                        if available { distance = sign * value.translation.width }
                    }
                    .onEnded { value in
                        guard available, sign * value.translation.width >= travel * 0.93,
                              abs(value.translation.height) < height else { return }
                        confirm()
                    })
                .padding(.leading, 4)
                .offset(x: sign * travel * progress)
            }
            .opacity(available || sending || confirmed ? 1 : 0.55)
            .sensoryFeedback(.selection, trigger: progress >= 0.93) { _, crossed in crossed && available }
        }
        .frame(height: height)
        .coordinateSpace(name: "applicationSlide")
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: confirmed)
        .transaction { if reduceMotion { $0.animation = nil } }
        .accessibilityRepresentation {
            Button("Bewerben und reservieren", action: confirm)
                .disabled(!available)
                .accessibilityValue(confirmed ? "Gesendet" : sending ? "Wird gesendet" : "")
                .accessibilityHint("Bestätigt die Bewerbung für diesen Job.")
                .accessibilityIdentifier("job.application.submit")
        }
        .sensoryFeedback(.success, trigger: confirmed) { _, success in success }
    }
}
