import Foundation

// Checks Big Bang word breaking, granularity, pinyin, entity detection, and action helpers.
@main
struct BigBangTest {
    static func main() {
        var failures: [String] = []
        func check(_ name: String, _ condition: Bool) {
            if !condition { failures.append(name) }
            print((condition ? "ok   " : "FAIL ") + name)
        }

        // Chinese explodes into multiple word pills covering the whole text.
        let chinese = BigBang.words(in: "明天早上九点开会讨论项目排期")
        check("chinese splits into words", chinese.count > 2)
        check("chinese pills carry letters", chinese.allSatisfy { $0.text.contains { $0.isLetter } })

        // English splits on word boundaries, punctuation never becomes a pill.
        let english = BigBang.words(in: "cache miss, retry later")
        check("english splits", english.count == 4)
        check("english has no punctuation pill", english.allSatisfy { !$0.text.contains(",") })

        // Rejoining adjacent Chinese words restores them glued, a gap keeps its space.
        let glued = BigBang.words(in: "明天开会")
        check("adjacent words rejoin glued", BigBang.join(glued, in: "明天开会") == "明天开会")

        let gapped = BigBang.words(in: "cache miss")
        check("gapped words rejoin with a space", BigBang.join(gapped, in: "cache miss") == "cache miss")

        // A single pick joins to itself.
        let single = BigBang.words(in: "hello")
        check("single pick rejoins as-is", BigBang.join([single[0]], in: "hello") == "hello")

        // Picks with skipped words between them never swallow the sentence back.
        let skippedChinese = BigBang.words(in: "明天早上九点开会讨论排期")
        let pickedChinese = [skippedChinese[0], skippedChinese[3]]
        check(
            "skipped chinese words are dropped",
            BigBang.join(pickedChinese, in: "明天早上九点开会讨论排期") == "明天开会")

        let skippedEnglish = BigBang.words(in: "cache miss retry later")
        let pickedEnglish = [skippedEnglish[0], skippedEnglish[3]]
        check(
            "skipped english words get a space",
            BigBang.join(pickedEnglish, in: "cache miss retry later") == "cache later")

        // Shift-click selects the inclusive interval from the last anchor.
        check(
            "shift pick creates an inclusive range",
            BigBang.togglingSelection([1], tapped: 4, anchor: 1, extending: true) == Set(1...4))
        check(
            "plain pick toggles only itself",
            BigBang.togglingSelection([1, 2], tapped: 2, anchor: 1, extending: false) == [1])

        // Dragging paints the inclusive interval between the press and the current pill.
        check(
            "drag paints the interval",
            BigBang.dragSelection(tapped: 2, anchor: 5) == Set(2...5))
        check(
            "drag works backwards",
            BigBang.dragSelection(tapped: 5, anchor: 2) == Set(2...5))
        check(
            "drag from nothing selects the tapped pill",
            BigBang.dragSelection(tapped: 3, anchor: nil) == [3])

        // A drag overwrites the previous selection: it is a fresh gesture, not a union.
        check("drag restarts the selection", BigBang.dragSelection(tapped: 1, anchor: 4) == Set(1...4))

        // Empty input is empty.
        check("empty text is empty", BigBang.words(in: "").isEmpty)

        check("selectAll returns every word index", BigBang.selectAll(english) == Set(0..<4))
        check("selectAll on empty is empty", BigBang.selectAll([]).isEmpty)

        let encoded = BigBang.searchURL(for: "你好 world")?.absoluteString ?? ""
        check("searchURL encodes Chinese and spaces", encoded.contains("q=") && encoded.contains("world"))
        check("blank searchURL is nil", BigBang.searchURL(for: "   \n") == nil)

        // Character granularity emits one pill per letter or digit.
        let chars = BigBang.words(in: "你好, A1!", granularity: .character)
        check("character granularity splits individually", chars.map(\.text) == ["你", "好", "A", "1"])

        // Sentence granularity splits on sentence boundaries and newlines.
        let sentences = BigBang.words(in: "第一句。第二句！\nThird sentence.", granularity: .sentence)
        check("sentence granularity splits sentences and lines", sentences.count == 3)
        check("sentence trims newlines", sentences.allSatisfy { !$0.text.contains("\n") })

        // CJK detection and pinyin conversion.
        check("containsCJK detects Chinese", BigBang.containsCJK("你好"))
        check("containsCJK ignores English", !BigBang.containsCJK("hello world"))
        check("pinyin returns nil for English", BigBang.pinyin(for: "hello") == nil)
        let py = BigBang.pinyin(for: "明天") ?? ""
        check("pinyin converts Chinese to latin", py.contains("míng") || py.contains("ming"))
        let chineseWithPinyin = BigBang.words(in: "明天开会", includePinyin: true)
        check("words include pinyin when requested", chineseWithPinyin.allSatisfy { $0.pinyin != nil })
        let sentencesNoPinyin = BigBang.words(in: "明天开会。", granularity: .sentence, includePinyin: true)
        check("sentences skip pinyin", sentencesNoPinyin.allSatisfy { $0.pinyin == nil })

        // Entity detection covers URL, email, phone, date, address, and NER without overlaps.
        let sample = "Visit https://apple.com/cn or email hi@example.com, call 138-0013-8000."
        let detected = BigBang.detectEntities(in: sample)
        check("detects url", detected.contains { $0.kind == .url && $0.text.contains("apple.com") })
        check("detects email", detected.contains { $0.kind == .email && $0.text == "hi@example.com" })
        check("detects phone", detected.contains { $0.kind == .phone && $0.text == "138-0013-8000" })
        check(
            "entities are sorted without overlap",
            zip(detected, detected.dropFirst()).allSatisfy { NSMaxRange($0.range) <= $1.range.location })

        // Word mode keeps URL/email/phone atomic; character mode still splits them.
        let atomicWords = BigBang.words(in: sample, granularity: .word, entities: detected)
        check("word mode coalesces url", atomicWords.contains { $0.text == "https://apple.com/cn" && $0.entityKind == .url })
        check("word mode coalesces email", atomicWords.contains { $0.text == "hi@example.com" && $0.entityKind == .email })
        check("word mode coalesces phone", atomicWords.contains { $0.text == "138-0013-8000" && $0.entityKind == .phone })
        let charSplit = BigBang.words(in: "hi@example.com", granularity: .character, entities: detected)
        check("character mode splits email", charSplit.count > 1)

        // Date and address stay split into words so users can pick parts inside them.
        let eventText = "明天下午3点在北京市朝阳区建国路88号开会"
        let eventEntities = BigBang.detectEntities(in: eventText)
        check("detects date", eventEntities.contains { $0.kind == .date })
        check("detects address", eventEntities.contains { $0.kind == .address })
        let eventWords = BigBang.words(in: eventText, granularity: .word, entities: eventEntities)
        check("date stays split into words", eventWords.count > 3)

        // Deduplication preserves first-seen order.
        let dupSample = "https://a.com and https://A.com"
        let dupEntities = BigBang.detectEntities(in: dupSample)
        check("uniqueEntities deduplicates case-insensitively", BigBang.uniqueEntities(dupEntities).count == 1)

        // Matching entity prefers exact match or narrowest enclosing entity.
        if let emailWord = atomicWords.first(where: { $0.entityKind == .email }) {
            let matched = BigBang.matchingEntity(for: [emailWord.index], in: atomicWords, entities: detected)
            check("matchingEntity finds atomic email", matched?.kind == .email)
        } else {
            check("matchingEntity finds atomic email", false)
        }

        // Action URL and dictionary candidate helpers.
        check("mapsURL encodes query", BigBang.mapsURL(for: "北京市朝阳区")?.host == "maps.apple.com")
        check("phoneURL strips separators", BigBang.phoneURL(for: "+1 (415) 555-0199")?.absoluteString == "tel:+14155550199")
        check("phoneURL rejects empty", BigBang.phoneURL(for: "---") == nil)
        check("dictionaryURL uses dict scheme", BigBang.dictionaryURL(for: "hello")?.scheme == "dict")
        check("isDictionaryCandidate accepts word", BigBang.isDictionaryCandidate("ephemeral"))
        check("isDictionaryCandidate accepts Chinese word", BigBang.isDictionaryCandidate("明天"))
        check("isDictionaryCandidate rejects url", !BigBang.isDictionaryCandidate("https://apple.com"))
        check("isDictionaryCandidate rejects email", !BigBang.isDictionaryCandidate("hi@example.com"))
        check("isDictionaryCandidate rejects multiline", !BigBang.isDictionaryCandidate("line1\nline2"))
        check("isDictionaryCandidate rejects numbers only", !BigBang.isDictionaryCandidate("12345"))
        check("isDictionaryCandidate rejects long text", !BigBang.isDictionaryCandidate(String(repeating: "a", count: 41)))

        if let dateEntity = eventEntities.first(where: { $0.kind == .date }) {
            let title = BigBang.eventTitle(for: dateEntity, in: eventText)
            check("eventTitle extracts containing line", title == eventText)
        } else {
            check("eventTitle extracts containing line", false)
        }
        let longLine = "会议：" + String(repeating: "甲", count: 100) + "明天下午3点"
        if let longDate = BigBang.detectEntities(in: longLine).first(where: { $0.kind == .date }) {
            check("eventTitle caps length to 80", BigBang.eventTitle(for: longDate, in: longLine).count <= 80)
        } else {
            check("eventTitle caps length to 80", false)
        }

        if failures.isEmpty {
            print("bigbang-test: all passed")
        } else {
            print("bigbang-test: \(failures.count) failed")
            exit(1)
        }
    }
}
