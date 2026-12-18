import SwiftUI

/// Today's practice time, for the top-right of the navigation bar.
/// The bar itself draws the capsule behind it.
struct SessionTimerBadge: View {
    let timer: SessionTimer

    var body: some View {
        // Re-evaluates every second; paused timers simply keep showing the same value.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let text = SessionTimer.format(timer.elapsed(at: context.date))
            // HStack + fixedSize: the toolbar gave a Label too little width and wrapped the digits.
            HStack(spacing: 4) {
                Image(systemName: "timer")
                Text(text)
                    .lineLimit(1)
            }
            .font(.footnote.monospacedDigit().weight(.medium))
            .foregroundStyle(timer.isRunning ? .primary : .secondary)
            .fixedSize()
            .padding(.horizontal, 2)
            .accessibilityElement(children: .ignore)
                .accessibilityLabel("Übungszeit heute")
                .accessibilityValue(text)
        }
    }
}

extension EnvironmentValues {
    /// nil in previews and tests.
    @Entry var sessionTimer: SessionTimer? = nil
}

/// Puts the session timer at the top-right of the navigation bar. Add it to each screen's toolbar.
struct SessionTimerToolbar: ToolbarContent {
    @Environment(\.sessionTimer) private var timer

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let timer {
                SessionTimerBadge(timer: timer)
            }
        }
    }
}

#Preview {
    SessionTimerBadge(timer: SessionTimer())
}

#Preview("In der Navigationsleiste") {
    NavigationStack {
        Color.clear
            .navigationTitle("Arbeit und Beruf")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { SessionTimerToolbar() }
    }
    .environment(\.sessionTimer, SessionTimer())
}
