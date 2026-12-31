// Standalone test for the JSON tool engine, compiling the real Foundation-only sources.
import Foundation

@main
@MainActor
struct JSONToolTests {
    static var failures = 0
    static var passes = 0

    static func main() {
        testCoreParsingAndFormatting()
        testEscapeAndUnescape()
        testSyntaxFoldsAndSearch()
        testFilterAndLegacyTree()
        testRepairAndImport()
        testConverters()
        testValueTreeAndStats()
        testBracketsAndOffsets()
        testClipboardSeed()
        report()
    }

    static func testCoreParsingAndFormatting() {
        let valid = #"{"b":1,"a":[true,null,"x"],"z":"ok"}"#
        expectIsValid(valid, true)
        expectIsValid(#"{"a":1,"b":[1,2]}"#, true)
        expectIsValid(#"{"a":1,"#, false)
        expectIsValid(#"{"a":1,}"#, false)
        expectIsValid("42", true)
        expectIsValid("01", false)
        expectIsValid(#"{"a":/*c*/1}"#, false)
        expectIsValid(#"{a:1}"#, false)
        expectIsValid(#"{'a':1}"#, false)

        expectThrow(format(valid), nil: false)
        expect(format(valid), expectedContains: "\"a\"")
        expect(format(valid), expectedContains: "\"b\"")
        expect(format(valid), expectedContains: "\n")

        let pretty = tryOrNil { try JSONTool.format(valid) }
        if let pretty,
            let compacted = tryOrNil({ try JSONTool.compact(pretty) }),
            let reference = tryOrNil({ try JSONTool.compact(valid) })
        {
            expectIsValid(pretty, true)
            expect(compacted, expected: reference)
        }

        // Order preservation and 64-bit integer precision.
        let ordered = #"{"z":9007199254740993,"a":1.00,"m":"你好"}"#
        expect(compact(ordered), expected: ordered)
        let sortedCompact = tryOrNil { try JSONTool.compact(ordered, sortKeys: true) }
        expect(sortedCompact, expected: #"{"a":1.00,"m":"你好","z":9007199254740993}"#)

        let fourSpaces = tryOrNil {
            try JSONTool.format(#"{"k":"v"}"#, options: JSONFormatOptions(indent: .fourSpaces, sortKeys: false))
        }
        expect(fourSpaces, expected: "{\n    \"k\": \"v\"\n}")
        let tabbed = tryOrNil {
            try JSONTool.format(#"{"k":"v"}"#, options: JSONFormatOptions(indent: .tab, sortKeys: false))
        }
        expect(tabbed, expected: "{\n\t\"k\": \"v\"\n}")
        expect(fourSpaces?.contains(" : ") == false, true)

        expect(compact(valid), expectedContains: "true,null,\"x\"")
        expectThrow(compact("42"), nil: false)
        expectThrow(compact(#"{"a":1,}"#), nil: true)

        // Strict error line and column.
        do {
            _ = try JSONTool.parseValue("{\n  \"a\": 1,\n}")
            check("trailing comma throws", expected: "throw", got: "ok")
        } catch let error as JSONToolError {
            check("trailing comma line 3", expected: "3", got: "\(error.line)")
            check("trailing comma col 1", expected: "1", got: "\(error.column)")
            check("trailing comma offset present", expected: "true", got: "\(error.utf16Offset != nil)")
        } catch {
            check("trailing comma throws JSONToolError", expected: "JSONToolError", got: "\(error)")
        }
    }

    static func testEscapeAndUnescape() {
        let valid = #"{"b":1,"a":[true,null,"x"],"z":"ok"}"#
        expect(tryOrNil { try JSONTool.escapedCompact(valid) }, expectedContains: "\\\"")
        let escaped = tryOrNil { try JSONTool.escapedCompact(valid) } ?? ""
        expect(tryOrNil { try JSONTool.escape(valid) }, expected: escaped)
        expectIsValid(JSONTool.decodeJSONDocumentStringOnce(#""{\"a\":1}""#) ?? "", true)
        expect(JSONTool.decodeJSONDocumentStringOnce("plain") == nil, true)

        expect(tryOrNil { try JSONTool.unescape(#""{\"a\":1}""#) }, expected: "{\n  \"a\": 1\n}")
        expect(tryOrNil { try JSONTool.unescape(#"{\"a\":1}"#) }, expected: "{\n  \"a\": 1\n}")
    }

    static func testSyntaxFoldsAndSearch() {
        let tokens = JSONTool.syntaxTokens(#"{"k":"v",n:1}"#)
        expect(hasToken(tokens, kind: .key), true)
        expect(hasToken(tokens, kind: .string), true)
        expect(hasToken(tokens, kind: .number), true)
        expect(JSONTool.logicalLineCount("a\nb") == 2, true)
        expect(JSONTool.logicalLineCount("a\nb\n") == 3, true)

        // Block comment stripping preserves the token immediately following `*/`.
        expect(JSONTool.stripComments(#"{"a":/*comment*/1}"#), expected: #"{"a":1}"#)
        expect(JSONTool.stripComments("{\"a\":1 // note\n}"), expected: "{\"a\":1 \n}")
        expect(JSONTool.stripComments(#"{"url":"https://example.com"}"#), expected: #"{"url":"https://example.com"}"#)

        let foldedDoc = "{\n\"a\": [1, 2],\n\"b\": {\"c\": 3}\n}"
        let folds = JSONTool.folds(foldedDoc)
        expect(folds.count == 3, true)
        expect(folds[0].depth == 1, true)
        expect(folds[1].depth == 1, true)
        expect(folds[2].depth == 0, true)
        expect(folds[0].line == 2, true)
        expect(folds[1].line == 3, true)
        expect(folds[2].line == 1, true)
        expect(JSONTool.folds(#"{"s":"{not a fold}","n":1}"#).count == 1, true)

        let searchText = "{\"name\":\"Ada\",\n  \"userName\":\"ada\"}"
        let insensitive = JSONTool.textMatches(searchText, query: "ada")
        expect(insensitive.count == 2, true)
        expect(String(insensitive[0].line), expected: "1")
        expect(String(insensitive[1].line), expected: "2")
        let sensitive = JSONTool.textMatches(searchText, query: "Ada", caseSensitive: true)
        expect(sensitive.count == 1, true)
        expect(String(JSONTool.textMatches(searchText, query: "xyz").count), expected: "0")
    }

    static func testFilterAndLegacyTree() {
        let valid = #"{"b":1,"a":[true,null,"x"],"z":"ok"}"#
        let tree = tryOrNilTree { try JSONTool.tree(valid) }
        expect(tree != nil, true)
        if let tree {
            expect(tree.type, expected: "object")
            expect(tree.children.first?.path, expected: ".a")
            expect(tree.children.first?.type, expected: "array")
        }

        let doc = #"{"items":[{"val":1},{"val":2}]}"#
        expect(filterString(doc, ".items[0].val"), expected: "1")
        expect(filterString(doc, ".items.map(x => x.val)"), expected: "[1,2]")
        expect(filterString(doc, ".missing"), expected: "\"// undefined\"")
        for partial in [".", ".items[", ".items.map(", ".items.map(x =>"] {
            expect((try? JSONTool.filter(doc, expression: partial)) == nil, true)
        }
    }

    static func testRepairAndImport() {
        let dirty = "{ // comment\n  foo: 'bar', /*x*/ ok: True, empty: None, arr: [1, 2,], }"
        let repaired = JSONRepair.repair(dirty)
        expect(repaired != nil, true)
        if let repaired {
            expectIsValid(repaired, true)
            expect(repaired, expectedContains: "\"foo\": \"bar\"")
            expect(repaired, expectedContains: "\"ok\": true")
            expect(repaired, expectedContains: "\"empty\": null")
        }

        let urlImport = JSONImport.convert("https://example.com/search?q=hello+world&tag=a&tag=b")
        expect(urlImport?.format == .urlParams, true)
        expect(urlImport?.json, expectedContains: "\"q\": \"hello world\"")
        expect(urlImport?.json, expectedContains: "\"a\"")
        expect(urlImport?.json, expectedContains: "\"b\"")

        let xmlImport = JSONImport.convert(#"<user id="7"><name>Ada</name><tag>x</tag><tag>y</tag></user>"#)
        expect(xmlImport?.format == .xml, true)
        expect(xmlImport?.json, expectedContains: "\"@id\": \"7\"")
        expect(xmlImport?.json, expectedContains: "\"name\": \"Ada\"")

        let yamlImport = JSONImport.convert("name: Ada\nactive: true\ntags:\n  - swift\n  - json")
        expect(yamlImport?.format == .yaml, true)
        expect(yamlImport?.json, expectedContains: "\"name\": \"Ada\"")
        expect(yamlImport?.json, expectedContains: "\"active\": true")

        let escapedImport = JSONImport.convert(#""{\"hello\":\"world\"}""#)
        expect(escapedImport?.format == .escapedJSON, true)
        expect(escapedImport?.json, expectedContains: "\"hello\": \"world\"")
    }

    static func testConverters() {
        let sample = """
        {
          "user_id": 9007199254740993,
          "profile": { "data": { "value": "x" } },
          "data": { "title": "y" },
          "items": [
            { "id": 1, "name": "a", "tag": "x" },
            { "id": 2, "name": "b", "score": 1.5 }
          ]
        }
        """
        guard let value = try? JSONTool.parseValue(sample) else {
            check("sample parses", expected: "ok", got: "fail")
            return
        }

        let ts = JSONConverters.toTypeScript(value)
        expect(ts, expectedContains: "export interface Root")
        expect(ts, expectedContains: "Data2")
        expect(ts, expectedContains: "tag?: string;")
        expect(ts, expectedContains: "score?: number;")

        let swift = JSONConverters.toSwiftCodable(value)
        expect(swift, expectedContains: "struct Root: Codable, Sendable")
        expect(swift, expectedContains: "let userId: Int")
        expect(swift, expectedContains: "enum CodingKeys: String, CodingKey")
        expect(swift, expectedContains: "let tag: String?")
        expect(swift, expectedContains: "let score: Double?")

        let yaml = JSONConverters.toYAML(value)
        expect(yaml, expectedContains: "user_id: 9007199254740993")
        expect(yaml, expectedContains: "items:")

        let xmlVal = try? JSONTool.parseValue(#"{"note":"a < b & \"c\""}"#)
        if let xmlVal {
            let xml = JSONConverters.toXML(xmlVal, pretty: false)
            expect(xml, expected: "<note>a &lt; b &amp; &quot;c&quot;</note>")
        }

        let queryVal = try? JSONTool.parseValue(#"{"q":"a b","tags":["x","y"]}"#)
        if let queryVal {
            expect(JSONConverters.toURLQuery(queryVal), expected: "q=a%20b&tags=x&tags=y")
        }
    }

    static func testValueTreeAndStats() {
        let json = #"{"users":[{"name":"Ada"}],"a.b":42}"#
        guard let value = try? JSONTool.parseValue(json) else {
            check("tree json parses", expected: "ok", got: "fail")
            return
        }
        let root = JSONValueTreeNode.build(from: value)
        expect(root.jsonPath, expected: "$")
        expect(root.children[0].children[0].children[0].jsonPath, expected: "$.users[0].name")
        expect(root.children[1].jsonPath, expected: "$[\"a.b\"]")

        let matched = root.flattened(expandedIDs: ["$"], matching: "ada")
        expect(matched.contains { $0.jsonPath == "$.users[0].name" }, true)

        let stats = JSONDocumentStats.compute(text: json, value: value)
        expect(stats.keyCount == 3, true)
        expect(stats.maxDepth == 4, true)
        expect(stats.rootKind == .object(2), true)
    }

    static func testBracketsAndOffsets() {
        let text = "{\n  \"a\": [1, 2]\n}"
        let pair = JSONTool.matchingBracket(in: text, at: 0)
        expect(pair?.open == 0 && pair?.close == text.utf16.count - 1, true)

        let offset = JSONTool.utf16Offset(in: text, line: 2, column: 3)
        let lc = JSONTool.lineColumn(in: text, utf16Offset: offset)
        expect(lc.line == 2 && lc.column == 3, true)
    }

    static func testClipboardSeed() {
        expect(JSONTool.clipboardSeed(from: #"{"a":1}"#), expected: #"{"a":1}"#)
        expect(JSONTool.clipboardSeed(from: "[1, 2]"), expected: "[1, 2]")
        expect(JSONTool.clipboardSeed(from: #""{\"a\":1}""#), expected: #""{\"a\":1}""#)
        expect(JSONTool.clipboardSeed(from: "{a: 1, b: 'hi',}"), expected: "{a: 1, b: 'hi',}")
        expect(JSONTool.clipboardSeed(from: "hello"), expected: "nil")
        expect(JSONTool.clipboardSeed(from: "json"), expected: "nil")
        expect(JSONTool.clipboardSeed(from: "/Users/foo"), expected: "nil")
        expect(JSONTool.clipboardSeed(from: "123"), expected: "nil")
        expect(JSONTool.clipboardSeed(from: "true"), expected: "nil")
        expect(JSONTool.clipboardSeed(from: ""), expected: "nil")
        expect(JSONTool.clipboardSeed(from: nil), expected: "nil")
    }

    static func filterString(_ text: String, _ expression: String) -> String? {
        guard let value = try? JSONTool.filter(text, expression: expression) else { return nil }
        return try? JSONTool.compact(value)
    }

    static func tryOrNilTree(_ f: () throws -> JSONTreeNode) -> JSONTreeNode? {
        try? f()
    }

    static func expectIsValid(_ text: String, _ expected: Bool) {
        check("isValid(\(quote(text))) == \(expected)", expected: "\(expected)", got: "\(JSONTool.isValid(text))")
    }

    static func expectThrow(_ value: String?, nil isNil: Bool) {
        check("nil == \(isNil)", expected: "\(isNil)", got: "\(value == nil)")
    }

    static func format(_ text: String) -> String? { tryOrNil { try JSONTool.format(text) } }
    static func compact(_ text: String) -> String? { tryOrNil { try JSONTool.compact(text) } }

    static func tryOrNil(_ f: () throws -> String?) -> String? {
        do { return try f() } catch { return nil }
    }

    static func expect(_ value: String?, expectedContains needle: String) {
        let got = value ?? "nil"
        check(
            "\(quote(value ?? "")) contains \(quote(needle))",
            expected: "contains",
            got: got.contains(needle) ? "contains" : got)
    }

    static func expect(_ value: String?, expected: String) {
        check("value == \(quote(expected))", expected: quote(expected), got: quote(value ?? "nil"))
    }

    static func expect(_ value: Bool, _ expected: Bool) {
        check("value == \(expected)", expected: "\(expected)", got: "\(value)")
    }

    static func hasToken(_ tokens: [JSONSyntaxRange], kind: JSONSyntaxKind) -> Bool {
        tokens.contains { $0.kind == kind }
    }

    static func check(_ name: String, expected: String, got: String) {
        if got == expected {
            passes += 1
        } else {
            failures += 1
            print("FAIL  \(name) — expected \(expected), got \(got)")
        }
    }

    static func quote(_ s: String) -> String {
        s.count <= 40 ? "\"\(s)\"" : "\"\(s.prefix(37))…\""
    }

    static func report() {
        if failures > 0 {
            print("\(passes) passed, \(failures) failed")
            exit(1)
        } else {
            print("\(passes) passed")
        }
    }
}
