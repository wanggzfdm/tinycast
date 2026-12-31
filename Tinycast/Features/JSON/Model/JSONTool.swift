import Foundation
import JavaScriptCore

/// A JSON diagnostic pinned to a source location, so the editor can say where it failed.
struct JSONToolError: Error, Equatable, LocalizedError {
    let message: String
    let line: Int
    let column: Int
    let utf16Offset: Int?

    init(message: String, line: Int, column: Int, utf16Offset: Int? = nil) {
        self.message = message
        self.line = line
        self.column = column
        self.utf16Offset = utf16Offset
    }

    var errorDescription: String { "\(message) (line \(line), column \(column))" }
}

/// What a token in the JSON editor is, so it can be tinted by kind.
enum JSONSyntaxKind: Equatable { case key, string, number, bool, null, punctuation }

/// A range of UTF-16 units in the editor, tagged with what it represents.
struct JSONSyntaxRange: Equatable {
    let nsRange: NSRange
    let kind: JSONSyntaxKind
}

/// A value-bearing node in the tree view, with its type and JSON path.
struct JSONTreeNode: Identifiable {
    let id = UUID()
    let key: String?
    let value: Any
    let type: String
    let path: String
    let children: [JSONTreeNode]

    init(key: String? = nil, value: Any, path: String = ".") {
        self.key = key
        self.value = value
        self.path = path
        if let dict = value as? [String: Any] {
            type = "object"
            children = dict.keys.sorted().compactMap { childKey in
                dict[childKey].map {
                    JSONTreeNode(
                        key: childKey, value: $0,
                        path: path == "." ? ".\(childKey)" : "\(path).\(childKey)")
                }
            }
        } else if let array = value as? [Any] {
            type = "array"
            children = array.enumerated().map {
                JSONTreeNode(key: "[\($0.offset)]", value: $0.element, path: "\(path)[\($0.offset)]")
            }
        } else if value is String {
            type = "string"
            children = []
        } else if let number = value as? NSNumber {
            type = JSONTreeNode.isBoolean(number) ? "bool" : "number"
            children = []
        } else if value is NSNull {
            type = "null"
            children = []
        } else {
            type = "unknown"
            children = []
        }
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }
}

/// A brace/bracket pair a code-folding toggle can collapse.
struct JSONFold: Equatable {
    let start: Int
    let end: Int
    let depth: Int
    let line: Int
}

/// JSON parse, format, minify, syntax tinting and filtering. Pure Foundation + JavaScriptCore.
enum JSONTool {
    static func isValid(_ text: String) -> Bool {
        (try? JSONParser.parse(text)) != nil
    }

    /// Returns `raw` for strict, escaped, or repairable JSON worth auto-seeding into the tool.
    static func clipboardSeed(from raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 2_000_000, let first = trimmed.first else {
            return nil
        }
        if first == "{" || first == "[" {
            return (isValid(trimmed) || JSONRepair.repair(trimmed) != nil) ? raw : nil
        }
        if first == "\""
            || (trimmed.contains("\\\"") && (trimmed.contains("{") || trimmed.contains("[")))
        {
            if let converted = JSONImport.convert(trimmed), converted.format == .escapedJSON {
                return raw
            }
        }
        return nil
    }

    static func parseValue(_ text: String) throws -> JSONDocumentValue {
        try JSONParser.parse(text)
    }

    static func parse(_ text: String) throws -> Any {
        try JSONParser.parse(text).toFoundationObject()
    }

    static func format(_ text: String) throws -> String {
        try format(text, options: JSONFormatOptions())
    }

    static func format(_ text: String, options: JSONFormatOptions) throws -> String {
        JSONSerializer.format(try JSONParser.parse(text), options: options)
    }

    static func compact(_ text: String) throws -> String {
        try compact(text, sortKeys: false)
    }

    static func compact(_ text: String, sortKeys: Bool) throws -> String {
        JSONSerializer.compact(try JSONParser.parse(text), sortKeys: sortKeys)
    }

    static func escape(_ text: String) throws -> String {
        try escapedCompact(text)
    }

    static func escapedCompact(_ text: String) throws -> String {
        let compactJSON = try compact(text)
        return JSONSerializer.escapeString(compactJSON)
    }

    static func unescape(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw JSONToolError(message: "Empty input", line: 1, column: 1, utf16Offset: 0)
        }
        let decoded: String
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
            case .string(let inner) = try JSONParser.parse(trimmed)
        {
            decoded = inner
        } else if trimmed.contains("\\\""),
            case .string(let inner) = try JSONParser.parse("\"\(trimmed)\"")
        {
            decoded = inner
        } else {
            throw JSONToolError(message: "Input is not an escaped JSON string", line: 1, column: 1, utf16Offset: 0)
        }
        if let value = try? JSONParser.parse(decoded) {
            return JSONSerializer.format(value)
        }
        return decoded
    }

    static func compact(_ value: Any) throws -> String {
        JSONSerializer.compact(JSONDocumentValue.fromFoundationObject(value))
    }

    static func decodeJSONDocumentStringOnce(_ text: String) -> String? {
        guard case .string(let decoded)? = try? JSONParser.parse(text), isValid(decoded) else {
            return nil
        }
        return decoded
    }

    static func lineNumbers(for text: String) -> [Int] {
        var line = 1
        var result: [Int] = []
        result.reserveCapacity(text.utf16.count)
        for unit in text.utf16 {
            result.append(line)
            if unit == 0x0A { line += 1 }
        }
        return result
    }

    static func logicalLineCount(_ text: String) -> Int {
        var count = 1
        for unit in text.utf16 where unit == 0x0A { count += 1 }
        return count
    }

    static func utf16Offset(in text: String, line targetLine: Int, column targetColumn: Int) -> Int {
        let units = Array(text.utf16)
        var line = 1
        var index = 0
        while index < units.count && line < targetLine {
            if units[index] == 0x0A { line += 1 }
            index += 1
        }
        let colOffset = max(0, targetColumn - 1)
        var stepped = 0
        while index < units.count && stepped < colOffset && units[index] != 0x0A {
            index += 1
            stepped += 1
        }
        return index
    }

    static func lineColumn(in text: String, utf16Offset: Int) -> (line: Int, column: Int) {
        let limit = min(max(0, utf16Offset), text.utf16.count)
        var line = 1
        var column = 1
        var index = 0
        for unit in text.utf16 {
            if index >= limit { break }
            if unit == 0x0A {
                line += 1
                column = 1
            } else {
                column += 1
            }
            index += 1
        }
        return (line, column)
    }

    static func matchingBracket(in text: String, at utf16Offset: Int) -> (open: Int, close: Int)? {
        let units = Array(text.utf16)
        guard !units.isEmpty else { return nil }
        let candidates = [utf16Offset, utf16Offset - 1]
        guard let target = candidates.first(where: { units.indices.contains($0) && isBracket(units[$0]) })
        else { return nil }

        let stringMask = buildStringMask(units)
        guard !stringMask[target] else { return nil }

        let ch = units[target]
        if ch == 0x7B || ch == 0x5B {
            let expected: UInt16 = ch == 0x7B ? 0x7D : 0x5D
            var depth = 0
            for index in target..<units.count where !stringMask[index] {
                if units[index] == ch { depth += 1 } else if units[index] == expected {
                    depth -= 1
                    if depth == 0 { return (target, index) }
                }
            }
        } else {
            let expected: UInt16 = ch == 0x7D ? 0x7B : 0x5B
            var depth = 0
            for index in stride(from: target, through: 0, by: -1) where !stringMask[index] {
                if units[index] == ch { depth += 1 } else if units[index] == expected {
                    depth -= 1
                    if depth == 0 { return (index, target) }
                }
            }
        }
        return nil
    }

    private static func isBracket(_ unit: UInt16) -> Bool {
        unit == 0x7B || unit == 0x7D || unit == 0x5B || unit == 0x5D
    }

    private static func buildStringMask(_ units: [UInt16]) -> [Bool] {
        var mask = Array(repeating: false, count: units.count)
        var inString = false
        var escaped = false
        for i in units.indices {
            let c = units[i]
            if inString {
                mask[i] = true
                if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == 0x22 { inString = false }
            } else if c == 0x22 {
                mask[i] = true
                inString = true
            }
        }
        return mask
    }

    static func syntaxTokens(_ text: String) -> [JSONSyntaxRange] {
        var result: [JSONSyntaxRange] = []
        let chars = Array(text.utf16)
        let n = chars.count
        var pos = 0
        let punct: Set<UInt16> = [0x2C, 0x3A, 0x7B, 0x7D, 0x5B, 0x5D]

        func isWS(_ c: UInt16) -> Bool { c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D }
        func kind(ofWord word: String) -> JSONSyntaxKind {
            if word == "true" || word == "false" { return .bool }
            if word == "null" { return .null }
            return Double(word) != nil ? .number : .punctuation
        }

        while pos < n {
            let c = chars[pos]
            if isWS(c) { pos += 1; continue }
            let start = pos
            if c == 0x22 {
                pos += 1
                var escaped = false
                while pos < n {
                    let ch = chars[pos]
                    if escaped { escaped = false } else if ch == 0x5C { escaped = true } else if ch == 0x22 { pos += 1; break }
                    pos += 1
                }
                var after = pos
                while after < n && isWS(chars[after]) { after += 1 }
                let tokenKind: JSONSyntaxKind = (after < n && chars[after] == 0x3A) ? .key : .string
                result.append(JSONSyntaxRange(nsRange: NSRange(location: start, length: pos - start), kind: tokenKind))
            } else if punct.contains(c) {
                pos += 1
                result.append(JSONSyntaxRange(nsRange: NSRange(location: start, length: 1), kind: .punctuation))
            } else {
                while pos < n && !isWS(chars[pos]) && !punct.contains(chars[pos]) { pos += 1 }
                let word = String(decoding: chars[start..<pos], as: UTF16.self)
                result.append(JSONSyntaxRange(nsRange: NSRange(location: start, length: pos - start), kind: kind(ofWord: word)))
            }
        }
        return result
    }

    static func tree(_ text: String) throws -> JSONTreeNode {
        JSONTreeNode(value: try parse(text))
    }

    static func folds(_ text: String) -> [JSONFold] {
        var result: [JSONFold] = []
        var stack: [(offset: Int, line: Int)] = []
        var line = 1
        var inString = false
        var escaped = false
        var index = 0
        for c in text.utf16 {
            if inString {
                if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == 0x22 { inString = false }
                if c == 0x0A { line += 1 }
                index += 1
                continue
            }
            if c == 0x22 { inString = true; index += 1; continue }
            if c == 0x0A { line += 1 }
            switch c {
            case 0x7B, 0x5B:
                stack.append((index, line))
            case 0x7D, 0x5D:
                if let open = stack.popLast() {
                    result.append(JSONFold(start: open.offset, end: index, depth: stack.count, line: open.line))
                }
            default:
                break
            }
            index += 1
        }
        return result
    }

    static func filter(_ text: String, expression: String) throws -> Any {
        let value = try parseValue(text)
        return try filter(value, expression: expression)
    }

    static func filter(_ value: Any, expression: String) throws -> Any {
        try filter(JSONDocumentValue.fromFoundationObject(value), expression: expression)
    }

    static func filter(_ value: JSONDocumentValue, expression: String) throws -> Any {
        guard let context = JSContext() else {
            throw JSONToolError(message: "Unable to create JavaScript context", line: 1, column: 1)
        }
        var errorMessage: String?
        context.exceptionHandler = { _, exception in
            errorMessage = exception?.toString()
        }
        let json = JSONSerializer.compact(value)
        let escapedJSON = JSONSerializer.escapeString(json)
        let expr = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let escapedExpr = expr
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        var __input = JSON.parse(\(escapedJSON));
        eval("__input\(escapedExpr)");
        """
        let result = context.evaluateScript(script)
        if let errorMessage {
            throw JSONToolError(message: errorMessage, line: 1, column: 1)
        }
        guard let result, !result.isUndefined else { return "// undefined" }
        if let str = result.toString(), str == "[object Function]" { return "// function" }
        if let obj = result.toObject() {
            if let dict = obj as? [String: Any], dict.isEmpty, result.toString() == "undefined" {
                return "// undefined"
            }
            return obj
        }
        return result.toString() ?? ""
    }

    /// Removes `//` line comments and `/* */` block comments outside of strings.
    static func stripComments(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if c == "\"" {
                let next = readStringEnd(text, from: i)
                result.append(contentsOf: text[i..<next])
                i = next
                continue
            }
            if c == "/", let afterSlash = text.index(i, offsetBy: 1, limitedBy: text.endIndex),
                afterSlash < text.endIndex
            {
                let next = text[afterSlash]
                if next == "/" {
                    i = text[afterSlash...].firstIndex(of: "\n") ?? text.endIndex
                    continue
                }
                if next == "*" {
                    let searchStart = text.index(after: afterSlash)
                    if let close = text[searchStart...].range(of: "*/") {
                        i = close.upperBound
                        continue
                    }
                    i = text.endIndex
                    continue
                }
            }
            result.append(c)
            i = text.index(after: i)
        }
        return result
    }

    private static func readStringEnd(_ text: String, from start: String.Index) -> String.Index {
        var i = text.index(after: start)
        while i < text.endIndex {
            let c = text[i]
            if c == "\\" {
                i = text.index(after: i)
                if i < text.endIndex { i = text.index(after: i) }
                continue
            }
            if c == "\"" {
                return text.index(after: i)
            }
            i = text.index(after: i)
        }
        return text.endIndex
    }

    static func toJSONXML(_ value: Any) -> String {
        JSONConverters.toXML(JSONDocumentValue.fromFoundationObject(value), pretty: false)
    }

    static func toTypeScript(_ value: Any, name: String = "Root") -> String {
        JSONConverters.toTypeScript(JSONDocumentValue.fromFoundationObject(value), rootName: name)
    }
}
