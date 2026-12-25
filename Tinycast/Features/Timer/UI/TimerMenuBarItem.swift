import SwiftUI

struct TimerMenuBarLabel: View {
    private var coordinator: TimerCoordinator { AppCore.shared.timerCoordinator }

    var body: some View {
        if let active = coordinator.active {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: active.isPaused ? "pause.circle" : "timer")
                Text(verbatim: coordinator.formattedRemaining)
                    .monospacedDigit()
            }
            .accessibilityLabel(
                Text(verbatim: "\(active.title ?? String(localized: "Timer")): \(coordinator.formattedRemaining)"))
        }
    }
}

struct TimerMenuBarMenu: View {
    private var coordinator: TimerCoordinator { AppCore.shared.timerCoordinator }

    var body: some View {
        if let active = coordinator.active {
            Section {
                Text(verbatim: headerText(for: active))
            }
            Section {
                Button(active.isPaused ? "Resume" : "Pause") {
                    coordinator.togglePause()
                }
                Button("+5 min") {
                    coordinator.extend(minutes: 5)
                }
                Button("Restart") {
                    coordinator.restart()
                }
                if active.kind == .pomodoro {
                    Button("5m Break") {
                        coordinator.startBreak()
                    }
                }
            }
            Divider()
            Button("Cancel Timer", role: .destructive) {
                coordinator.cancel()
            }
        }
    }

    private func headerText(for item: CountdownItem) -> String {
        let heading = item.title ?? defaultTitle(for: item.kind)
        return "\(heading) · \(coordinator.formattedRemaining)"
    }

    private func defaultTitle(for kind: CountdownDraft.Kind) -> String {
        switch kind {
        case .countdown: return String(localized: "Timer")
        case .pomodoro: return String(localized: "Pomodoro")
        case .pomodoroBreak: return String(localized: "Break")
        }
    }
}
