import Foundation

@MainActor
@main
struct TimerTest {
    private static var failures = 0

    static func main() {
        let calendar = makeCalendar()
        let now = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 24, hour: 15, minute: 0, second: 0)
        )!

        testDurations(now: now, calendar: calendar)
        testClockTargets(now: now, calendar: calendar)
        testPomodoro(now: now, calendar: calendar)
        testRejections(now: now, calendar: calendar)
        testSessionLifecycle(now: now)
        testFormatting()

        if failures > 0 {
            print("timer-test: \(failures) failed")
            exit(1)
        }
        print("timer-test: all passed")
    }

    private static func makeCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private static func testDurations(now: Date, calendar: Calendar) {
        checkDraft("25m", duration: 1500, title: nil, kind: .countdown, now: now, calendar: calendar)
        checkDraft("25m 喝水", duration: 1500, title: "喝水", kind: .countdown, now: now, calendar: calendar)
        checkDraft("1h30m 开会", duration: 5400, title: "开会", kind: .countdown, now: now, calendar: calendar)
        checkDraft("1h 30m", duration: 5400, title: nil, kind: .countdown, now: now, calendar: calendar)
        checkDraft("45s", duration: 45, title: nil, kind: .countdown, now: now, calendar: calendar)
        checkDraft("1.5h", duration: 5400, title: nil, kind: .countdown, now: now, calendar: calendar)
        checkDraft("25分钟 专注", duration: 1500, title: "专注", kind: .countdown, now: now, calendar: calendar)
        checkDraft("1小时30分", duration: 5400, title: nil, kind: .countdown, now: now, calendar: calendar)
        checkDraft("30秒 泡面", duration: 30, title: "泡面", kind: .countdown, now: now, calendar: calendar)
        checkDraft("timer 10m", duration: 600, title: nil, kind: .countdown, now: now, calendar: calendar)
        checkDraft("倒计时 5分钟", duration: 300, title: nil, kind: .countdown, now: now, calendar: calendar)
    }

    private static func testClockTargets(now: Date, calendar: Calendar) {
        checkDraft("15:30 开会", duration: 1800, title: "开会", kind: .countdown, now: now, calendar: calendar)
        checkDraft("timer 15:30", duration: 1800, title: nil, kind: .countdown, now: now, calendar: calendar)
        checkDraft(
            "14:00 明天复盘",
            duration: 23 * 3600,
            title: "明天复盘",
            kind: .countdown,
            now: now,
            calendar: calendar)
    }

    private static func testPomodoro(now: Date, calendar: Calendar) {
        checkDraft("pomodoro", duration: 1500, title: nil, kind: .pomodoro, now: now, calendar: calendar)
        checkDraft("番茄", duration: 1500, title: nil, kind: .pomodoro, now: now, calendar: calendar)
        checkDraft("番茄 15m", duration: 900, title: nil, kind: .pomodoro, now: now, calendar: calendar)
        checkDraft("番茄 休息", duration: 300, title: nil, kind: .pomodoroBreak, now: now, calendar: calendar)
        checkDraft(
            "pomodoro break",
            duration: 300,
            title: nil,
            kind: .pomodoroBreak,
            now: now,
            calendar: calendar)
        checkDraft(
            "pomodoro break 10m",
            duration: 600,
            title: nil,
            kind: .pomodoroBreak,
            now: now,
            calendar: calendar)
    }

    private static func testRejections(now: Date, calendar: Calendar) {
        let rejected = [
            "",
            "   ",
            "/tmp/25m",
            "123",
            "15:30",
            "25m to ft",
            "1h in s",
            "0s",
            "25h",
            "99:99",
            "15ms",
            "pomodoros",
        ]
        for input in rejected {
            check("rejects \"\(input)\"", CountdownDraft.parse(input, now: now, calendar: calendar) == nil)
        }
    }

    private static func testSessionLifecycle(now: Date) {
        let item = CountdownItem(
            title: "Focus",
            totalDuration: 100,
            kind: .countdown,
            state: .running(endsAt: now.addingTimeInterval(100)))
        check("remaining at start", item.remaining(at: now) == 100)
        check("not finished at start", !item.isFinished(at: now))
        check("progress at 25s", abs(item.progress(at: now.addingTimeInterval(25)) - 0.25) < 0.001)

        let paused = item.paused(at: now.addingTimeInterval(40))
        check("paused flag set", paused.isPaused)
        check("paused remaining frozen", paused.remaining(at: now.addingTimeInterval(80)) == 60)
        check("paused item is never finished", !paused.isFinished(at: now.addingTimeInterval(200)))

        let resumed = paused.resumed(at: now.addingTimeInterval(80))
        check("resumed clears pause", !resumed.isPaused)
        check("resumed remaining at resume time", resumed.remaining(at: now.addingTimeInterval(80)) == 60)
        check("resumed finishes after 60s", resumed.isFinished(at: now.addingTimeInterval(140)))

        let extended = item.extended(by: 300, at: now.addingTimeInterval(20))
        check("extended total updated", extended.totalDuration == 400)
        check("extended remaining updated", extended.remaining(at: now.addingTimeInterval(20)) == 380)
    }

    private static func testFormatting() {
        check("0 formats as 0:00", CountdownItem.formatRemaining(0) == "0:00")
        check("1 formats as 0:01", CountdownItem.formatRemaining(1) == "0:01")
        check("0.2 rounds up to 0:01", CountdownItem.formatRemaining(0.2) == "0:01")
        check("1500 formats as 25:00", CountdownItem.formatRemaining(1500) == "25:00")
        check("3930 formats as 1:05:30", CountdownItem.formatRemaining(3930) == "1:05:30")
    }

    private static func checkDraft(
        _ input: String,
        duration: TimeInterval,
        title: String?,
        kind: CountdownDraft.Kind,
        now: Date,
        calendar: Calendar
    ) {
        let parsed = CountdownDraft.parse(input, now: now, calendar: calendar)
        let matches = parsed?.duration == duration && parsed?.title == title && parsed?.kind == kind
        check("parses \"\(input)\"", matches)
    }

    private static func check(_ name: String, _ condition: Bool) {
        if condition {
            print("ok   \(name)")
        } else {
            print("FAIL \(name)")
            failures += 1
        }
    }
}
