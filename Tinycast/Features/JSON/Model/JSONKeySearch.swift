import Foundation

struct JSONTextMatch: Identifiable, Equatable {
    let range: NSRange
    let line: Int
    let snippet: String

    var id: String { "\(range.location)" }
}

extension JSONTool {
    /// Matches occurrences using precomputed line starts so large documents stay responsive.
    static func textMatches(_ text: String, query: String, caseSensitive: Bool = false) -> [JSONTextMatch] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return [] }
        let source = text as NSString
        guard source.length > 0 else { return [] }

        let lineStarts = computeLineStarts(in: source)
        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var matches: [JSONTextMatch] = []
        var search = NSRange(location: 0, length: source.length)

        while search.length > 0 {
            let hit = source.range(of: needle, options: options, range: search)
            guard hit.location != NSNotFound else { break }
            let lineIndex = lineIndex(for: hit.location, in: lineStarts)
            let lineStart = lineStarts[lineIndex]
            let lineEnd = lineIndex + 1 < lineStarts.count ? lineStarts[lineIndex + 1] : source.length
            let snippetLength = min(200, max(0, lineEnd - lineStart))
            let rawLine = source.substring(with: NSRange(location: lineStart, length: snippetLength))
            let snippet = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            matches.append(JSONTextMatch(range: hit, line: lineIndex + 1, snippet: snippet))
            let nextStart = NSMaxRange(hit)
            guard nextStart <= source.length else { break }
            search = NSRange(location: nextStart, length: source.length - nextStart)
        }
        return matches
    }

    private static func computeLineStarts(in source: NSString) -> [Int] {
        var starts = [0]
        let length = source.length
        for index in 0..<length where source.character(at: index) == 10 {
            if index + 1 <= length { starts.append(index + 1) }
        }
        return starts
    }

    private static func lineIndex(for location: Int, in lineStarts: [Int]) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= location {
                low = mid
            } else {
                high = mid - 1
            }
        }
        return low
    }
}
