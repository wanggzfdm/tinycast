import Foundation

struct CountdownItem: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        case running(endsAt: Date)
        case paused(remaining: TimeInterval)
    }

    let id: UUID
    let title: String?
    let totalDuration: TimeInterval
    let kind: CountdownDraft.Kind
    let state: State

    init(
        id: UUID = UUID(),
        title: String?,
        totalDuration: TimeInterval,
        kind: CountdownDraft.Kind,
        state: State
    ) {
        self.id = id
        self.title = title
        self.totalDuration = totalDuration
        self.kind = kind
        self.state = state
    }

    var isPaused: Bool {
        if case .paused = state { return true }
        return false
    }

    func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .running(let endsAt):
            return max(0, endsAt.timeIntervalSince(now))
        case .paused(let remaining):
            return max(0, remaining)
        }
    }

    func isFinished(at now: Date) -> Bool {
        !isPaused && remaining(at: now) <= 0
    }

    func progress(at now: Date) -> Double {
        guard totalDuration > 0 else { return 1 }
        let elapsed = totalDuration - remaining(at: now)
        return min(1, max(0, elapsed / totalDuration))
    }

    func paused(at now: Date) -> CountdownItem {
        guard !isPaused else { return self }
        return CountdownItem(
            id: id, title: title, totalDuration: totalDuration, kind: kind,
            state: .paused(remaining: remaining(at: now)))
    }

    func resumed(at now: Date) -> CountdownItem {
        guard case .paused(let remaining) = state else { return self }
        return CountdownItem(
            id: id, title: title, totalDuration: totalDuration, kind: kind,
            state: .running(endsAt: now.addingTimeInterval(max(0, remaining))))
    }

    func extended(by seconds: TimeInterval, at now: Date) -> CountdownItem {
        let newTotal = max(0, totalDuration + seconds)
        switch state {
        case .running(let endsAt):
            let newEnd = max(now, endsAt).addingTimeInterval(seconds)
            return CountdownItem(
                id: id, title: title, totalDuration: newTotal, kind: kind,
                state: .running(endsAt: newEnd))
        case .paused(let remaining):
            return CountdownItem(
                id: id, title: title, totalDuration: newTotal, kind: kind,
                state: .paused(remaining: max(0, remaining + seconds)))
        }
    }

    static func formatRemaining(_ seconds: TimeInterval) -> String {
        let total = Int(ceil(max(0, seconds)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }
}
