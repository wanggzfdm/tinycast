import Foundation

struct CountdownDraft: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case countdown
        case pomodoro
        case pomodoroBreak
    }

    let duration: TimeInterval
    let title: String?
    let kind: Kind

    static let defaultPomodoroDuration: TimeInterval = 25 * 60
    static let defaultBreakDuration: TimeInterval = 5 * 60
    static let maxDuration: TimeInterval = 24 * 3600

    private static let pomodoroPrefixes = ["pomodoro", "番茄钟", "番茄"]
    private static let explicitPrefixes = ["countdown", "timer", "倒计时", "计时"]
    private static let breakKeywords = ["break", "休息"]

    private static let unitTable: [(suffix: String, seconds: TimeInterval, isASCII: Bool)] = [
        ("hours", 3600, true), ("hour", 3600, true), ("hrs", 3600, true),
        ("hr", 3600, true), ("h", 3600, true), ("小时", 3600, false), ("时", 3600, false),
        ("minutes", 60, true), ("minute", 60, true), ("mins", 60, true),
        ("min", 60, true), ("m", 60, true), ("分钟", 60, false), ("分", 60, false),
        ("seconds", 1, true), ("second", 1, true), ("secs", 1, true),
        ("sec", 1, true), ("s", 1, true), ("秒钟", 1, false), ("秒", 1, false),
    ]

    static func parse(
        _ input: String, now: Date, calendar: Calendar = .current
    ) -> CountdownDraft? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("/") else { return nil }

        if let pomodoro = parsePomodoro(trimmed) {
            return pomodoro
        }

        let (body, hasExplicitPrefix) = stripExplicitPrefix(trimmed)

        if let clock = parseClockTarget(
            body, hasExplicitPrefix: hasExplicitPrefix, now: now, calendar: calendar
        ) {
            return clock
        }

        return parseDurationDraft(body, kind: .countdown)
    }

    private static func parsePomodoro(_ text: String) -> CountdownDraft? {
        let lower = text.lowercased()
        for prefix in pomodoroPrefixes {
            guard lower.hasPrefix(prefix) else { continue }
            let afterPrefixIndex = text.index(text.startIndex, offsetBy: prefix.count)
            if prefix.isASCIIOnly, afterPrefixIndex < text.endIndex,
                text[afterPrefixIndex].isASCII, text[afterPrefixIndex].isLetter
            {
                continue
            }
            let rest = text[afterPrefixIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
            if rest.isEmpty {
                return CountdownDraft(
                    duration: defaultPomodoroDuration, title: nil, kind: .pomodoro)
            }
            if let breakDraft = parseBreakRest(rest) {
                return breakDraft
            }
            if let durationDraft = parseDurationDraft(rest, kind: .pomodoro) {
                return durationDraft
            }
            return CountdownDraft(duration: defaultPomodoroDuration, title: rest, kind: .pomodoro)
        }
        return nil
    }

    private static func parseBreakRest(_ rest: String) -> CountdownDraft? {
        let lower = rest.lowercased()
        for keyword in breakKeywords {
            guard lower.hasPrefix(keyword) else { continue }
            let afterIndex = rest.index(rest.startIndex, offsetBy: keyword.count)
            if keyword.isASCIIOnly, afterIndex < rest.endIndex,
                rest[afterIndex].isASCII, rest[afterIndex].isLetter
            {
                continue
            }
            let trailing = rest[afterIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
            if trailing.isEmpty {
                return CountdownDraft(
                    duration: defaultBreakDuration, title: nil, kind: .pomodoroBreak)
            }
            if let durationDraft = parseDurationDraft(trailing, kind: .pomodoroBreak) {
                return durationDraft
            }
            return CountdownDraft(
                duration: defaultBreakDuration, title: trailing, kind: .pomodoroBreak)
        }
        return nil
    }

    private static func stripExplicitPrefix(_ text: String) -> (String, Bool) {
        let lower = text.lowercased()
        for prefix in explicitPrefixes {
            guard lower.hasPrefix(prefix) else { continue }
            let afterIndex = text.index(text.startIndex, offsetBy: prefix.count)
            guard afterIndex < text.endIndex, text[afterIndex].isWhitespace else { continue }
            let rest = text[afterIndex...].trimmingCharacters(in: .whitespacesAndNewlines)
            return (rest, true)
        }
        return (text, false)
    }

    private static func parseClockTarget(
        _ text: String, hasExplicitPrefix: Bool, now: Date, calendar: Calendar
    ) -> CountdownDraft? {
        let pattern = #"^(\d{1,2})[:：](\d{2})(?:\s+(.*))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)),
            let hourRange = Range(match.range(at: 1), in: text),
            let minuteRange = Range(match.range(at: 2), in: text),
            let hour = Int(text[hourRange]), (0...23).contains(hour),
            let minute = Int(text[minuteRange]), (0...59).contains(minute)
        else { return nil }

        let title: String?
        if let titleRange = Range(match.range(at: 3), in: text) {
            let trimmed = text[titleRange].trimmingCharacters(in: .whitespacesAndNewlines)
            title = trimmed.isEmpty ? nil : trimmed
        } else {
            title = nil
        }
        guard hasExplicitPrefix || title != nil else { return nil }

        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = hour
        components.minute = minute
        components.second = 0
        guard var target = calendar.date(from: components) else { return nil }
        if target <= now {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: target) else {
                return nil
            }
            target = nextDay
        }
        let duration = target.timeIntervalSince(now)
        guard duration >= 1, duration <= maxDuration else { return nil }
        return CountdownDraft(duration: duration, title: title, kind: .countdown)
    }

    private static func parseDurationDraft(_ text: String, kind: Kind) -> CountdownDraft? {
        var cursor = text.startIndex
        var totalSeconds: TimeInterval = 0
        var matchedAny = false

        while cursor < text.endIndex {
            let sliceStart = cursor
            var probe = cursor
            if matchedAny {
                while probe < text.endIndex && text[probe].isWhitespace {
                    probe = text.index(after: probe)
                }
            }
            guard let (seconds, nextIndex) = consumeDurationToken(in: text, from: probe) else {
                cursor = sliceStart
                break
            }
            totalSeconds += seconds
            cursor = nextIndex
            matchedAny = true
        }

        guard matchedAny, totalSeconds >= 1, totalSeconds <= maxDuration else { return nil }
        let remainder = text[cursor...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !looksLikeCalculatorExpression(remainder) else { return nil }
        return CountdownDraft(
            duration: totalSeconds,
            title: remainder.isEmpty ? nil : remainder,
            kind: kind)
    }

    private static func consumeDurationToken(
        in text: String, from start: String.Index
    ) -> (TimeInterval, String.Index)? {
        guard start < text.endIndex, text[start].isASCII, text[start].isNumber else { return nil }
        var index = start
        var seenDot = false
        while index < text.endIndex {
            let char = text[index]
            if char.isASCII && char.isNumber {
                index = text.index(after: index)
            } else if char == "." && !seenDot {
                seenDot = true
                index = text.index(after: index)
            } else {
                break
            }
        }
        let numberText = String(text[start..<index])
        guard !numberText.hasSuffix("."), let value = Double(numberText), value > 0 else {
            return nil
        }

        while index < text.endIndex && text[index].isWhitespace {
            index = text.index(after: index)
        }
        let tail = text[index...].lowercased()
        for entry in unitTable where tail.hasPrefix(entry.suffix) {
            let afterUnit = text.index(index, offsetBy: entry.suffix.count)
            // Keep ASCII units from biting off the start of words like "15ms" or "25meters".
            if entry.isASCII, afterUnit < text.endIndex,
                text[afterUnit].isASCII, text[afterUnit].isLetter
            {
                continue
            }
            return (value * entry.seconds, afterUnit)
        }
        return nil
    }

    private static func looksLikeCalculatorExpression(_ remainder: String) -> Bool {
        guard !remainder.isEmpty else { return false }
        let lower = remainder.lowercased()
        if lower == "to" || lower == "in" || lower == "as"
            || lower.hasPrefix("to ") || lower.hasPrefix("in ")
            || lower.hasPrefix("as ") || lower.hasPrefix("->")
        {
            return true
        }
        guard let first = remainder.first else { return false }
        return "+-*/=".contains(first)
    }
}

private extension String {
    var isASCIIOnly: Bool { utf8.allSatisfy { $0 < 128 } }
}
