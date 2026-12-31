import Foundation
import NaturalLanguage

enum BigBangGranularity: String, CaseIterable, Equatable, Sendable {
    case word
    case character
    case sentence
}

struct BigBangEntity: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Hashable, Sendable {
        case url
        case email
        case phone
        case date
        case address
        case person
        case place
        case organization

        var isAtomicInWordMode: Bool {
            switch self {
            case .url, .email, .phone: true
            case .date, .address, .person, .place, .organization: false
            }
        }
    }

    let id: Int
    let kind: Kind
    let text: String
    let range: NSRange
    let url: URL?
    let date: Date?
    let duration: TimeInterval
    let phoneNumber: String?

    var dedupKey: String {
        "\(kind.rawValue):\(text.lowercased())"
    }
}

struct BigBangWord: Identifiable, Equatable, Sendable {
    let index: Int
    let text: String
    /// utf16 offsets in the source text, so a selection rejoins with the gaps it came from.
    let range: NSRange
    let pinyin: String?
    let entityKind: BigBangEntity.Kind?

    init(
        index: Int,
        text: String,
        range: NSRange,
        pinyin: String? = nil,
        entityKind: BigBangEntity.Kind? = nil
    ) {
        self.index = index
        self.text = text
        self.range = range
        self.pinyin = pinyin
        self.entityKind = entityKind
    }

    var id: Int { index }
}

/// Smartisan-style word breaking: NLTokenizer gives Chinese real word boundaries, so a
/// reader can pick scattered words and translate exactly what they chose.
enum BigBang {
    private struct Span {
        let text: String
        let range: NSRange
    }

    private struct RawEntity {
        let kind: BigBangEntity.Kind
        let text: String
        let range: NSRange
        let url: URL?
        let date: Date?
        let duration: TimeInterval
        let phoneNumber: String?
    }

    private static let detectorTypes: NSTextCheckingResult.CheckingType = [
        .link, .phoneNumber, .date, .address,
    ]

    static func detectEntities(in text: String) -> [BigBangEntity] {
        guard !text.isEmpty else { return [] }
        let nsText = text as NSString
        let fullRange = NSRange(location: 0, length: nsText.length)
        var detected: [RawEntity] = []
        var detectorRanges: [NSRange] = []

        if let detector = try? NSDataDetector(types: detectorTypes.rawValue) {
            for match in detector.matches(in: text, options: [], range: fullRange) {
                let raw = nsText.substring(with: match.range)
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let item: RawEntity
                switch match.resultType {
                case .link:
                    let isEmail = match.url?.scheme?.lowercased() == "mailto"
                    item = RawEntity(
                        kind: isEmail ? .email : .url, text: trimmed, range: match.range,
                        url: match.url, date: nil, duration: 0, phoneNumber: nil)
                case .phoneNumber:
                    item = RawEntity(
                        kind: .phone, text: trimmed, range: match.range,
                        url: nil, date: nil, duration: 0, phoneNumber: match.phoneNumber ?? trimmed)
                case .date:
                    item = RawEntity(
                        kind: .date, text: trimmed, range: match.range,
                        url: nil, date: match.date, duration: match.duration, phoneNumber: nil)
                case .address:
                    item = RawEntity(
                        kind: .address, text: trimmed, range: match.range,
                        url: nil, date: nil, duration: 0, phoneNumber: nil)
                default:
                    continue
                }
                detected.append(item)
                detectorRanges.append(match.range)
            }
        }

        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: options
        ) { tag, range in
            let kind: BigBangEntity.Kind
            switch tag {
            case .personalName: kind = .person
            case .placeName: kind = .place
            case .organizationName: kind = .organization
            default: return true
            }
            guard let span = trimmedSpan(range, in: text), span.text.count >= 2 else { return true }
            // Structured detector matches take precedence over statistical NER spans.
            guard !detectorRanges.contains(where: { NSIntersectionRange($0, span.range).length > 0 })
            else { return true }
            detected.append(
                RawEntity(
                    kind: kind, text: span.text, range: span.range,
                    url: nil, date: nil, duration: 0, phoneNumber: nil))
            return true
        }

        let sorted = detected.sorted {
            if $0.range.location != $1.range.location {
                return $0.range.location < $1.range.location
            }
            return $0.range.length > $1.range.length
        }

        var result: [BigBangEntity] = []
        for candidate in sorted {
            if result.contains(where: { NSIntersectionRange($0.range, candidate.range).length > 0 }) {
                continue
            }
            result.append(
                BigBangEntity(
                    id: result.count, kind: candidate.kind, text: candidate.text,
                    range: candidate.range, url: candidate.url, date: candidate.date,
                    duration: candidate.duration, phoneNumber: candidate.phoneNumber))
        }
        return result
    }

    static func uniqueEntities(_ entities: [BigBangEntity]) -> [BigBangEntity] {
        var seen: Set<String> = []
        var unique: [BigBangEntity] = []
        for entity in entities where seen.insert(entity.dedupKey).inserted {
            unique.append(entity)
        }
        return unique
    }

    static func words(
        in text: String,
        granularity: BigBangGranularity = .word,
        entities: [BigBangEntity] = [],
        includePinyin: Bool = false
    ) -> [BigBangWord] {
        guard !text.isEmpty else { return [] }
        let spans: [Span]
        switch granularity {
        case .word:
            spans = wordSpans(in: text, entities: entities)
        case .character:
            spans = characterSpans(in: text)
        case .sentence:
            spans = sentenceSpans(in: text)
        }

        return spans.enumerated().map { index, span in
            let entityKind = entities.first { entity in
                if granularity == .sentence {
                    return entity.range == span.range
                }
                return NSIntersectionRange(entity.range, span.range).length > 0
            }?.kind
            let tokenPinyin = (includePinyin && granularity != .sentence)
                ? pinyin(for: span.text) : nil
            return BigBangWord(
                index: index, text: span.text, range: span.range,
                pinyin: tokenPinyin, entityKind: entityKind)
        }
    }

    /// Selected words rejoin as a new text: adjacent picks keep their original spacing, but
    /// anything skipped between them is dropped — two picks must never swallow the sentence back.
    static func join(_ words: [BigBangWord], in source: String) -> String {
        guard words.count > 1 else { return words.first?.text ?? "" }
        let sorted = words.sorted { $0.index < $1.index }
        var joined = sorted[0].text
        var previous = sorted[0]
        for word in sorted.dropFirst() {
            let gapLength = word.range.location - NSMaxRange(previous.range)
            if gapLength > 0 {
                let gap = NSRange(location: NSMaxRange(previous.range), length: gapLength)
                let gapText = (source as NSString).substring(with: gap)
                if gapText.contains(where: { !$0.isWhitespace }) {
                    // Something was skipped: Latin picks still need a separator, CJK glues.
                    if needsSpace(previous.text, word.text) { joined += " " }
                } else if gapText.contains(where: { $0.isWhitespace }) {
                    joined += " "
                }
            }
            joined += word.text
            previous = word
        }
        return joined
    }

    /// A plain click toggles one pill; Shift-click selects the inclusive range from its anchor.
    static func togglingSelection(
        _ selected: Set<Int>, tapped: Int, anchor: Int?, extending: Bool
    ) -> Set<Int> {
        guard extending, let anchor else {
            var result = selected
            if !result.insert(tapped).inserted { result.remove(tapped) }
            return result
        }
        return Set(min(anchor, tapped)...max(anchor, tapped))
    }

    /// A drag paints the inclusive interval from where it started to where it is now.
    static func dragSelection(tapped: Int, anchor: Int?) -> Set<Int> {
        guard let anchor else { return [tapped] }
        return Set(min(anchor, tapped)...max(anchor, tapped))
    }

    static func selectAll(_ words: [BigBangWord]) -> Set<Int> {
        Set(words.map(\.index))
    }

    static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    static func pinyin(for text: String) -> String? {
        guard !text.isEmpty, containsCJK(text) else { return nil }
        guard let latin = text.applyingTransform(.mandarinToLatin, reverse: false) else {
            return nil
        }
        let trimmed = latin.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func searchURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            var components = URLComponents(string: "https://www.google.com/search")
        else { return nil }
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        return components.url
    }

    static func mapsURL(for query: String) -> URL? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            var components = URLComponents(string: "https://maps.apple.com/")
        else { return nil }
        components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
        return components.url
    }

    static func phoneURL(for number: String) -> URL? {
        let cleaned = number.filter { $0.isNumber || $0 == "+" || $0 == "*" || $0 == "#" }
        guard !cleaned.isEmpty else { return nil }
        return URL(string: "tel:\(cleaned)")
    }

    static func dictionaryURL(for term: String) -> URL? {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed)
        else { return nil }
        return URL(string: "dict://" + encoded)
    }

    static func isDictionaryCandidate(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 40 else { return false }
        guard !trimmed.contains(where: \.isNewline) else { return false }
        guard !trimmed.contains("://"), !trimmed.contains("@") else { return false }
        return trimmed.contains(where: \.isLetter)
    }

    static func matchingEntity(
        for selected: Set<Int>, in words: [BigBangWord], entities: [BigBangEntity]
    ) -> BigBangEntity? {
        guard !selected.isEmpty, !entities.isEmpty else { return nil }
        let picked = words.filter { selected.contains($0.index) }
        guard let minStart = picked.map(\.range.location).min(),
            let maxEnd = picked.map({ NSMaxRange($0.range) }).max(),
            maxEnd >= minStart
        else { return nil }
        let bounds = NSRange(location: minStart, length: maxEnd - minStart)
        let enclosing = entities.filter {
            $0.range.location <= bounds.location && NSMaxRange($0.range) >= NSMaxRange(bounds)
        }
        if let exact = enclosing.first(where: { $0.range == bounds }) {
            return exact
        }
        return enclosing.min { $0.range.length < $1.range.length }
    }

    static func eventTitle(for entity: BigBangEntity, in source: String) -> String {
        guard let range = Range(entity.range, in: source) else {
            return String(entity.text.prefix(80))
        }
        let lineRange = source.lineRange(for: range)
        let line = source[lineRange].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return String(entity.text.prefix(80)) }
        if line.count <= 80 { return line }
        return String(line.prefix(79)) + "…"
    }

    // MARK: - Tokenization helpers

    private static func wordSpans(in text: String, entities: [BigBangEntity]) -> [Span] {
        // Only URLs, emails and phone numbers coalesce; dates/addresses/NER stay pickable by word.
        let atomic = entities.filter(\.kind.isAtomicInWordMode)
        var spans: [Span] = []
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            guard let span = trimmedSpan(range, in: text) else { return true }
            guard span.text.contains(where: { $0.isLetter || $0.isNumber }) else { return true }
            guard !atomic.contains(where: { NSIntersectionRange($0.range, span.range).length > 0 })
            else { return true }
            spans.append(span)
            return true
        }
        for entity in atomic {
            spans.append(Span(text: entity.text, range: entity.range))
        }
        return spans.sorted { $0.range.location < $1.range.location }
    }

    private static func characterSpans(in text: String) -> [Span] {
        var spans: [Span] = []
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            let character = text[index]
            if character.isLetter || character.isNumber {
                let start = index.utf16Offset(in: text)
                let end = next.utf16Offset(in: text)
                spans.append(Span(text: String(character), range: NSRange(location: start, length: end - start)))
            }
            index = next
        }
        return spans
    }

    private static func sentenceSpans(in text: String) -> [Span] {
        var spans: [Span] = []
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            var start = range.lowerBound
            while start < range.upperBound {
                let newline = text[start..<range.upperBound].firstIndex(where: \.isNewline)
                let end = newline ?? range.upperBound
                if let span = trimmedSpan(start..<end, in: text),
                    span.text.contains(where: { $0.isLetter || $0.isNumber }) {
                    spans.append(span)
                }
                guard let newline else { break }
                start = text.index(after: newline)
            }
            return true
        }
        return spans
    }

    private static func trimmedSpan(_ range: Range<String.Index>, in text: String) -> Span? {
        var lower = range.lowerBound
        var upper = range.upperBound
        while lower < upper, text[lower].isWhitespace || text[lower].isNewline {
            lower = text.index(after: lower)
        }
        while upper > lower {
            let prev = text.index(before: upper)
            if text[prev].isWhitespace || text[prev].isNewline {
                upper = prev
            } else {
                break
            }
        }
        guard lower < upper else { return nil }
        let start = lower.utf16Offset(in: text)
        let end = upper.utf16Offset(in: text)
        return Span(text: String(text[lower..<upper]), range: NSRange(location: start, length: end - start))
    }

    private static func needsSpace(_ a: String, _ b: String) -> Bool {
        func isCJK(_ character: Character?) -> Bool {
            guard let character, let scalar = character.unicodeScalars.first else { return false }
            return (0x4E00...0x9FFF).contains(scalar.value)
        }
        return !(isCJK(a.last) && isCJK(b.first))
    }
}
