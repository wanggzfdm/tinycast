import AppKit
import Observation

@MainActor
@Observable
final class TimerCoordinator {
    private unowned let core: AppCore
    private(set) var active: CountdownItem?
    private(set) var now = Date()
    @ObservationIgnored private var ticker: Task<Void, Never>?

    init(core: AppCore) {
        self.core = core
    }

    var formattedRemaining: String {
        guard let active else { return "0:00" }
        return CountdownItem.formatRemaining(active.remaining(at: now))
    }

    func start(_ draft: CountdownDraft) {
        let startTime = Date()
        now = startTime
        active = CountdownItem(
            title: draft.title,
            totalDuration: draft.duration,
            kind: draft.kind,
            state: .running(endsAt: startTime.addingTimeInterval(draft.duration)))
        startTicker()
        let formatted = CountdownItem.formatRemaining(draft.duration)
        if let title = draft.title, !title.isEmpty {
            core.showMessage(String(localized: "Timer started: \(title) (\(formatted))"))
        } else {
            core.showMessage(String(localized: "Timer started (\(formatted))"))
        }
    }

    func startPomodoro() {
        start(
            CountdownDraft(
                duration: CountdownDraft.defaultPomodoroDuration, title: nil, kind: .pomodoro))
    }

    func startBreak() {
        start(
            CountdownDraft(
                duration: CountdownDraft.defaultBreakDuration, title: nil, kind: .pomodoroBreak))
    }

    func togglePause() {
        guard let active else { return }
        let current = Date()
        now = current
        if active.isPaused {
            self.active = active.resumed(at: current)
            startTicker()
        } else {
            stopTicker()
            self.active = active.paused(at: current)
        }
    }

    func extend(minutes: Int, fallbackTitle: String? = nil) {
        let seconds = TimeInterval(minutes * 60)
        let current = Date()
        now = current
        guard let active else {
            start(CountdownDraft(duration: seconds, title: fallbackTitle, kind: .countdown))
            return
        }
        self.active = active.extended(by: seconds, at: current)
        if !active.isPaused, ticker == nil {
            startTicker()
        }
    }

    func restart() {
        guard let active else { return }
        start(CountdownDraft(duration: active.totalDuration, title: active.title, kind: active.kind))
    }

    func restart(item: CountdownItem) {
        start(CountdownDraft(duration: item.totalDuration, title: item.title, kind: item.kind))
    }

    func cancel() {
        stopTicker()
        active = nil
    }

    private func startTicker() {
        stopTicker()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let current = self.active, !current.isPaused else { return }
                let timestamp = Date()
                self.now = timestamp
                if current.isFinished(at: timestamp) {
                    self.complete(current)
                    return
                }
                let remaining = current.remaining(at: timestamp)
                let delay = min(1.0, max(0.05, remaining))
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }

    private func complete(_ finished: CountdownItem) {
        stopTicker()
        active = nil
        NSSound(named: "Glass")?.play()
        core.showTimerDone(item: finished)
    }
}
